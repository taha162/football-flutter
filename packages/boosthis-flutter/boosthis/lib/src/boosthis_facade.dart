/// Boosthis — the static facade the thin Flutter adapter drives.
///
/// The `boosthis_flutter` adapter turns Flutter engine callbacks into plain
/// pure-Dart facts and hands them to exactly this surface: `Boosthis.boot(...)`,
/// `Boosthis.run(...)`, and the `record*` entry points. This file is glue only:
/// it MECHANICALLY delegates to the real modules (Kit, FlutterMeters,
/// NavTracker, the observers, Bubble, …) — the meter MATH never lives here.
///
/// GUEST-SAFE (frozen): every method wraps its body in [Safe.run]/[Safe.fire]
/// (async paths in [Safe.runAsync]) and can never throw into the host UI
/// isolate, no matter what garbage a caller passes.
library;

import 'dart:async';

import 'core/build_identity.dart';
import 'core/device_facts.dart';
import 'core/job_reporter.dart';
import 'core/kit.dart';
import 'core/screen_reach.dart';
import 'core/kill_switch.dart';
import 'core/end_user_consent.dart';
import 'core/line_sink.dart';
import 'core/transmit.dart';
import 'core/store.dart';
import 'core/project_identity.dart';
import 'core/runtime_flags.dart';
import 'core/safe.dart';
import 'core/telemetry.dart';
import 'core/uploader.dart' show Uploader;
import 'integration/bubble.dart';
import 'integration/instrument.dart';
import 'integration/nav_tracker.dart';
import 'integration/declared_calls.dart';
import 'integration/network_sampler.dart';
import 'integration/trace.dart' show Trace;
import 'integration/ai_calls.dart';
import 'integration/ai_providers.dart';
import 'integration/zone_timers.dart';
import 'meters/device_tier.dart';
import 'meters/flutter_meters.dart';
import 'meters/meter_axes.dart';
import 'meters/runtime_vitals.dart';
import 'meters/request_error_timer.dart';
import 'observers/candidate_rules.dart';
import 'observers/cold_start.dart';
import 'observers/cpu_scheduling.dart';
import 'observers/crash_reporter.dart';
import 'observers/crash_delivery.dart';
import 'observers/dev_posture.dart';
import 'observers/image_weight.dart';
import 'observers/leak_watch.dart';
import 'observers/lifecycle_axes.dart';
import 'observers/memory_meters.dart';
import 'observers/system_load.dart';
import 'observers/platform_channels.dart';
import 'observers/scheduler_latency.dart';
import 'observers/storage_latency.dart';
import 'observers/swallowed_errors.dart';
import 'observers/timer_leaks.dart';
import 'observers/unhandled_errors.dart';
import 'core/snapshot.dart';

/// The static facade. All members are static; state lives in the real modules.
class Boosthis {
  Boosthis._();

  static bool _booted = false;
  static bool _bootAttempted = false;
  static String? _consentInstallId;
  static bool _bubbleEnabled = true;

  /// ONE QUEUE FOR EVERY PERMISSION CHANGE, IN THE ORDER THEY HAPPENED.
  ///
  /// A withdrawal asks the server to delete this install and a grant asks it
  /// to register — the same install, from both sides. Fired independently
  /// they can be answered in either order, so a person who says no and then
  /// yes a second later can have the registration land FIRST and the delete
  /// land on top of it: the resumed session then measures and uploads under a
  /// credential for an install we have just deleted, and nothing anywhere
  /// says so. Each piece of consent work therefore waits for the one before
  /// it. The banner callback is never held up — nothing here is awaited by
  /// the caller.
  static Future<void> _consentWork = Future<void>.value();

  static void _enqueueConsentWork(Future<void> Function() body) {
    _consentWork = _consentWork.then((_) => body()).catchError((Object _) {});
  }

  /// Test seam: wait for every queued permission change to finish.
  static Future<void> consentWorkSettled() => _consentWork;

  static EndUserConsent getEndUserConsent() => EndUserConsentGate.state;

  /// Banner switch; registration is separate. Capture erasure credentials
  /// before the namespace sweep, then let the forget request out even when
  /// the new state forbids every other send.
  static EndUserConsent setEndUserConsent(Object? next) {
    if (next is! EndUserConsent) return EndUserConsentGate.state;
    final previous = EndUserConsentGate.state;
    final withdrawing =
        next == EndUserConsent.withheld && previous != EndUserConsent.withheld;
    final id = withdrawing ? Store.get(Telemetry.keyInstallId) : null;
    final token = withdrawing ? Telemetry.deleteToken : null;
    final memoryId = next == EndUserConsent.memoryOnly ? Telemetry.installId : null;
    final memoryToken = next == EndUserConsent.memoryOnly ? Telemetry.deleteToken : null;
    final memoryRead = next == EndUserConsent.memoryOnly
        ? Store.get(Telemetry.keyReadToken) : null;
    final memoryRegistered = next == EndUserConsent.memoryOnly && Telemetry.registered;
    final state = EndUserConsentGate.set(next);
    if (withdrawing) {
      CrashDelivery.reset(keepSubmitter: true);
      // Runs measured before the person said no do not leave after it.
      JobReporter.clear();
      Telemetry.stopCallRecovery();
      KillSwitch.stopActivationChase();
    }
    // Keep only current-process credentials in chosen memory-only mode; no
    // historical samples/timestamps survive the sweep and no key reaches disk.
    if (next == EndUserConsent.memoryOnly && memoryId != null) {
      Store.set(Telemetry.keyInstallId, memoryId);
      if (memoryToken != null) Store.set(Telemetry.keyDeleteToken, memoryToken);
      if (memoryRead != null) Store.set(Telemetry.keyReadToken, memoryRead);
      if (memoryRegistered) Store.set(Telemetry.keyRegistered, true);
    }
    if (next == EndUserConsent.withheld && id is String && token != null) {
      _enqueueConsentWork(() async {
        await Transmit.safeTransmitTrustedPayload(
          '${RuntimeFlags.apiBase}/installs/forget',
          {'installId': id, 'deleteToken': token},
        );
      });
    }
    // ANY move out of `withheld` is a resume, not only a move to `granted`.
    // Withdrawal swept the install id off the device, and a `memory-only`
    // kit measures and uploads exactly as a granted one does — it simply
    // keeps nothing on the device. Keyed on `granted` alone, a customer who
    // switched withheld → memory-only was left with a kit that could never
    // register again, because every registration path here needs an id. The
    // web and RN kits key this on the state LEFT BEHIND; so does this one.
    final resuming = next != EndUserConsent.withheld &&
        (next == EndUserConsent.granted || previous == EndUserConsent.withheld);
    if (resuming && _booted) {
      Safe.fire(CrashDelivery.launch);
      final restoreId = _consentInstallId;
      if (Telemetry.installId == null && restoreId != null) {
        Telemetry.enable(installId: restoreId);
      }
      // BEHIND whatever the queue is still holding — see [_consentWork].
      _enqueueConsentWork(() async {
        await Telemetry.ensureRegistered(explicit: true);
        await Kit.consent(force: true);
      });
    }
    return state;
  }

