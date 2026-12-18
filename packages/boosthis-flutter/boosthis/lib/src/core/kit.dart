import 'dart:async';

import 'build_identity.dart';
import 'activation_notice.dart';
import 'integrity.dart';
import 'job_reporter.dart';
import 'kill_switch.dart';
import 'kit_version.dart';
import 'runtime_flags.dart';
import 'project_identity.dart';
import 'safe.dart';
import 'sample_uploader.dart';
import 'samples.dart';
import 'score.dart';
import 'snapshot.dart';
import 'start_announce.dart';
import 'store.dart';
import 'telemetry.dart';
import 'uploader.dart';
import '../integration/span_emitter.dart';
import '../integration/span_scope.dart';
import '../integration/trace.dart';
import '../observers/candidate_rules.dart';
import '../observers/crash_reporter.dart'
    show flushCrashes, setCrashSubmitter, uninstallCrashReporter;

/// The public facade of the Flutter kit — the pure-Dart surface the thin
/// `boosthis_flutter` adapter drives, and the only thing a developer touches
/// directly for a manual integration.
///
/// Every method is crash-contained via [Safe]: if any of it fails, the host app
/// carries on exactly as if Boosthis were not installed. Nothing here blocks the
/// UI isolate — registration, entitlement checks and uploads all run off the
/// hot path.
///
/// ONBOARDING CONTRACT: [enable] REQUIRES an `installId` (a UUID). The kit never
/// invents one.
class Kit {
  Kit._();
  static void Function()? _stopCrashGateListener;

  /// The runtime tag on the wire.
  static const String runtime = Telemetry.runtime;

  /// The kit's own version.
  static const String version = RUNTIME_VERSION;

  /// Configure host-supplied context BEFORE starting. The adapter calls this
  /// with the device platform ("ios"/"android"/"macos"/"windows"/"web") and the
  /// app's own documents/support directory (used for scope hashing + state).
  /// Optional build metadata powers the patchLag axis.
  static void configure({
    String? platform,
    String? appDocumentsPath,
    int? buildTimeMs,
    String? buildCommit,
    String? kitRoot,
  }) {
    Safe.fire(() {
      if (platform != null) Telemetry.setPlatform(platform);
      if (appDocumentsPath != null) Store.setHostAppPath(appDocumentsPath);
      if (buildTimeMs != null || buildCommit != null) {
        BuildIdentity.setBuildInfo(
          buildTimeMs: buildTimeMs,
          buildCommit: buildCommit,
        );
      }
      if (kitRoot != null) Integrity.setKitRoot(kitRoot);
    });
  }

