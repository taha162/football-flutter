/// BoosthisFlutter — the adapter's start/run surface.
///
/// REQUIRES A FLUTTER SDK TO COMPILE. Imports `package:flutter`; NOT compiled
/// or analysed by this workspace's meter-parity harness (Dart SDK only). See
/// `../../../PORT_CONTRACT.md`.
///
/// This file is a THIN, MECHANICAL binding. It does no meter math. Its whole
/// job is:
///   1. ensure a WidgetsFlutterBinding exists,
///   2. register a frame-timings callback that hands each FrameTiming to the
///      pure package as a FrameSample record,
///   3. chain FlutterError.onError and PlatformDispatcher.onError — RECORD then
///      ALWAYS delegate to the previous handler (monitor-only, never suppress),
///   4. wrap debugPrint (chained) so the pure leak-watch sees log volume,
///   5. add a WidgetsBindingObserver for lifecycle / metrics / brightness,
///   6. read PaintingBinding.instance.imageCache periodically for imageWeight,
///   7. supply compile-time posture facts + where state is kept: the app's own
///      temp dir on a phone; on desktop, the person's application-data folder,
///      which the pure package picks once told this is a desktop app,
///   8. offer BoosthisFlutter.run(() => runApp(...)) which runs the host inside
///      the pure package's Zone spec (timerLeaks + unhandled async errors),
///   9. offer BoosthisFlutter.runApp(app, installId: ...) — the ONE call the
///      guide shows — which does 1-8 and mounts the bubble at the root.
///
/// On the web (`kIsWeb`) every entry point stands down: the kit is not built
/// or measured for Flutter web, so an app that also targets the web compiles
/// and runs there exactly as it would without the kit.
///
/// EVERY callback body is wrapped in try/catch that can never throw into the
/// host. The pure package additionally guards each entry point with Safe.run;
/// the double guard here is deliberate — a Flutter callback runs outside any
/// error boundary and a throw would reach the host's root.
library;

import 'dart:async';
import 'dart:io' show Directory, Platform;
import 'dart:ui' as ui;

import 'package:boosthis/boosthis.dart' as boosthis;
import 'package:flutter/foundation.dart';
// `debugPaintSizeEnabled` (read once for devPosture) lives in the rendering
// library and is NOT re-exported by widgets.dart — without this import the
// adapter does not compile in a host app.
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
// Flutter's own runApp, reached by prefix because BoosthisFlutter.runApp
// (the one-call wiring below) shadows the bare name inside this class.
import 'package:flutter/widgets.dart' as widgets show runApp;

import 'boosthis_bubble.dart' show mountBubbleAtRoot;
import 'boosthis_http_overrides.dart' show BoosthisHttpOverrides;
import 'boosthis_navigator_observer.dart' show BoosthisNavigatorObserver;

/// The single entry point a Flutter host calls.
///
/// All members are static; there is no state here — state lives in the pure
/// package. This class only installs bindings.
abstract final class BoosthisFlutter {
  BoosthisFlutter._();

  static bool _started = false;
  static WidgetsBindingObserver? _observer;
  static Timer? _imageCacheTimer;
  static Timer? _storageProbeTimer;
  static DebugPrintCallback? _previousDebugPrint;
  static FlutterExceptionHandler? _previousFlutterOnError;
  static ui.ErrorCallback? _previousPlatformOnError;
  static void Function(List<FrameTiming>)? _frameCallback;
  static bool _collectorsInstalled = false;
  static bool _wrappersInstalled = false;