  /// Broadcast stream the bubble subscribes to for repaints. The facade owns
  /// it; a light tick is emitted after each recorded fact so the pill/panel can
  /// re-read [bubbleState]. Never carries data — just a repaint signal.
  static final StreamController<void> _bubbleTicks =
      StreamController<void>.broadcast(sync: false);

  /// A repaint signal stream for the adapter's bubble widget.
  static Stream<void> get bubbleChanges => _bubbleTicks.stream;

  // ── Boot ────────────────────────────────────────────────────────────────

  /// Start the kit from the adapter. [installId] is REQUIRED (Flutter follows
  /// the RN/web/node rule — an id is never auto-generated). [runtime] is the
  /// wire tag ("flutter"); [platform] is the REAL device platform. Idempotent,
  /// guest-safe, never throws.
  static void boot({
    required String installId,
    String runtime = 'flutter',
    String? apiBase,
    String? appName,
    String? inviteKey,
    bool? showBubble,
    String? stateDir,
    String? platform,
    // PRE-CONTACT quiet opt-out (parity with the RN kit's `issuesOnly`): stay
    // on issue signatures only until the server answers. Forwarded UNCHANGED to
    // Kit.start; never a veto once the server speaks. See
    // phone-kit-sharing-posture.md.
    bool? issuesOnly,
    Map<String, Object?>? posture,
    Map<String, Object?>? deviceTier,
    Iterable<Object?>? aiEndpoints,
    String? appOrigin,
    EndUserConsent? endUserConsent,
    // Calls this app makes that wait on purpose (a long-poll), by full
    // address without the query; a `:name` segment stands for the part that
    // changes. Matched on the device and never sent. See DeclaredCalls.
    Iterable<Object?>? declaredWaitCalls,
    // Started inside a background task's own isolate (Workmanager's
    // dispatcher, a background fetch handler). The kit registers as the same
    // install and sends the task's job runs, and nothing measured from a
    // process nobody is looking at: no collectors, no snapshot, no screens.
    bool backgroundTask = false,
  }) {
    Safe.fire(() {
      _bootAttempted = true;
      if (_booted) {
        if ((Telemetry.effectiveProjectKey == null && inviteKey != null) ||
            (Telemetry.registrationStatus == Telemetry.invalidInstallIdMarker &&
                !Telemetry.hasCredentials)) {
          Kit.start(installId: installId, projectKey: inviteKey);
        }
        return;
      }
      _consentInstallId = installId;

      // Cold-start reference point. The host calls start() from main(), so
      // first-frame minus this instant is a tight LOWER BOUND on the true
      // cold start (it excludes only pre-main engine bring-up). A background
      // task's isolate never draws a frame, so it has no cold start to mark.
      if (!backgroundTask) {
        markKitStart(DateTime.now().millisecondsSinceEpoch);
      }

      // Host-supplied context first (endpoint + platform + state scope dir).
      // apiBase must land BEFORE Kit.start: the entitlement check fires from
      // inside start(), and an ignored argument would silently talk to the
      // hosted service instead of the endpoint the host asked for.
      if (apiBase != null) RuntimeFlags.setApiBase(apiBase);
      if (backgroundTask) {
        Kit.configure(platform: platform, appDocumentsPath: stateDir);
        if (endUserConsent != null) setEndUserConsent(endUserConsent);
        Uploader.backgroundTask = true;
        _booted = Kit.start(
          installId: installId,
          appName: appName,
          projectKey: inviteKey,
          issuesOnly: issuesOnly,
        );
        return;
      }
      setDeclaredAiEndpoints(aiEndpoints);
      DeclaredCalls.declare(declaredWaitCalls);
      AiCalls.setAppOrigin(appOrigin);
      AiCalls.armObservation();
      // Screens and network are judged from this moment (screen_reach.dart).
      ScreenReach.noteStart();
      Kit.configure(platform: platform, appDocumentsPath: stateDir);
      // Scope must be known before a withheld start sweeps old durable keys.
      if (endUserConsent != null) setEndUserConsent(endUserConsent);

      // Freeze the one-shot dev-posture read from the compile-time facts.
      if (posture != null) {
        Safe.fire(() {
          readDevPosture(
            DevPostureFacts(
              debugMode: posture['debugMode'] == true,
              profileMode: posture['profileMode'] == true,
              debugPaintSizeEnabled: posture['debugPaintSizeEnabled'] == true,
            ),
          );
        });
      }

      // The device tier is CPU-derived inside device_tier from
      // Platform.numberOfProcessors already; the adapter's processor-count hint
      // is accepted for API symmetry but needs no extra wiring here.

      _bubbleEnabled = Bubble.resolveVisibility(showBubble);

      // Install the observer groups that need explicit wiring before they
      // report anything (each is a no-op until wired, so this flips them on).
      KillSwitch.subscribe(() {
        if (KillSwitch.isActive()) _installCollectors();
      });
      if (KillSwitch.isActive()) _installCollectors();

      // Let the Zone timer tracker attribute leaks to the current route.
      ZoneTimers.currentRouteResolver = () => NavTracker.currentRoute;

      _wireAxisContributors();

      // Turn the kit on (entitlement check + uploader ramp run off the hot
      // path inside Kit.start). inviteKey rides as the project key.
      _booted = Kit.start(
        installId: installId,
        appName: appName,
        projectKey: inviteKey,
        issuesOnly: issuesOnly,
      );
    });
  }

