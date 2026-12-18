// Are this app's screens and network calls being timed — and if not, can we
// say so honestly?
//
// WHY THIS EXISTS. The phone's own readings arrive from the start call alone.
// Per-screen timings need `BoosthisNavigatorObserver` in the app's
// `navigatorObservers`, and network timings need the kit's chained
// `HttpOverrides`. The adapter now installs the overrides from the start call,
// so network connects itself. Screens cannot: Flutter has no process-wide
// navigation hook, only the observer list the app's own `MaterialApp` takes.
// Until now an app that never added the observer was silent about it.
//
// POSITIVE EVIDENCE ONLY.
//   - Screens: the adapter looks, a few bounded times, for the app's root
//     Navigator. The one fact that lets us speak is that this Navigator held
//     MORE than one route (the app really went from one screen to another) and
//     the kit's observer is not on it. A single-screen app, an app we never
//     saw navigate, or an app whose navigator we cannot find is never
//     reported.
//   - Network: the kit's overrides were installed and something has since
//     replaced them as the process's current `HttpOverrides`. An app the kit
//     never installed into says nothing; it is not our evidence to invent.
//
// WHEN. A look is taken only after a settle from the start call, and only when
// the kit already reads its coverage on its existing paths (the consent and
// the at-most-once-a-minute refresh). It starts no timer.
//
// WHAT IT SAYS. One line in the developer's own console (never on the user's
// screen) per kind, once per run, and one entry each in the coverage report.

import 'kill_switch.dart';
import 'line_sink.dart';
import 'runtime_flags.dart';
import 'safe.dart';
import 'telemetry.dart' show Telemetry;
import '../integration/ai_calls.dart' show AiCalls;
import '../integration/nav_tracker.dart';

/// What the adapter found when it looked for the app's navigation.
class NavigationLook {
  const NavigationLook({
    required this.navigatorFound,
    required this.moreThanOneRoute,
    required this.kitObserverAttached,
  });

  /// A root Navigator was found within the bounded walk.
  final bool navigatorFound;

  /// That Navigator could pop: it held more than one route at the look.
  final bool moreThanOneRoute;

  /// One of the kit's observers is on that Navigator.
  final bool kitObserverAttached;
}

/// Closed words, one per state.
enum ReachState {
  /// Too early to judge, or no look has been taken yet.
  waiting,

  /// A screen was timed, or the kit's observer is on the navigator.
  wired,

  /// Positive evidence of the gap.
  notWired,

  /// The kit's attach was taken away (network overrides replaced).
  attachRefused,

  /// Nothing to say: no evidence either way.
  nothingSeen,
}

class ScreenReach {
  ScreenReach._();

  /// How long after the start call the first look waits, so an observer the
  /// app adds a moment later is never reported as missing.
  static const int settleMs = 20000;

  /// How many looks one run may take. Each is a bounded walk; a handful is
  /// enough to catch an app that navigates after the first look.
  static const int maxLooks = 6;

  static int? _startedAt;
  static int _looks = 0;
  static bool _sawMoreThanOneRoute = false;
  static bool _sawObserver = false;
  static bool _screenSaid = false;
  static bool _networkSaid = false;
  static bool _networkInstalled = false;
  static NavigationLook? Function()? _look;
  static void Function(String line) _say = KitLineSink.say;
  static int Function() _clock = Telemetry.nowMs;

  /// Called once from the start call. A second call keeps the first moment.
  static void noteStart() {
    Safe.fire(() {
      _startedAt ??= _clock();
    });
  }

  /// The adapter hands over its bounded navigation look.
  static void setNavigationLook(NavigationLook? Function()? look) {
    Safe.fire(() {
      _look = look;
    });
  }

  /// The adapter says its overrides were installed (the probe that says
  /// whether they are still current lives in [AiCalls]).
  static void noteNetworkInstalled() {
    Safe.fire(() {
      _networkInstalled = true;
    });
  }

  static bool get _settled {
    final started = _startedAt;
    return started != null && _clock() - started >= settleMs;
  }

  static bool get _screenTimed =>
      Safe.run<bool>(false, () => NavTracker.depth > 0 || NavTracker.navCount > 0);

  /// Take one look, if a look is due and allowed. Sticky: once the app has
  /// been seen holding two routes, that stays true for the run.
  static void _maybeLook() {
    if (_look == null || _looks >= maxLooks) return;
    if (_sawObserver || _sawMoreThanOneRoute) return;
    _looks++;
    final look = Safe.run<NavigationLook?>(null, () => _look?.call());
    if (look == null || !look.navigatorFound) return;
    if (look.kitObserverAttached) _sawObserver = true;
    if (look.moreThanOneRoute) _sawMoreThanOneRoute = true;
  }

  static bool get _off =>
      Safe.run<bool>(false, () => RuntimeFlags.disabled || !KillSwitch.isActive());

  /// Screens: decide from what the kit already holds. Never throws.
  static ReachState screenState() {
    return Safe.run<ReachState>(ReachState.nothingSeen, () {
      if (_off) return ReachState.nothingSeen;
      if (_screenTimed) return ReachState.wired;
      if (!_settled) return ReachState.waiting;
      _maybeLook();
      if (_sawObserver) return ReachState.wired;
      if (_sawMoreThanOneRoute) return ReachState.notWired;
      return ReachState.nothingSeen;
    });
  }

  /// Network: decide from the install fact and the adapter's probe.
  static ReachState networkState() {
    return Safe.run<ReachState>(ReachState.nothingSeen, () {
      if (_off) return ReachState.nothingSeen;
      if (!_networkInstalled) return ReachState.nothingSeen;
      if (!_settled) return ReachState.waiting;
      final current = AiCalls.httpOverridesCurrent();
      if (current == null) return ReachState.nothingSeen;
      return current ? ReachState.wired : ReachState.attachRefused;
    });
  }

  static const String screenLine =
      "[boosthis] Your app moves between screens, but none are being timed. "
      "Add BoosthisNavigatorObserver() to your MaterialApp's navigatorObservers "
      "(or GoRouter's observers).";

  static const String networkLine =
      "[boosthis] Network calls are not being timed: something replaced "
      "HttpOverrides.global after the kit set it. Call "
      "BoosthisHttpOverrides.install() after your own HttpOverrides.global line.";

  /// The coverage entries, each only on positive evidence.
  static List<({String surface, String reason})> gaps() {
    final out = <({String surface, String reason})>[];
    if (screenState() == ReachState.notWired) {
      out.add((surface: 'request-handling', reason: 'not-wrapped'));
    }
    if (networkState() == ReachState.attachRefused) {
      out.add((surface: 'outbound-calls', reason: 'attach-refused'));
    }
    return out;
  }

  /// Say each line once per run, if there is one to say.
  static void sayOnce() {
    Safe.fire(() {
      if (!_screenSaid && screenState() == ReachState.notWired) {
        _screenSaid = true;
        _say(screenLine);
      }
      if (!_networkSaid && networkState() == ReachState.attachRefused) {
        _networkSaid = true;
        _say(networkLine);
      }
    });
  }

  /// Test seam.
  static void resetForTests({
    int Function()? clock,
    void Function(String line)? say,
  }) {
    _startedAt = null;
    _looks = 0;
    _sawMoreThanOneRoute = false;
    _sawObserver = false;
    _screenSaid = false;
    _networkSaid = false;
    _networkInstalled = false;
    _look = null;
    _say = say ?? KitLineSink.say;
    _clock = clock ?? Telemetry.nowMs;
  }
}