  /// Start the kit. Safe to call more than once (subsequent calls are no-ops).
  ///
  /// [installId] is REQUIRED — Flutter follows the RN/web/node rule that
  /// telemetry needs an explicit install id and one is never auto-generated.
  /// [apiBase] overrides the endpoint; when null the pure package reads
  /// BOOSTHIS_API_BASE (via --dart-define first, then Platform.environment).
  ///
  /// The whole body is crash-contained: a failure while wiring the kit can
  /// never propagate into the host's `main()`.
  static void start({
    required String installId,
    String? apiBase,
    String? appName,
    String? inviteKey,
    bool? showBubble,
    // PRE-CONTACT quiet opt-out (parity with the RN kit's `issuesOnly`): stay
    // on issue signatures only until the server answers. Forwarded UNCHANGED to
    // Boosthis.boot; never a veto once the server speaks. See
    // phone-kit-sharing-posture.md.
    bool? issuesOnly,
    Iterable<Object?>? aiEndpoints,
    String? appOrigin,
    boosthis.EndUserConsent? endUserConsent,
    // Further packages of the app's own (a monorepo's local packages). The
    // package that called start() is always counted. The list never leaves
    // the device: it only decides which crash frame is labelled as the app's.
    Iterable<String>? appPackages,
    // Calls the app makes that wait on purpose — a long-poll — named by full
    // address without the query; a `:name` segment stands for the part that
    // changes ('https://api.example.com/bot:token/getUpdates'). At most 10.
    // Each one's wait is kept out of the network reading and counted
    // instead; its failures still count. Matched on the device and never
    // sent.
    Iterable<Object?>? declaredWaitCalls,
    // True at the top of a background task — Workmanager's executeTask, a
    // background fetch handler — which runs in an isolate of its own where
    // main() never ran. The kit registers as the same install and sends that
    // task's job runs (Boosthis.trackJob), and nothing measured from a
    // process nobody is looking at: no frames, no screens, no snapshot.
    bool backgroundTask = false,
    // The kit times the app's network calls by itself, through its chained
    // HttpOverrides (a host override set before this call is kept and called
    // through). false leaves the app's HttpOverrides alone, as before.
    bool autoWrapNetwork = true,
  }) {
    if (kIsWeb) return;
    _start(
      StackTrace.current,
      installId: installId,
      apiBase: apiBase,
      appName: appName,
      inviteKey: inviteKey,
      showBubble: showBubble,
      issuesOnly: issuesOnly,
      aiEndpoints: aiEndpoints,
      appOrigin: appOrigin,
      endUserConsent: endUserConsent,
      appPackages: appPackages,
      declaredWaitCalls: declaredWaitCalls,
      backgroundTask: backgroundTask,
      autoWrapNetwork: autoWrapNetwork,
    );
  }

  /// Start the kit, run [app] inside the kit's zone and mount the in-app
  /// bubble at the root — the whole wiring in ONE call, in place of Flutter's
  /// own `runApp`:
  ///
  ///     void main() {
  ///       BoosthisFlutter.runApp(const MyApp(), installId: '<a real UUID v4 from uuidgen, made ONCE>');
  ///     }
  ///
  /// Takes the same settings as [start]. Nothing in `MaterialApp` needs
  /// editing: the bubble sits above the app at the root. An app that mounts a
  /// `BoosthisBubble` itself keeps its own — the root one paints nothing while
  /// any other is mounted, so there are never two.
  ///
  /// The binding is created INSIDE the kit's zone, the order Flutter asks for
  /// (so a debug build reports no "Zone mismatch"), while the kit's own
  /// wiring runs in the zone this was called from, as [start] does — the
  /// kit's timers are never counted as the app's.
  ///
  /// The older wiring — [start], then [run] around `runApp`, with the bubble
  /// mounted by hand — keeps working unchanged. On the web this is plain
  /// `runApp(app)`.
  static void runApp(
    Widget app, {
    required String installId,
    String? apiBase,
    String? appName,
    String? inviteKey,
    bool? showBubble,
    bool? issuesOnly,
    Iterable<Object?>? aiEndpoints,
    String? appOrigin,
    boosthis.EndUserConsent? endUserConsent,
    Iterable<String>? appPackages,
    Iterable<Object?>? declaredWaitCalls,
    bool autoWrapNetwork = true,
  }) {
    if (kIsWeb) {
      widgets.runApp(app);
      return;
    }
    // Taken here so the package that called THIS is the one counted as the
    // app's, exactly as a direct start() call is attributed.
    final StackTrace caller = StackTrace.current;
    final Zone outer = Zone.current;
    run(() {
      try {
        WidgetsFlutterBinding.ensureInitialized();
      } catch (err, stack) {
        _swallow('runApp.binding', err, stack);
      }
      outer.run(() => _start(
            caller,
            installId: installId,
            apiBase: apiBase,
            appName: appName,
            inviteKey: inviteKey,
            showBubble: showBubble,
            issuesOnly: issuesOnly,
            aiEndpoints: aiEndpoints,
            appOrigin: appOrigin,
            endUserConsent: endUserConsent,
            appPackages: appPackages,
            declaredWaitCalls: declaredWaitCalls,
            autoWrapNetwork: autoWrapNetwork,
          ));
      widgets.runApp(mountBubbleAtRoot(app));
    });
  }