  /// Wire every meter/observer group's axis into the snapshot builder exactly
  /// once. Each contributor is Safe-wrapped by the snapshot, so a missing or
  /// throwing one is simply absent (fail-open), never a crash.
  static bool _contributorsWired = false;
  static void _installCollectors() {
    if (!KillSwitch.measurements.contains(_clearCollectors)) {
      KillSwitch.measurements.add(_clearCollectors);
    }
    Safe.fire(installLifecycleTracking);
    Safe.fire(installSwallowedErrorTracking);
    Safe.fire(installUnhandledErrorTracking);
    Safe.fire(installTimerLeakTracking);
    Safe.fire(installSchedulerLatencyTracking);
    Safe.fire(() => installCrashReporter(detailed: false));
  }

  static void _clearCollectors() => clearHeldMeasurements();

  /// Also used by the core lock transition when callers use low-level APIs
  /// without booting this facade.
  static void clearHeldMeasurements() {
    uninstallLifecycleTracking();
    uninstallSwallowedErrorTracking();
    uninstallUnhandledErrorTracking();
    uninstallPromiseRejectionTracking();
    uninstallSchedulerLatencyTracking();
    uninstallCrashReporter();
    FlutterMeters.clearMeters();
    clearMeters();
    clearRequestErrorTimerMeters();
    resetMemoryMeters();
    resetCpuScheduling();
    resetColdStart();
    resetImageWeight();
    resetStorageLatency();
    resetTimerLeaks();
    resetPlatformChannels();
    markLeakWatchUninstalled();
    NetworkSampler.clear();
    AiCalls.clearMeasurements();
    ZoneTimers.reset();
    Instrument.resetScreenTiming();
    NavTracker.reset();
  }
  static void _wireAxisContributors() {
    if (_contributorsWired) return;
    _contributorsWired = true;

    Snapshot.addAxisContributor((axes, samples) {
      FlutterMeters.addFrameAxes(axes);
    });
    Snapshot.addAxisContributor((axes, samples) {
      RuntimeVitals.addVitals(axes);
    });
    Snapshot.addAxisContributor((axes, samples) {
      _put(axes, 'deviceTier', deviceTierAxis());
      _put(axes, 'imageWeight', readImageWeight());
      _put(axes, 'memoryStability', readMemoryStability());
      final peakRss = readPeakRss();
      if (peakRss != null) axes['peakRss'] = peakRss;
      _put(axes, 'schedulerLatency', readSchedulerLatency());
      final cpuConsumption = readCpuConsumption();
      if (cpuConsumption != null) axes['cpuConsumption'] = cpuConsumption;
      final threadFootprint = readThreadFootprint();
      if (threadFootprint != null) axes['threadFootprint'] = threadFootprint;
      final schedulerClockMs =
          SchedulerLatencyInternals.monotonicElapsedMs;
      final blockingAsync = readBlockingAsync(schedulerClockMs);
      if (blockingAsync != null) axes['blockingAsync'] = blockingAsync;
      _put(axes, 'timerLeaks', readTimerLeaks());
      _put(axes, 'swallowedErrors', readSwallowedErrors());
      _put(axes, 'leakWatch', readLeakWatch());
      _put(
        axes,
        'devPosture',
        readDevPosture(const DevPostureFacts(debugMode: false)),
      );
      _put(axes, 'foregroundResidency', readForegroundResidency());
      _put(axes, 'backgroundRecovery', readBackgroundRecovery());
      _put(axes, 'dimensionChurn', readDimensionChurn());
      _put(axes, 'appearanceChurn', readAppearanceChurn());
      _put(axes, 'memoryWarnings', readMemoryWarnings());
      _put(axes, 'navDeadTime', NavTracker.readNavDeadTime());
      // Pending join counts still have to travel: _put removes null-score
      // axes, which would hide precisely the slow presses this axis explains.
      axes['pressToScreen'] = NavTracker.readPressToScreen();
      final fg = foregroundActiveMs();
      _put(axes, 'unhandledErrors', readUnhandledErrors(fg));
      final upstreamCache = readUpstreamCache();
      if (upstreamCache != null) axes['upstreamCache'] = upstreamCache;
      final routeFailures = readRouteFailures();
      if (routeFailures != null) axes['routeFailures'] = routeFailures;
      axes['timerHealth'] = readTimerHealth();
      axes['backgroundWork'] = readBackgroundWorkUnavailable();
      axes['liveConnections'] = readLiveConnectionsUnavailable();
      axes['uptimeStability'] = readUptimeStabilityUnavailable();
      axes['idle'] = readIdleUnavailable();

      // coldStart / crashFree / storageLatency - the three axes the in-app
      // panel has always listed. Each stays OMITTED until it has honest data
      // (first frame / 5-minute window / 5 probe samples), so a warming tile
      // is a real gate rather than a broken promise.
      _put(axes, 'coldStart', readColdStart());
      _put(axes, 'crashFree', readCrashFree());
      // storageLatency is attached DIRECTLY rather than through _put, for the
      // same reason platformChannels is: when there is no writable state dir
      // the observer returns a self-explaining {present, measurable: 0, reason}
      // object, and _put's honesty gate would drop it - leaving the tile
      // warming forever on a device that can never produce a reading. A null
      // (still collecting samples) is still omitted.
      final storage = readStorageLatency();
      if (storage != null) axes['storageLatency'] = storage;
      // storageFailures — the SAME observation point as storageLatency, kept
      // separate because a slow store and a failing store are different
      // problems (docs/local-store-reading-contract.md). Attached directly for
      // the same reason its sibling is: the no-store case is a self-explaining
      // {present, measurable: 0, reason} object that _put's honesty gate would
      // drop, leaving a tile warming forever on a device with nowhere to write.
      final storageFails = readStorageFailures();
      if (storageFails != null) axes['storageFailures'] = storageFails;
      final systemLoad = readSystemLoad();
      if (systemLoad != null) axes['systemLoad'] = systemLoad;
      // network — attached directly rather than through _put: while the app
      // holds declared names the reading travels even unscored (pending, with
      // its counts), so a window in which every call was declared reads
      // "nothing judged", never "good" and never silence. networkReading
      // keeps the old warming absence when nothing is declared.
      final net = NetworkSampler.getStats();
      final network = networkReading(
        _networkStatsFrom(net),
        timed: NetworkSampler.timedCount > 0,
        declared: DeclaredCalls.counts(),
        namesHeld: DeclaredCalls.hasNames(),
      );
      if (network != null) axes['network'] = network;

      // patchLag — mandatory on every kit. Emitted ONLY when the adapter wired
      // a build time (readPatchLag returns null = honest absence otherwise);
      // its scored shape passes _put's honesty gate. Same key/shape/gate as the
      // Ruby & .NET kits.
      _put(axes, 'patchLag', BuildIdentity.readPatchLag());

      // platformChannels — a NEW Flutter axis, OPT-IN. Unlike every other axis
      // it is attached DIRECTLY (never through _put), because the contract
      // requires it to upload even when NOT measurable: a self-explaining
      // {present:true, measurable:0, reason:...} tile beats warming forever.
      axes['platformChannels'] = readPlatformChannels();

      // budget / baseline / frameFloor — the last three axes the port contract
      // and the in-app panel promise. The MATH has always been here and unit
      // tested; nothing ever handed it the live rings, so three tiles warmed
      // forever on every Flutter project. Each still returns null until its own
      // gate is met (20 samples on one route / 6 samples on one route / 3
      // completed 10s frame windows), so _put keeps a genuinely-not-ready tile
      // warming rather than inventing a zero.
      final routes = _routeSeriesFrom(samples);
      _put(axes, 'budget', computeBudget(routes));
      _put(axes, 'baseline', computeBaselineScore(routes));
      _put(
        axes,
        'frameFloor',
        computeFrameFloor(FlutterMeters.frameSpans(), Telemetry.nowMs()),
      );
    });
  }