  /// Turn the kit on and start the background uploader. REQUIRES [installId].
  /// Safe to call more than once — the expensive parts are gated on stored
  /// state. Returns true when the kit is now enabled.
  static bool start({
    required String installId,
    String? appName,
    String? projectKey,
    bool? shareMeterWithAI,
    // PRE-CONTACT quiet opt-out (parity with the RN kit's `issuesOnly`): stay
    // on issue signatures only until the server answers. Never a veto once the
    // server speaks. See phone-kit-sharing-posture.md.
    bool? issuesOnly,
    String? platform,
    String? appDocumentsPath,
  }) {
    return Safe.run<bool>(false, () {
      if (RuntimeFlags.disabled || KillSwitch.stoppedUntilRestart) return false;
      if (platform != null || appDocumentsPath != null) {
        configure(platform: platform, appDocumentsPath: appDocumentsPath);
      }
      final restartingDissolved =
          KillSwitch.state()['status'] == KillSwitch.dissolved;
      if (restartingDissolved && !KillSwitch.beginRestartProbe()) return false;
      final ok = Telemetry.enable(
        installId: installId,
        appName: appName,
        projectKey: projectKey,
        shareMeterWithAI: shareMeterWithAI,
        issuesOnly: issuesOnly,
      );
      if (!ok && !Telemetry.isUuid(installId)) {
        // A refused id used to be silent, so an app that kept a placeholder
        // never reached us and its developer had no line to read.
        StartAnnounce.warnInstallIdRefused();
      }
      if (ok) {
        // Join the two halves of the span channel: the emitter buffers, the
        // uploader ships. Wiring the submitter is ALSO the retention gate —
        // SpanEmitter.record() drops everything while it is null, so a kit
        // that was never started never even holds a span in memory.
        SpanEmitter.setSubmitter(Uploader.postSpans);
        SampleUploader.configure(
          submitter: Uploader.postSamples,
          authorized: Uploader.canUpload,
          waiting: () => Uploader.waitingForActivation,
        );
        Telemetry.setFullTelemetryListener((sharing) {
          SampleUploader.configure(
            submitter: sharing ? Uploader.postSamples : null,
            authorized: Uploader.canUpload,
            waiting: () => Uploader.waitingForActivation,
          );
        });
        Uploader.setSpanSource(
          drain: SpanEmitter.drain,
          requeue: SpanEmitter.requeue,
        );
        // Begin the bounded first-confirmation ladder at launch. A fresh install
        // has no credential yet, so those early steps cost no request; the
        // post-registration edge below restarts an exhausted ladder.
        if (!restartingDissolved) KillSwitch.chaseFirstActivation();
        // Off the hot path, in order: register with the server (mints this
        // install's tokens — nothing can authenticate an upload without them),
        // then the entitlement check. The uploader will not send anything
        // until that check answers `active`.
        Safe.fireAsync(() async {
          final hadCredentials = Telemetry.hasCredentials;
          final registered = await Telemetry.ensureRegistered(
            projectKey: projectKey,
            explicit: true,
          );
          if (restartingDissolved) Telemetry.stopCallRecovery();
          // Registration can finish after the launch chase has exhausted all
          // five credential-less steps. Restart it the moment a credential is
          // minted so this install does not wait for the ordinary heartbeat.
          if (!restartingDissolved && registered &&
              !hadCredentials && Telemetry.hasCredentials) {
            KillSwitch.chaseFirstActivation();
            flushCrashes();
          }
          final verdict = await KillSwitch.check(launch: true);
          if (restartingDissolved && verdict == null) {
            KillSwitch.stoppedUntilRestart = true;
            Store.writesFrozen = true;
            Uploader.stop();
            Telemetry.stopCallRecovery();
            KillSwitch.stopActivationChase();
            return;
          }
          if (KillSwitch.stoppedUntilRestart) return;
          KillSwitch.restartProbe = false;
          Uploader.start();
          KillSwitch.chaseFirstActivation();
        });
        // Problem reporting: the accumulator holds the recurring signatures,
        // the uploader owns the wire. Registered here so a kit that never
        // starts can never send, and cleared by forget(). Idempotent — a
        // second start replaces the same two closures. See
        // docs/kit-problem-reporting-contract.md.
        CandidateRules.setCandidateSubmitter(Uploader.postCandidates);
        CandidateRules.setResolutionSubmitter(Uploader.postResolutions);
        // Crash reports ride the same always-on channel. Without this join the
        // reporter captures, redacts and PERSISTS crashes that nothing ever
        // sends — a file that grows on the device while the project page reads
        // "no crashes". Flush once here as well: the reporter is installed
        // before this line, so its own restore-and-flush found no submitter.
        setCrashSubmitter(Uploader.postCrashes);
        // Background-job runs: the same always-on gate as crashes. Wiring the
        // submitter is also what lets a run be held at all — a kit that was
        // never started keeps nothing.
        JobReporter.configure(
          submitter: Uploader.postJobRuns,
          authorized: Uploader.canReportJobs,
        );
        _stopCrashGateListener ??= KillSwitch.subscribe(() {
          if (KillSwitch.isActive()) {
            setCrashSubmitter(Uploader.postCrashes);
            flushCrashes();
          }
        });
        flushCrashes();
        if (!restartingDissolved) Uploader.start();
      }
      return ok;
    });
  }

  /// Alias kept for onboarding symmetry with the sibling kits' explicit
  /// `enableTelemetry`. Identical behaviour to [start].
  static bool enable({
    required String installId,
    String? appName,
    String? projectKey,
    bool? shareMeterWithAI,
    bool? issuesOnly,
  }) {
    return start(
      installId: installId,
      appName: appName,
      projectKey: projectKey,
      shareMeterWithAI: shareMeterWithAI,
      issuesOnly: issuesOnly,
    );
  }

  /// Run the entitlement check-in (gate 1). Returns the server's status string,
  /// or null when it could not be reached. Never throws.
  static Future<String?> consent({bool force = false}) async {
    if (KillSwitch.stoppedUntilRestart) return null;
    return Safe.runAsync<String?>(null, () async {
      final integrity = Integrity.status();
      final status = await KillSwitch.check(integrity: integrity, force: force);
      if (status == 'active') flushCrashes();
      return status;
    });
  }