  static void _start(
    StackTrace caller, {
    required String installId,
    String? apiBase,
    String? appName,
    String? inviteKey,
    bool? showBubble,
    bool? issuesOnly,
    Iterable<Object?>? aiEndpoints,
    String? appOrigin,
    boosthis.EndUserConsent? endUserConsent,
    Iterable<String>? appPackages,
    Iterable<Object?>? declaredWaitCalls,
    bool backgroundTask = false,
    bool autoWrapNetwork = true,
  }) {
    if (boosthis.KillSwitch.stoppedUntilRestart) return;
    _declareDesktopState();
    _noteAppCode(caller, appPackages);
    boosthis.StartAnnounce.beginStartAnnouncement();
    try {
      _announceStart(inviteKey, showBubble);
    } finally {
      boosthis.StartAnnounce.flushHeldRefusals();
    }
    if (_started) return;
    _started = true;

    // Nothing below may throw into the host. One outer guard plus per-step
    // guards so a single failed step cannot abort the rest of the wiring.
    try {
      // (1) Ensure the binding exists. Idempotent; returns the live binding.
      WidgetsFlutterBinding.ensureInitialized();

      // (7) Compile-time posture facts + state-scope directory. Hand these to
      // the pure package's boot; it decides the state dir per the contract
      // (BOOSTHIS_STATE_DIR env, else this dir on a phone, else on desktop the
      // person's application-data folder, else a temp dir).
      final String? documentsDir = _documentsDirSafe();

      boosthis.Boosthis.boot(
        installId: installId,
        endUserConsent: endUserConsent,
        runtime: 'flutter',
        apiBase: apiBase,
        appName: appName,
        inviteKey: inviteKey,
        showBubble: showBubble,
        issuesOnly: issuesOnly,
        aiEndpoints: aiEndpoints,
        appOrigin: appOrigin,
        declaredWaitCalls: declaredWaitCalls,
        stateDir: documentsDir,
        platform: _platformName(),
        posture: <String, Object?>{
          // Frozen one-shot devPosture read — pure package labels them.
          'debugMode': kDebugMode,
          'profileMode': kProfileMode,
          'releaseMode': kReleaseMode,
          'debugPaintSizeEnabled': debugPaintSizeEnabled,
        },
        deviceTier: <String, Object?>{
          'numberOfProcessors': _numberOfProcessorsSafe(),
        },
        backgroundTask: backgroundTask,
      );

      // A background task's isolate draws nothing and nobody is looking at
      // it: no frame, error, lifecycle or cache collectors are wired there.
      if (backgroundTask) return;

      // Network connects itself: the chained overrides keep any host override
      // already set and call through it. An app that sets its own
      // HttpOverrides.global AFTER this replaces ours, and the kit then says
      // so once in the console and in its report (screen_reach.dart).
      if (autoWrapNetwork && !boosthis.RuntimeFlags.disabled) {
        try {
          BoosthisHttpOverrides.install();
        } catch (err, stack) {
          _swallow('start.network', err, stack);
        }
      }
      // Screens cannot connect themselves: Flutter takes navigator observers
      // only from the app's own MaterialApp. Hand the core a bounded look, so
      // an app seen moving between screens with no kit observer is told once.
      boosthis.Boosthis.setNavigationLook(_lookForNavigation);

      boosthis.KillSwitch.subscribe(_syncCollectors);
      _syncCollectors();
    } catch (err, stack) {
      _swallow('start', err, stack);
    }
  }