  /// Group the measurement ring into per-route ordered durations — the shape
  /// the route-based axes consume. The ring is already oldest-first and that
  /// order is preserved per route, which is what lets those axes compare a
  /// route's FIRST samples against its LATEST. Route labels never leave this
  /// method: they are the grouping key and nothing more.
  static List<RouteSeries> _routeSeriesFrom(
    List<Map<String, Object?>> samples,
  ) {
    return Safe.run<List<RouteSeries>>(<RouteSeries>[], () {
      final byRoute = <String, List<int>>{};
      for (final s in samples) {
        final route = s['route'];
        final duration = s['durationMs'];
        if (route is! String || duration is! num) continue;
        (byRoute[route] ??= <int>[]).add(duration.round());
      }
      return byRoute.values.map((d) => RouteSeries(d)).toList();
    });
  }

  /// Add an axis only when it is a real, non-pending map — an absent axis stays
  /// absent (never emitted as a zero), matching the frozen warming contract.
  static void _put(Map<String, Object?> axes, String key, Object? axis) {
    if (axis is! Map) return;
    final m = Map<String, Object?>.from(axis);
    // A pending axis (null score, or an explicit measurable:0 sentinel) is not
    // yet honest data — leave it out entirely.
    if (m['score'] == null &&
        m['measurable'] != 1 &&
        m['tier'] == null &&
        m['rating'] != 'not-scored') {
      return;
    }
    axes[key] = m;
  }

  static NetworkStats _networkStatsFrom(Map<String, Object?> s) {
    int i(Object? v) => v is int ? v : (v is num ? v.round() : 0);
    return NetworkStats(
      attemptCount: i(s['attemptCount']),
      completedCount: i(s['completedCount']),
      failedCount: i(s['failedCount']),
      timeoutCount: i(s['timeoutCount']),
      stallCount: i(s['stallCount']),
      durations: <int>[i(s['p75Ms'])],
      worstMs: i(s['worstMs']),
    );
  }