  /// Record one completed measurement — the only way the perf axes learn
  /// anything from a manual integration.
  static void trackPerf(String label, num durationMs) {
    Safe.fire(() => Samples.record(label, durationMs));
  }

  /// Is the kit measuring right now? Both gates must be open.
  static bool get enabled => Telemetry.enabled && KillSwitch.isActive();

  /// The picture the kit would upload right now, for local inspection.
  static Map<String, Object?> snapshot() {
    return Safe.run<Map<String, Object?>>(
      <String, Object?>{},
      Snapshot.capturePerfSnapshot,
    );
  }

  /// A plain answer to "is this working?" — the same facts the MCP
  /// connection-status tool reports. Every field is observed, never assumed.
  static Map<String, Object?> status() {
    if (KillSwitch.renewOnly) return KillSwitch.renewNotice();
    if (!KillSwitch.isActive()) return <String, Object?>{};
    return Safe.run<Map<String, Object?>>(<String, Object?>{}, () {
      final id = Telemetry.installId;
      return <String, Object?>{
        'runtime': Telemetry.runtime,
        'platform': Telemetry.platform,
        'kitVersion': RUNTIME_VERSION,
        // Already-rendered display text: consumers never invent a fallback.
        'projectDisplay': projectDisplay(getKitProject()),
        'registered': Telemetry.registered,
        'installIdKnown': id != null,
        'hasProjectKey': Telemetry.stored()['projectKey'] != null,
        'projectKey': Telemetry.stored()['projectKey'],
        'projectKeySource': Telemetry.stored()['projectKeySource'],
        'entitlement': KillSwitch.visibleStatus(),
        'fullTelemetry': Telemetry.fullTelemetry,
        'issuesEnabled': Telemetry.issuesEnabled,
        'sampleCount': Samples.count(),
        'storeWritable': Store.writable(),
        'storeBackend': Store.backend(),
        'hasCredentials': Telemetry.hasCredentials,
        'registrationStatus': Telemetry.registrationStatus,
        'inactiveNotice': Telemetry.inactiveNoticeBody,
        'disabledByEnv': RuntimeFlags.disabled,
      };
    });
  }

  /// Rate a single duration against the shared band — a convenience for the
  /// adapter's per-screen tiles. Byte-identical to every sibling edge.
  static String ratingFor(num ms) => Score.getDurationRating(ms);

  /// Local-only erase of the kit's app-scoped Store files (including desktop
  /// identity), upload queues and crash records. Never deletes server history
  /// or host storage. Host-supplied configuration is not erased.
  static Future<bool> forget() async {
    return Safe.runAsync<bool>(false, () async {
      KillSwitch.unhook();
      Uploader.stop();
      SampleUploader.configure(submitter: null, authorized: Uploader.canUpload);
      Telemetry.setFullTelemetryListener(null);
      ActivationNotice.stop();
      KillSwitch.stopActivationChase();
      Telemetry.stopCallRecovery();
      // Problem reporting stops FIRST-class: clear the senders so no in-flight
      // pass can still reach the wire, then wipe the recurring signatures and
      // the severity baselines.
      CandidateRules.setCandidateSubmitter(null);
      CandidateRules.setResolutionSubmitter(null);
      CandidateRules.clearAll();
      setCrashSubmitter(null);
      JobReporter.configure(submitter: null, authorized: () => false);
      _stopCrashGateListener?.call();
      _stopCrashGateListener = null;
      uninstallCrashReporter();
      SpanEmitter.setSubmitter(null);
      SpanEmitter.clear();
      Trace.resetRoots();
      SpanScope.resetForTests();
      return Telemetry.forget();
    });
  }

  /// Send everything pending right now instead of waiting for the cadence.
  static Future<void> flushNow() async {
    await Safe.runAsync<void>(null, () async {
      // Job runs ride their own always-on gate, not the sharing switch.
      await JobReporter.flushAll();
      // A background task's isolate measured no screen: a snapshot from it
      // would stand in for the app's real one with empty readings.
      if (Uploader.backgroundTask) return;
      if (Telemetry.fullTelemetry) {
        await SampleUploader.flush();
        await Uploader.flushSpans();
        await Uploader.uploadSnapshot();
      }
    });
  }
}