  /// How many elements one look may visit before giving up. The root
  /// navigator sits a few dozen elements under the root in a MaterialApp, so
  /// this bound is generous while keeping a look far below a frame's work.
  static const int _navigationLookBudget = 4000;

  /// One bounded look for the app's ROOT navigator (the first met walking down
  /// from the root). Never during a build: the core calls it from its
  /// coverage read, which runs on a timer or an answer, between frames.
  static boosthis.NavigationLook? _lookForNavigation() {
    try {
      final Element? root = WidgetsBinding.instance.rootElement;
      if (root == null) return null;
      NavigatorState? found;
      var visited = 0;
      void visit(Element element) {
        if (found != null || visited >= _navigationLookBudget) return;
        visited++;
        if (element is StatefulElement && element.state is NavigatorState) {
          found = element.state as NavigatorState;
          return;
        }
        element.visitChildElements(visit);
      }

      visit(root);
      final NavigatorState? navigator = found;
      if (navigator == null || !navigator.mounted) {
        return const boosthis.NavigationLook(
          navigatorFound: false,
          moreThanOneRoute: false,
          kitObserverAttached: false,
        );
      }
      return boosthis.NavigationLook(
        navigatorFound: true,
        moreThanOneRoute: navigator.canPop(),
        kitObserverAttached: navigator.widget.observers
            .any((o) => o is BoosthisNavigatorObserver),
      );
    } catch (err, stack) {
      _swallow('navigationLook', err, stack);
      return null;
    }
  }

  static void _syncCollectors() {
    try {
      if (!boosthis.KillSwitch.isActive()) {
        if (_frameCallback != null) {
          SchedulerBinding.instance.removeTimingsCallback(_frameCallback!);
          _frameCallback = null;
        }
        if (_observer != null) {
          WidgetsBinding.instance.removeObserver(_observer!);
          _observer = null;
        }
        _imageCacheTimer?.cancel();
        _storageProbeTimer?.cancel();
        _imageCacheTimer = null;
        _storageProbeTimer = null;
        _collectorsInstalled = false;
        return;
      }
      if (_collectorsInstalled) return;
      _collectorsInstalled = true;
      // (2) Frame timings — the strongest device signal. Each FrameTiming is
      // forwarded to the pure package as a FrameSample. NO jank math here.
      _installFrameTimingsCallback();

      // (3) Error handlers — record then ALWAYS delegate (monitor-only).
      if (!_wrappersInstalled) _installErrorHandlers();

      // (4) debugPrint wrap (chained) for leak watch.
      if (!_wrappersInstalled) _installDebugPrintHook();
      _wrappersInstalled = true;

      // (5) Lifecycle / metrics / brightness observer.
      _installLifecycleObserver();

      // (6) Periodic imageCache read for imageWeight.
      _installImageCacheSampler();

      // Cold start: first-frame callback → kit-start→first-frame span (pure
      // Dart cannot see the launch, so the span is partial and stays unrated).
      _installColdStartProbe();

      _installStorageProbeSampler();
    } catch (err, stack) {
      _swallow('start', err, stack);
    }
  }

  static void _announceStart(String? inviteKey, bool? showBubble) {
    try {
      final key =
          boosthis.ProjectKeyResolver.resolve(code: inviteKey).key;
      final boosthis.BadgeState badge;
      if (boosthis.RuntimeFlags.disabled) {
        badge = boosthis.BadgeState.switchedOff;
      } else if (!boosthis.Bubble.developmentBuild) {
        badge = boosthis.BadgeState.releaseBuild;
      } else if (!boosthis.Bubble.resolveVisibility(showBubble)) {
        badge = boosthis.BadgeState.hiddenBySetting;
      } else {
        badge = boosthis.BadgeState.visible;
      }
      boosthis.StartAnnounce.announceKitStart(key, badge);
    } catch (_) {
      boosthis.StartAnnounce.announceKitStart(
          inviteKey, boosthis.BadgeState.visible);
    }
  }