  // ── Zone runner ───────────────────────────────────────────────────────────

  /// Run the host [body] inside the pure package's counting Zone (timer leaks +
  /// unhandled async errors). Never throws from the kit path; if the runner
  /// itself fails the caller (adapter) still runs [body] directly.
  static void run(void Function() body) {
    ZoneTimers.run<void>(
      body,
      onError: (Object e, StackTrace s) {
        Safe.fire(() {
          noteUnhandledError();
          installCrashReporter(detailed: false);
          capture(e, s, crashKindUncaught);
          // The zone hands [e] on to its parent next. In a Flutter app that
          // reaches PlatformDispatcher.onError too: one escape, one record.
          noteHandedToParentZone(e);
        });
      },
    );
  }

  // ── Frame pipeline ──────────────────────────────────────────────────────

  /// One engine `FrameTiming`, in microseconds, from the adapter's
  /// `addTimingsCallback` bridge. Guest-safe.
  static void recordFrame({
    required int buildMicros,
    required int rasterMicros,
    required int totalMicros,
    int vsyncOverheadMicros = 0,
  }) {
    Safe.fire(() {
      if (!KillSwitch.isActive()) return;
      FlutterMeters.recordFrame(
        FrameSample(
          buildMicros: buildMicros,
          rasterMicros: rasterMicros,
          vsyncOverheadMicros: vsyncOverheadMicros,
          totalSpanMicros: totalMicros,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      // Phone windows advance only while foregrounded. A minute in a pocket is
      // not a minute over which a Dart Timer failed to behave.
      sampleTimerHealth(foregroundActiveMs());
      // A frame is also how a screen ARRIVES. If a route push is still waiting
      // to be drawn, this frame closes it and files the one measurement this
      // kit's unit of work produces — without this line an app wired exactly as
      // the install guide describes registers, uploads snapshots and reports
      // every meter, while never sending a single timing.
      Instrument.screenDrawn();
      _tick();
    });
  }

  /// Cold-start probe: the first frame rasterized. Latched once - later
  /// frames never overwrite it, because the FIRST frame is the cold start.
  static void markFirstFrame() {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() {
      markFirstFrameAt(DateTime.now().millisecondsSinceEpoch);
      _tick();
    });
  }

  /// Take one storage-latency probe sample. The pure package never schedules
  /// its own timers, so the adapter calls this on a slow cadence. Async and
  /// guest-safe: the probe swallows its own failures and never reaches the
  /// host, and an unwritable state dir becomes a self-explaining tile rather
  /// than a permanently warming one.
  static void sampleStorageProbe() {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() => unawaited(sampleStorage()));
  }

  // ── Errors (monitor-only — the adapter always delegates afterwards) ────────

  /// A `FlutterError.onError` detail. RECORD ONLY; the adapter delegates to the
  /// host's previous handler. Guest-safe.
  ///
  /// [exception] is the thrown object itself and [widgetSite] the
  /// `file.dart:line` of the widget Flutter names as the cause, when it names
  /// one. Neither makes this a crash; both are remembered briefly so that a
  /// host handing the same error on to its zone or to PlatformDispatcher gets
  /// a crash that says where Flutter caught it.
  static void recordFlutterError({
    String? summary,
    String? library,
    bool silent = false,
    String? stack,
    Object? exception,
    String? widgetSite,
  }) {
    Safe.fire(() {
      if (!KillSwitch.isActive()) return;
      noteUnhandledError();
      if (summary != null) noteSwallowedError(summary);
      noteFrameworkError(exception, library: library, widgetSite: widgetSite);
      // Flutter drew an error widget and carried on: this is never a crash.
      _tick();
    });
  }

  /// Which packages are the app's own, worked out by the adapter on the
  /// device, and whether this is a debug build. Kept on the device: the list
  /// only decides which crash frame is labelled as the app's. Guest-safe.
  static void recordAppCode({
    Iterable<String> packages = const <String>[],
    bool debugBuild = false,
  }) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() => setCrashAppContext(appPackages: packages, debugBuild: debugBuild));
  }

  /// A `PlatformDispatcher.onError` pair. RECORD ONLY. Guest-safe.
  /// [errorObject] is the thrown object itself, which names the crash; the
  /// text [error] is only used when an older adapter sends nothing else.
  static void recordPlatformError({
    String? error,
    String? stack,
    Object? errorObject,
  }) {
    Safe.fire(() {
      // The kit's own zone already recorded this very object and handed it on
      // to the root zone, which is how it got here: it is the same escape.
      if (!KillSwitch.isActive()) return;
      final thrown = errorObject;
      if (thrown == null || !spendZoneHandOver(thrown)) {
        noteUnhandledError();
        capture(errorObject ?? error, _asStack(stack), crashKindUnhandledRejection);
      }
      _tick();
    });
  }

  /// Chained `debugPrint` volume for the leak-watch axis. Only the LENGTH ever
  /// reaches the kit — never the message text (PII contract). Guest-safe.
  static void recordLogLine({int length = 0}) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() {
      if (length <= 0) return;
      noteSwallowedError();
    });
  }

  // ── Background jobs ───────────────────────────────────────────────────────

  static bool _saidJobKitNotStarted = false;

  /// The line a job run earns when the kit was never started in the isolate
  /// the job runs in — Workmanager's dispatcher, most often, where `main()`
  /// never ran. Said once per isolate; the job itself runs untouched.
  static const String jobKitNotStartedLine =
      '[boosthis] Boosthis is not filing this background job run: the kit '
      'has not been started in the isolate the job runs in. Workmanager runs '
      'a task in a background isolate of its own, where main() never ran. '
      'Start the kit at the top of the task with the same settings as main() '
      'plus backgroundTask: true, then await Boosthis.flushJobRuns() before '
      'the task returns.';

  /// Can a run filed in this isolate ever leave it? Says once why not when
  /// the kit was never started here. A kit that was started and refused (an
  /// installId that is not a UUID, the environment switch) already said why.
  static bool _jobChannelReady() {
    if (JobReporter.hasSubmitter) return true;
    if (!_bootAttempted && !_saidJobKitNotStarted) {
      _saidJobKitNotStarted = true;
      KitLineSink.say(jobKitNotStartedLine);
    }
    return false;
  }

  /// Time one run of a background job and file it under [name] — the name as
  /// written in the app, how long it took, and whether it worked. Written
  /// once around the work, for example inside Workmanager's task:
  ///
  ///     Workmanager().executeTask((task, input) async {
  ///       // First the kit, started as main() starts it, plus
  ///       // backgroundTask: true (the README shows the whole line).
  ///       final ok = await Boosthis.trackJob(task, () => syncNow(),
  ///           succeeded: (ok) => ok);
  ///       await Boosthis.flushJobRuns();
  ///       return ok;
  ///     });
  ///
  /// A run that THROWS did not work, and the exception reaches the caller
  /// untouched. Work that answers failure by RETURNING it — Workmanager's
  /// `false` — does not throw, so without [succeeded] that run is filed as
  /// one that worked: pass the judgement in, because only the app knows what
  /// its own return value means.
  ///
  /// Never fails the job: a kit that is switched off, or a name its screen
  /// refuses, leaves the work to run exactly as it would have without this
  /// call.
  static Future<T> trackJob<T>(
    String name,
    FutureOr<T> Function() work, {
    bool Function(T result)? succeeded,
  }) async {
    if (!Safe.run<bool>(false, _jobChannelReady)) return await work();
    final watch = Stopwatch()..start();
    final T result;
    try {
      result = await work();
    } catch (_) {
      _fileJobRun(name, watch.elapsedMilliseconds, false);
      rethrow;
    }
    final judge = succeeded;
    final ok = judge == null ? true : Safe.run<bool>(true, () => judge(result));
    _fileJobRun(name, watch.elapsedMilliseconds, ok);
    return result;
  }

  static void _fileJobRun(String name, int durationMs, bool ok) {
    Safe.fire(() {
      JobReporter.reportJobRun(job: name, durationMs: durationMs, ok: ok);
    });
  }

  /// File one run of a background job measured somewhere else — a
  /// scheduler's own callback, say. [finishedAgoMs] is for a run whose
  /// bookkeeping is written after the fact. Returns whether the run was kept.
  static bool reportJobRun({
    required String job,
    required int durationMs,
    required bool ok,
    int finishedAgoMs = 0,
  }) {
    return Safe.run<bool>(false, () {
      if (!_jobChannelReady()) return false;
      return JobReporter.reportJobRun(
        job: job,
        durationMs: durationMs,
        ok: ok,
        finishedAgoMs: finishedAgoMs,
      );
    });
  }

  /// Send every job run still held, now. A background task awaits this
  /// before it returns, because the phone may stop its isolate straight
  /// after. Returns the runs accepted. Never throws.
  static Future<int> flushJobRuns() =>
      Safe.runAsync<int>(0, JobReporter.flushAll);

  // ── Lifecycle / metrics / brightness ──────────────────────────────────────

  /// A `didChangeAppLifecycleState`. [state] is `AppLifecycleState.name`
  /// ("resumed"/"paused"/"inactive"/"detached"/"hidden"). Guest-safe.
  static void recordLifecycle(String state) {
    if (KillSwitch.stoppedUntilRestart) return;
    Safe.fire(() {
      final active = state == 'resumed';
      if (active) {
        Safe.fireAsync(Telemetry.onForeground);
        Safe.fireAsync(() async { await KillSwitch.check(force: true); });
      }
      if (!KillSwitch.isActive()) return;
      noteLifecycleState(active);
      // A screen still waiting to be drawn when the app leaves the screen is
      // not graded: the person was not waiting for it. Told the raw state,
      // because `inactive` keeps the app on display.
      Instrument.noteAppLifecycle(state);
      // The same transition, read for a different question: not "was this
      // measurement taken while the app slept?" but "what did the platform
      // let the app DO while it slept?" — the phone's half of the record of
      // what a platform allows. See core/device_facts.dart.
      noteDeviceLifecycle(active);
      if (!active) {
        CrashDelivery.historyTick(force: true);
        // A job run still held leaves now: the process may not be woken
        // again for hours.
        Safe.fireAsync(() => JobReporter.flushIfDue(exiting: true));
        // The app is going away and may not come back as this process.
        // Nothing is left in flight — the uploader's timer is what stops — but
        // the reporting accumulator's polling-dedupe key is dropped so the
        // first pass after a resume counts as a genuinely new sighting rather
        // than being folded into the last one before the suspend.
        CandidateRules.onSuspend();
      }
      _tick();
    });
  }

  /// A `didChangeMetrics` reading (physical pixels). Counts a dimension churn
  /// event; raw sizes are never retained. Guest-safe.
  static void recordMetrics({
    double widthPx = 0,
    double heightPx = 0,
    double devicePixelRatio = 1.0,
  }) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(noteDimensionChange);
  }

  /// A `didChangePlatformBrightness`. Counts an appearance churn event; the
  /// brightness value itself is never retained. Guest-safe.
  static void recordBrightness(String name) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(noteAppearanceChange);
  }

  /// A `didHaveMemoryPressure`. Samples the memory meters. Guest-safe.
  static void recordMemoryPressure() {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() {
      sampleMemory();
      noteMemoryWarning();
      // The same event, read as a fact about the PLATFORM rather than about
      // this app: an OS that warns before killing gives an app a chance to
      // release memory, and code written for this platform needs to know
      // whether that chance exists. Positive-only — see device_facts.dart.
      noteLowMemoryWarning();
    });
  }

  /// Who made this handset, if the host app already knows (a device-info
  /// plugin, say). Optional and dropped unless it is one of a closed list of
  /// manufacturers: several Android vendors ship their own process killers
  /// and genuinely change whether backgrounded work runs, so a fact observed
  /// on one of them is filed apart from the OS's own behaviour. Guest-safe.
  static void recordDeviceVendor(String? manufacturer) {
    if (!KillSwitch.isActive()) return;
    setDeviceVendor(manufacturer);
  }

  /// Which Apple device this is, if the host app already knows.
  ///
  /// `dart:io` reports `ios` for an iPad, and iPadOS is a different platform
  /// with different background rules — an iPad's answer filed under iOS is a
  /// wrong answer rather than an imprecise one. So on Apple hardware this kit
  /// reports nothing at all until the app says which device it is running on;
  /// one call at startup (from `device_info_plus`, say) is what lets an iPhone
  /// or iPad contribute what it observes. `iosMajor` and `androidApi` are
  /// optional overrides for the numbers the kit already reads off the OS's own
  /// version string; pass them only if you have better ones. Guest-safe.
  static void recordDeviceIdentity({
    bool? isPad,
    int? iosMajor,
    int? androidApi,
  }) {
    Safe.fire(() {
      if (!KillSwitch.isActive()) return;
      setDeviceIdentity(
        isPad: isPad,
        iosMajor: iosMajor,
        androidApi: androidApi,
      );
    });
  }

  // ── Navigation ────────────────────────────────────────────────────────────

  /// The adapter hands over its bounded look for the app's root navigator.
  static void setNavigationLook(NavigationLook? Function()? look) {
    ScreenReach.setNavigationLook(look);
  }

  /// The adapter installed its chained HttpOverrides from the start call.
  static void noteNetworkInstalled() {
    ScreenReach.noteNetworkInstalled();
  }

  static void recordNavigationObserverInstalled() {
    if (!KillSwitch.isActive()) return;
    NavTracker.observerInstalled = true;
  }

  /// A route transition from the adapter's NavigatorObserver. Only the
  /// templated route NAME is ever used — never RouteSettings.arguments.
  /// Guest-safe.
  static void recordNav({
    required String action,
    String? route,
    String? previousRoute,
  }) {
    Safe.fire(() {
      if (!KillSwitch.isActive()) return;
      NavTracker.observerInstalled = true;
      final now = Trace.nowMs();
      switch (action) {
        case 'push':
          NavTracker.pushRoute(route ?? '', now);
          if (route != null) {
            Instrument.screenMountStarted(route);
          }
          break;
        case 'pop':
          NavTracker.popRoute();
          // A route that went away before it was ever drawn is not a screen
          // anyone waited for: forget it rather than charging the next frame
          // with a wait for a screen nobody saw. A route removed from beneath
          // the pending one leaves it alone.
          Instrument.forgetScreenIfPending(route);
          break;
        case 'remove':
          NavTracker.removeRoute(route ?? '');
          Instrument.forgetScreenIfPending(route);
          break;
        case 'replace':
          NavTracker.replaceRoute(route ?? '', now);
          if (route != null) {
            Instrument.screenMountStarted(route);
          }
          break;
      }
      _tick();
    });
  }

  // ── Re-render profiler ──────────────────────────────────────────────────

  /// A subtree rebuild from `BoosthisProfiler`. [id] is a stable, code-defined
  /// screen label — never user-derived. Guest-safe.
  static void recordReRender({required String id}) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() {
      // reRenders is a display-only axis; a rebuild note doubles as a
      // dimension-free appearance signal for the additive meters.
      // The count is coordinate-free and label-only.
      noteAppearanceChange();
    });
  }

  // ── Outbound network ──────────────────────────────────────────────────────

  /// One outbound request lifecycle from the chained HttpOverrides. Only a
  /// coarse duration + a stalled flag reach the sampler — never the URL, host,
  /// headers, body or status. Guest-safe.
  static void recordOutbound({
    String? host,
    int durationMs = 0,
    bool stalled = false,
  }) {
    Safe.fire(() {
      if (!KillSwitch.isActive()) return;
      final d = durationMs.isFinite && durationMs > 0 ? durationMs : 0;
      NetworkSampler.record(
        durationMs: d.toDouble(),
        outcome: stalled ? NetworkOutcome.stall : NetworkOutcome.ok,
      );
      _tick();
    });
  }

  /// One outbound call the developer declared as waiting on purpose (a
  /// long-poll; docs/held-open-calls.md, "Waits declared on purpose"). An
  /// answered call is kept out of the network reading and counted instead. A
  /// call that ended without an answer still counts as a failed attempt, with
  /// no duration — never as a stall. [rule] is the opaque handle the match
  /// returned, never the address. Guest-safe.
  static void recordDeclaredOutbound(
    DeclaredCallRule? rule, {
    int durationMs = 0,
    bool answered = true,
  }) {
    Safe.fire(() {
      if (answered) {
        DeclaredCalls.noteExcluded(rule, durationMs);
      } else {
        NetworkSampler.recordDeclaredFailure(outcome: NetworkOutcome.error);
      }
      _tick();
    });
  }

  /// Classify one request at the adapter's actual send boundary. The address is
  /// used only by the in-process classifier and is never retained or emitted.
  static AiCallHandle? recordOutboundSent({
    required String host,
    required String method,
    required String path,
  }) {
    return Safe.run<AiCallHandle?>(null, () {
      return AiCalls.sent(host: host, method: method, path: path);
    });
  }

  /// Register the adapter's identity check for its chained HttpOverrides.
  /// The callback and override identity remain in process; only a count can
  /// enter the aiCalls axis.
  static void setHttpOverridesCurrentProbe(bool Function()? probe) {
    Safe.fire(() {
      AiCalls.setHttpOverridesCurrentProbe(probe);
    });
  }

  /// Close the numbers-only AI call handle when the response or error arrives.
  static void recordOutboundFinished(
    AiCallHandle? call, {
    int durationMs = 0,
    bool failed = false,
  }) {
    Safe.fire(() {
      AiCalls.finished(call, durationMs: durationMs, failed: failed);
    });
  }

  /// Record the cache verdict stamped on a reply the app received.
  static void recordUpstreamCacheReply(
    String? Function(String name) readHeader,
  ) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() => noteUpstreamCacheReply(readHeader));
  }

  /// Attribute an outbound completion to the screen active when it was sent.
  static void recordRouteOutboundResult({
    required String? route,
    required bool failed,
  }) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() => noteRouteOutboundResult(route, failed: failed));
  }

  static String? get currentRoute => NavTracker.currentRoute;

  // ── Image cache ──────────────────────────────────────────────────────────

  /// A periodic `PaintingBinding.instance.imageCache` reading for the
  /// imageWeight axis. Guest-safe.
  static void recordImageCache({
    int currentSizeBytes = 0,
    int liveImageCount = 0,
    int currentSize = 0,
    int maximumSizeBytes = 0,
  }) {
    Safe.fire(() {
      if (!KillSwitch.isActive()) return;
      recordCacheSample(currentSizeBytes, liveImageCount);
    });
  }

  // ── Bubble ────────────────────────────────────────────────────────────────

  /// The current bubble state the adapter paints: a label, an optional score
  /// string, and the axis tiles. Never throws; returns an empty-ish map on any
  /// failure. The adapter interprets nothing — it renders what is here.
  static Map<String, Object?> bubbleState() {
    // Resolve this before building the display shape so every return path,
    // including Safe.run's fallback, carries the answer the Flutter widget
    // consumes. The resolver independently fail-closes the absolute kill switch.
    final visible = Safe.run<bool>(
      false,
      () => _bubbleEnabled && Bubble.bubbleEnabled(),
    );
    return Safe.run<Map<String, Object?>>(
      <String, Object?>{
        'visible': visible,
        'label': 'Boosthis',
        'project': PROJECT_UNKNOWN_TEXT,
        'score': null,
        'tiles': const <Object?>[],
      },
      () {
        if (!visible) {
          return <String, Object?>{
            'visible': false,
            'label': 'Boosthis',
            'project': PROJECT_UNKNOWN_TEXT,
            'score': null,
            'tiles': const <Object?>[],
          };
        }
        final panel = Bubble.panelShape();
        final scoreVal = panel['score'];
        final rawAxes = panel['axes'];
        final tiles = <Object?>[];
        if (rawAxes is List) {
          for (final row in rawAxes) {
            if (row is! Map) continue;
            final score = row['score'];
            tiles.add(<String, Object?>{
              'key': row['key'],
              'label': row['label'],
              'value': score is num ? score.toString() : null,
              'present': score is num,
            });
          }
        }
        final state = <String, Object?>{
          'visible': true,
          'label': 'Boosthis',
          'project': panel['project'] is String
              ? panel['project']
              : PROJECT_UNKNOWN_TEXT,
          'installId': panel['installId'],
          'score': scoreVal is num ? scoreVal.toString() : null,
          'tiles': tiles,
        };
        // A registered-but-silent (or unregistered, or id-rejected) install must
        // say so in the panel — otherwise a healthy-looking bubble hides a
        // dashboard that stays empty forever. The adapter renders whatever kind
        // is here; the copy is code-defined and carries no server text.
        final notice = panel['notice'];
        if (notice is Map && notice['kind'] is String) {
          state['notice'] = notice['kind'];
          if (notice['reason'] is String) {
            state['uploadFailReason'] = notice['reason'];
          }
          if (notice['lost'] is num) {
            state['uploadsLost'] = notice['lost'];
          }
        }
        // The "Measurements dropped" figure, when there is one. Like the notice,
        // this carries only a count + code-defined cause markers; the adapter
        // maps the markers to its own literal words and shows nothing at all when
        // the key is absent.
        final drops = panel['drops'];
        if (drops is Map && drops['count'] is num) {
          final causes = drops['causes'];
          state['drops'] = <String, Object?>{
            'count': drops['count'],
            'causes': causes is List
                ? causes.whereType<String>().toList()
                : const <String>[],
          };
        }
        return state;
      },
    );
  }

  /// Test seam for exercising the adapter's state-to-widget visibility
  /// contract without booting uploader/background work.
  static void setBubbleOptionForTests(bool? option) {
    _bubbleEnabled = Bubble.resolveVisibility(option);
  }

  // ── Internals ────────────────────────────────────────────────────────────

  static void _tick() {
    Safe.fire(() {
      if (_bubbleTicks.hasListener) _bubbleTicks.add(null);
    });
  }

  static StackTrace? _asStack(String? s) {
    if (s == null || s.isEmpty) return null;
    return StackTrace.fromString(s);
  }
}