  /// Run the host app inside the pure package's Zone spec so timer leaks and
  /// unhandled async errors are captured. Delegates the Zone spec creation to
  /// the pure package (no zone math here).
  ///
  ///     BoosthisFlutter.run(() => runApp(const MyApp()));
  ///
  /// On the web the body runs as it is, outside any kit zone.
  static void run(void Function() body) {
    if (kIsWeb) {
      body();
      return;
    }
    _declareDesktopState();
    var entered = false;
    try {
      boosthis.Boosthis.run(() {
        entered = true;
        body();
      });
    } catch (err, stack) {
      // A host/parent-zone failure is not a failed install: never run its body twice.
      if (entered) rethrow;
      // If the pure package's runner itself failed to install, still run the
      // host body directly so the app boots regardless of the kit.
      _swallow('run', err, stack);
      body();
    }
  }

  // ── (2) Frame timings ────────────────────────────────────────────────────

  static void _installFrameTimingsCallback() {
    try {
      _frameCallback = (List<FrameTiming> timings) {
        if (!boosthis.KillSwitch.isActive()) return;
        // Callback fires on the engine's cadence, outside any error boundary.
        try {
          for (final FrameTiming t in timings) {
            // Hand raw microsecond durations to the pure package. It decides
            // build-vs-raster attribution, jank buckets and windowing. We only
            // read the FrameTiming fields the engine gives us.
            boosthis.Boosthis.recordFrame(
              buildMicros: t.buildDuration.inMicroseconds,
              rasterMicros: t.rasterDuration.inMicroseconds,
              totalMicros: t.totalSpan.inMicroseconds,
              vsyncOverheadMicros: t.vsyncOverhead.inMicroseconds,
            );
          }
        } catch (err, stack) {
          _swallow('frameTimings', err, stack);
        }
      };
      SchedulerBinding.instance.addTimingsCallback(_frameCallback!);
    } catch (err, stack) {
      _swallow('installFrameTimings', err, stack);
    }
  }

  // ── (3) Error handlers — monitor only, always delegate ─────────────────────

  /// The app's own packages: the first package below start() on the calling
  /// stack, plus any the host declares. Worked out here, kept on the device.
  static void _noteAppCode(StackTrace caller, Iterable<String>? declared) {
    try {
      final own = <String>{...?declared};
      for (final m in RegExp(r'package:([A-Za-z0-9_]+)/')
          .allMatches(caller.toString())) {
        final pkg = m.group(1)!;
        if (pkg == 'boosthis_flutter' || pkg == 'boosthis' || pkg == 'flutter') {
          continue;
        }
        own.add(pkg);
        break;
      }
      // Configuration for privacy classification, not a measurement. It must
      // be available when the first active crash arrives after registration.
      boosthis.setCrashAppContext(appPackages: own, debugBuild: kDebugMode);
    } catch (err, stack) {
      _swallow('appCode', err, stack);
    }
  }

  /// Where the widget Flutter names as the cause of [details] was created, as
  /// `file.dart:line`. Flutter only knows this in debug and profile builds
  /// that track widget creation; anything else answers null. Only the file's
  /// basename and the line are kept — never the widget's description, which
  /// can carry a key holding a value.
  static String? _widgetSite(FlutterErrorDetails details) {
    if (kReleaseMode) return null;
    try {
      final collector = details.informationCollector;
      if (collector == null) return null;
      Iterable<DiagnosticsNode> nodes = collector();
      for (final t in FlutterErrorDetails.propertiesTransformers) {
        nodes = t(nodes);
      }
      final at = RegExp(r'([A-Za-z0-9_.\-]{1,100}\.dart):(\d{1,6}):\d+\s*$');
      for (final node in nodes) {
        if (node.name != 'The relevant error-causing widget was') continue;
        for (final child in node.getChildren()) {
          final m = at.firstMatch(child.toDescription());
          if (m != null) return '${m.group(1)}:${m.group(2)}';
        }
      }
    } catch (err, stack) {
      _swallow('widgetSite', err, stack);
    }
    return null;
  }

  static void _installErrorHandlers() {
    try {
      _previousFlutterOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        boosthis.HostCallbacks.dispatch<FlutterErrorDetails, void>(details,
          observe: (details) {
          boosthis.Boosthis.recordFlutterError(
            summary: details.exceptionAsString(),
            library: details.library,
            silent: details.silent,
            stack: details.stack?.toString(),
            exception: details.exception,
            widgetSite: _widgetSite(details),
          );
          },
          forward: (details) {
            final prev = _previousFlutterOnError;
            if (prev != null) {
              prev(details);
            } else if (boosthis.KillSwitch.isActive()) {
              FlutterError.presentError(details);
            }
          });
      };
    } catch (err, stack) {
      _swallow('installFlutterOnError', err, stack);
    }

    try {
      _previousPlatformOnError = PlatformDispatcher.instance.onError;
      PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
        return boosthis.HostCallbacks.dispatch<(Object, StackTrace), bool>(
          (error, stack),
          observe: (event) {
          boosthis.Boosthis.recordPlatformError(
            stack: event.$2.toString(),
            errorObject: event.$1,
          );
          },
          forward: (event) =>
              _previousPlatformOnError?.call(event.$1, event.$2) ?? false);
      };
    } catch (err, stack) {
      _swallow('installPlatformOnError', err, stack);
    }
  }

  // ── (4) debugPrint wrap (chained) ──────────────────────────────────────────

  static void _installDebugPrintHook() {
    try {
      _previousDebugPrint = debugPrint;
      final DebugPrintCallback prev = _previousDebugPrint!;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (!boosthis.KillSwitch.isActive()) {
          prev(message, wrapWidth: wrapWidth);
          return;
        }
        // Record log volume for leak watch, then ALWAYS delegate. Never inspect
        // or transmit the message text (it may carry app data — PII contract).
        try {
          boosthis.Boosthis.recordLogLine(length: message?.length ?? 0);
        } catch (err, stack) {
          _swallow('debugPrint', err, stack);
        }
        prev(message, wrapWidth: wrapWidth);
      };
    } catch (err, stack) {
      _swallow('installDebugPrint', err, stack);
    }
  }

  // ── (5) Lifecycle / metrics / brightness observer ──────────────────────────

  static void _installLifecycleObserver() {
    try {
      final _BoosthisLifecycleObserver obs = _BoosthisLifecycleObserver();
      _observer = obs;
      WidgetsBinding.instance.addObserver(obs);
    } catch (err, stack) {
      _swallow('installLifecycleObserver', err, stack);
    }
  }

  // ── (6) imageCache sampler ──────────────────────────────────────────────────

  static void _installImageCacheSampler() {
    try {
      // Read on a slow cadence; the pure package windows/rates it. 5s matches
      // the sibling image-weight cadence — cheap O(1) reads.
      _imageCacheTimer = Timer.periodic(const Duration(seconds: 5), (Timer _) {
        try {
          final ImageCache cache = PaintingBinding.instance.imageCache;
          boosthis.Boosthis.recordImageCache(
            currentSizeBytes: cache.currentSizeBytes,
            liveImageCount: cache.liveImageCount,
            currentSize: cache.currentSize,
            maximumSizeBytes: cache.maximumSizeBytes,
          );
        } catch (err, stack) {
          _swallow('imageCacheSample', err, stack);
        }
      });
    } catch (err, stack) {
      _swallow('installImageCacheSampler', err, stack);
    }
  }

  // ── (7) storage-latency probe ───────────────────────────────────────────────

  static void _installStorageProbeSampler() {
    try {
      // Slow cadence on purpose: each sample is a real write/read/delete round
      // trip in the kit's own state dir. 30s reaches the 5-sample honesty gate
      // in about two and a half minutes while staying far below anything that
      // could show up as IO pressure in the host app.
      _storageProbeTimer =
          Timer.periodic(const Duration(seconds: 30), (Timer _) {
        try {
          boosthis.Boosthis.sampleStorageProbe();
        } catch (err, stack) {
          _swallow('storageProbeSample', err, stack);
        }
      });
    } catch (err, stack) {
      _swallow('installStorageProbeSampler', err, stack);
    }
  }

  // ── Cold start probe ────────────────────────────────────────────────────────

  static void _installColdStartProbe() {
    try {
      // First frame rasterized → real cold-start measurement (better than a
      // JS-bundle proxy). The pure package latches the value; we only mark it.
      WidgetsBinding.instance.addPostFrameCallback((Duration _) {
        try {
          boosthis.Boosthis.markFirstFrame();
        } catch (err, stack) {
          _swallow('markFirstFrame', err, stack);
        }
      });
    } catch (err, stack) {
      _swallow('installColdStartProbe', err, stack);
    }
  }

  // ── Posture / device helpers (guarded dart:io) ──────────────────────────────

  static String? _documentsDirSafe() {
    // On phones cwd may be "/". The OS temp directory is inside the app sandbox;
    // no plugin is needed, but the OS may purge it. Hosts can supply stateDir.
    //
    // A desktop app hands in NOTHING. The folder it was started from is not
    // its own — Program Files, or the root of the disk for a macOS app opened
    // from Finder — and handing it in as the host's choice also skipped the
    // kit's check on it. The pure package picks the person's application-data
    // folder instead (see [_declareDesktopState]) and judges it as its own.
    try {
      if (Platform.isAndroid || Platform.isIOS) return Directory.systemTemp.path;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Tell the pure package this is a desktop app, before anything reads the
  /// kit's state: on Windows, macOS and Linux it is kept in the person's
  /// application-data folder, in a folder named from this app's own
  /// executable. A folder the host names (BOOSTHIS_STATE_DIR) still wins.
  /// Phones and the web are untouched.
  static void _declareDesktopState() {
    try {
      if (kIsWeb) return;
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        boosthis.Store.useDesktopAppFolder();
      }
    } catch (err, stack) {
      _swallow('declareDesktopState', err, stack);
    }
  }

  static String _platformName() {
    // Real device platform — never invent "flutter" as a platform value.
    try {
      if (kIsWeb) return 'web';
    } catch (_) {
      // kIsWeb is a const; guard defensively regardless.
    }
    try {
      if (Platform.isIOS) return 'ios';
      if (Platform.isAndroid) return 'android';
      if (Platform.isMacOS) return 'macos';
      if (Platform.isWindows) return 'windows';
      if (Platform.isLinux) return 'linux';
      if (Platform.isFuchsia) return 'fuchsia';
    } catch (_) {
      // No dart:io platform (e.g. web) — fall through.
    }
    return 'unknown';
  }

  static int? _numberOfProcessorsSafe() {
    try {
      return Platform.numberOfProcessors;
    } catch (_) {
      return null;
    }
  }

  // ── Crash containment ─────────────────────────────────────────────────────

  static void _swallow(String scope, Object err, StackTrace stack) {
    // Never rethrow into the host. In debug, surface once to the console so a
    // kit bug is visible to the developer; never transmit or persist here.
    if (kDebugMode) {
      // ignore: avoid_print
      debugPrintSynchronously(
        '[boosthis] suppressed error in $scope — Boosthis failed soft so the '
        'host app keeps running: $err',
      );
    }
  }
}

/// Lifecycle / metrics / brightness observer. Every override forwards a plain
/// fact to the pure package and can never throw into the framework.
class _BoosthisLifecycleObserver extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    try {
      boosthis.Boosthis.recordLifecycle(state.name);
    } catch (_) {
      /* never throw into the framework */
    }
  }

  @override
  void didChangeMetrics() {
    try {
      final ui.FlutterView? view =
          WidgetsBinding.instance.platformDispatcher.implicitView;
      if (view != null) {
        final ui.Size size = view.physicalSize;
        boosthis.Boosthis.recordMetrics(
          widthPx: size.width,
          heightPx: size.height,
          devicePixelRatio: view.devicePixelRatio,
        );
      }
    } catch (_) {
      /* never throw into the framework */
    }
  }

  @override
  void didChangePlatformBrightness() {
    try {
      final ui.Brightness b =
          WidgetsBinding.instance.platformDispatcher.platformBrightness;
      boosthis.Boosthis.recordBrightness(b.name);
    } catch (_) {
      /* never throw into the framework */
    }
  }

  @override
  void didHaveMemoryPressure() {
    try {
      boosthis.Boosthis.recordMemoryPressure();
    } catch (_) {
      /* never throw into the framework */
    }
  }
}
