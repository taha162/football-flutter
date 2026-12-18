/// BOOSTHIS_TAP_TRACE_V1 — a person's tap, as the step a phone action starts
/// at. The Flutter kit's half of what the browser kit's `pressTrace.ts` and
/// the React Native kit's `tapTrace.ts` do.
///
/// Until this module every call a Flutter app made was an action of its own:
/// its waterfall started at the call, so the wait the person actually sat
/// through — tap Save, wait for the answer — had no beginning on the drawing.
/// Now an app can hand the kit its tap code:
///
///     onPressed: () => Instrument.trackTap(() async {
///       await api.saveOrder(order);
///     }),
///
/// and the calls that code starts are drawn under ONE `press` step, which
/// opens the action's waterfall at the moment of the tap.
///
/// WHICH CALLS ARE THE TAP'S. A call is the tap's when the wrapped code
/// STARTED it: while the code itself ran, or in a microtask or zero-length
/// timer the code queued while it ran (and theirs, in turn) — so the first
/// steps of an `async` body, `Future.value(...).then(...)`, `Future(...)` and
/// `Future.delayed(Duration.zero)` all count. Not the tap's: whatever runs
/// after a network answer, after a timer with a delay, or after a dialog the
/// person must answer first — by then the person may be doing something else,
/// and nothing shows the tap caused it. Timing is never used to guess: a call
/// made a millisecond after the tap's code finished is not tied. The kit
/// under-ties rather than over-ties.
///
/// "Drawn under" is the tap's TRACE. The first call the tap ties mints a fresh
/// trace id, whose start (T0) is the moment of the tap; only the calls tied to
/// the tap carry that id. Such a call names no parent and sits at its distance
/// from the tap; the server draws the press as the parent of the steps in that
/// trace that name none (api-server traceView.ts), exactly as it does for a
/// website press. It is not also drawn as an action of its own: one request is
/// one step, in one place.
///
/// HOW LONG IT LASTS. From the tap to the last of: its calls answering, and the
/// first frame the engine reported drawn for a screen the tap opened (a route
/// the wrapped code pushed, timed by the same rule as that screen's own
/// reading). At most [TapTrace.maxOpenMs]: a call still running then is
/// counted to the moment the tap closed, because it was still being waited on.
///
/// WHAT IT CARRIES. The label of the screen it was made on — the route name the
/// navigator observer saw when the tap happened — and nothing about the
/// control: no text, no key, no position. Sent only for a tap that made at
/// least one call, and only with full telemetry on, like every other step.
///
/// WHAT IT CANNOT SEE. A tap the app did not wrap (this kit watches no gestures
/// of its own); a call made by a screen the tap opened while that screen is
/// built, because its first frame is built after the tap's code finished; a
/// call made from another isolate; and a call whose request already names a
/// trace of the app's own choosing. Each stays an action of its own, as
/// before.
///
/// BUDGET. A tap's trace holds at most [TapTrace.maxRowsPerTap] rows — the
/// server's per-trace cap. The first call reserves two (its own and the tap's);
/// a call that would overflow stays an action of its own, and is counted.
///
/// GUEST-SAFETY. Every handler delegates to the zone above it unchanged and
/// the kit only counts: a microtask or timer runs exactly when and where the
/// app scheduled it. A throw in the kit's bookkeeping is swallowed; a throw in
/// the app's code reaches the app unchanged.
library;

import 'dart:async';

import '../core/kill_switch.dart';
import '../core/telemetry.dart';
import '../observers/pii.dart' show transmitLabelHasPii;
import 'nav_tracker.dart';
import 'route_inventory.dart';
import 'span_emitter.dart';
import 'span_scope.dart';
import 'trace.dart';

/// A call tied to a tap. Handed back by [TapTrace.tieCall] and held by the
/// call until it ends, or hands its place over.
class TapTie {
  TapTie._(this._tap, this.traceId);

  final _OpenTap _tap;

  /// The tap's trace, which the call joins.
  final String traceId;

  /// The tap's moment, on the clock calls are timed on ([Trace.nowMs]).
  double get tapAt => _tap.t0;

  bool _released = false;
}

class _OpenTap {
  _OpenTap(this.t0, this.label, this.generation);

  final double t0;
  final String label;

  /// The kill-switch handover generation the tap was opened under: a tap
  /// opened before a lock is never sent after it.
  final int generation;

  /// The wrapped code, or work it queued, is still running.
  bool handling = true;
  bool bodyReturned = false;

  /// Microtasks and zero-length timers queued while handling, not yet run.
  int outstanding = 0;

  String? traceId;
  String? spanId;

  /// Rows reserved in this tap's trace, its own included.
  int rows = 0;

  /// Call rows sent under it.
  int sent = 0;
  int pending = 0;
  double lastEnd = 0;

  /// The screen the tap opened, while the tap waits for its first frame.
  Object? awaiting;

  /// When that screen's first frame was reported drawn, if it was.
  double? screenEnd;
  Timer? capTimer;
  bool closed = false;
}

/// One queued microtask or zero-length timer, counted until it runs or is
/// cancelled — whichever comes first, once.
class _Queued {
  bool _done = false;

  bool take() {
    if (_done) return false;
    _done = true;
    return true;
  }
}

/// A zero-length timer queued while a tap was handled. Cancelling it stops it
/// being waited for; every other member is the wrapped timer's own.
class _QueuedTimer implements Timer {
  _QueuedTimer(this._inner, this._queued, this._tap);

  final Timer _inner;
  final _Queued _queued;
  final _OpenTap _tap;

  @override
  void cancel() {
    try {
      if (_queued.take()) TapTrace._settleQueued(_tap);
    } catch (_) {
      /* bookkeeping only */
    }
    _inner.cancel();
  }

  @override
  bool get isActive => _inner.isActive;

  @override
  int get tick => _inner.tick;
}

/// The tap step. Static-only.
class TapTrace {
  TapTrace._();

  /// The longest any tap stays open.
  static const int maxOpenMs = 30000;

  /// The most taps open at once. Only taps with calls under them outlive their
  /// handling, so this is a backstop, never the working bound.
  static const int maxOpenTaps = 16;

  /// Rows one tap's trace may hold, its own included: the server's per-trace
  /// cap, past which the newest rows of a trace are refused on arrival.
  static const int maxRowsPerTap = 20;

  /// Test seam: how long a tap may stay open, standing in for [maxOpenMs].
  static Duration? capForTests;

  static final List<_OpenTap> _open = <_OpenTap>[];

  /// The tap whose code (or work it queued) is running at this moment.
  static _OpenTap? _window;

  static int _seen = 0;
  static int _started = 0;
  static int _calls = 0;
  static int _overCap = 0;

  /// Taps opened (introspection/tests).
  static int get seen => _seen;

  /// Tap steps sent, each with at least one call under it.
  static int get started => _started;

  /// Calls tied to a tap.
  static int get tiedCalls => _calls;

  /// Calls a tap caused that found its trace full, and stayed actions of
  /// their own.
  static int get overCap => _overCap;

  /// Taps still open (introspection/tests).
  static int get openCount => _open.length;

  /// Whether tap code is running at this moment.
  static bool get inWindow => _window != null;

  /// Run [body] as a person's tap: every call it starts, as set out above, is
  /// tied to the tap. Returns what [body] returns; a throw in [body] reaches
  /// the caller unchanged. Tap code inside tap code is the same tap.
  ///
  /// The app's entry point is `Instrument.trackTap`, which also counts the tap
  /// for the press-to-screen reading.
  static T track<T>(T Function() body) {
    if (!KillSwitch.isActive()) return body();
    if (_window != null) return body();
    final tap = _openTap();
    if (tap == null) return body();
    ZoneSpecification spec;
    try {
      spec = _specFor(tap);
    } catch (_) {
      _forget(tap);
      return body();
    }
    return runZoned<T>(
      () => _runInWindow<T>(tap, body, false),
      zoneSpecification: spec,
    );
  }

  static _OpenTap? _openTap() {
    try {
      // Nothing span-shaped is kept on a private app, so a tap there ties
      // nothing and costs nothing.
      if (!Telemetry.fullTelemetry || !SpanEmitter.hasSubmitter) return null;
      // A tap with no screen open has no label to carry, and opens no tap.
      final route = NavTracker.currentRoute;
      if (route == null) return null;
      final label = RouteInventory.safeScreenName(route);
      if (label == null) return null;
      final wire = SpanEmitter.spanLabel(label);
      if (wire == null || transmitLabelHasPii(wire) != null) return null;
      final tap = _OpenTap(Trace.nowMs(), wire, KillSwitch.handoverGeneration);
      // The longest it may stay open runs from the tap itself, whether or not
      // anything is ever tied to it: tap code that keeps queueing work of its
      // own is still let go then. On the root zone, because the kit's own timer
      // is not one of the app's and must not be counted by the app's timer
      // readings.
      tap.capTimer = Zone.root.createTimer(
        capForTests ?? const Duration(milliseconds: maxOpenMs),
        () {
          try {
            _closeTap(tap);
          } catch (_) {
            /* never break the host */
          }
        },
      );
      _seen += 1;
      _open.add(tap);
      while (_open.length > maxOpenTaps) {
        final oldest = _open.first;
        if (oldest.rows > 0) {
          _closeTap(oldest);
        } else {
          _forget(oldest);
        }
      }
      return tap;
    } catch (_) {
      return null;
    }
  }

  static ZoneSpecification _specFor(_OpenTap tap) => ZoneSpecification(
    scheduleMicrotask:
        (Zone self, ZoneDelegate parent, Zone zone, void Function() f) {
          if (!identical(_window, tap) || !tap.handling) {
            parent.scheduleMicrotask(zone, f);
            return;
          }
          tap.outstanding += 1;
          parent.scheduleMicrotask(
            zone,
            () => _runInWindow<void>(tap, f, true),
          );
        },
    createTimer:
        (
          Zone self,
          ZoneDelegate parent,
          Zone zone,
          Duration duration,
          void Function() f,
        ) {
          // Only a zero-length timer is the tap's own next step. A timer with
          // a delay is a wait, and what runs after it is not shown to be the
          // tap's.
          if (duration > Duration.zero ||
              !identical(_window, tap) ||
              !tap.handling) {
            return parent.createTimer(zone, duration, f);
          }
          tap.outstanding += 1;
          final queued = _Queued();
          final inner = parent.createTimer(zone, duration, () {
            if (!queued.take()) {
              f();
              return;
            }
            _runInWindow<void>(tap, f, true);
          });
          return _QueuedTimer(inner, queued, tap);
        },
  );

  static R _runInWindow<R>(_OpenTap tap, R Function() f, bool queued) {
    final previous = _window;
    if (tap.handling && !tap.closed) _window = tap;
    try {
      return f();
    } finally {
      _window = previous;
      try {
        if (queued) {
          tap.outstanding -= 1;
        } else {
          tap.bodyReturned = true;
        }
        if (tap.bodyReturned && tap.outstanding <= 0) _endHandling(tap);
      } catch (_) {
        /* bookkeeping only */
      }
    }
  }

  /// A queued timer was cancelled before it ran.
  static void _settleQueued(_OpenTap tap) {
    tap.outstanding -= 1;
    if (tap.bodyReturned && tap.outstanding <= 0) _endHandling(tap);
  }

  static void _endHandling(_OpenTap tap) {
    if (!tap.handling) return;
    tap.handling = false;
    _maybeClose(tap);
  }

  static void _forget(_OpenTap tap) {
    tap.closed = true;
    tap.handling = false;
    if (identical(_window, tap)) _window = null;
    tap.capTimer?.cancel();
    tap.capTimer = null;
    _open.remove(tap);
  }

  static void _maybeClose(_OpenTap tap) {
    if (tap.closed || tap.handling) return;
    // Nothing was started under it: it has no action, and nothing is kept.
    if (tap.rows == 0) {
      _forget(tap);
      return;
    }
    if (tap.pending > 0 || tap.awaiting != null) return;
    _closeTap(tap);
  }

  static bool _mayRecord(_OpenTap tap) =>
      KillSwitch.isActive() &&
      tap.generation == KillSwitch.handoverGeneration &&
      Telemetry.fullTelemetry;

  /// Whether the call starting now was caused by a tap and, when it was and
  /// the tap's trace has room, tie it to that tap. Null: the call stays an
  /// action of its own, as before. Asked at the call's synchronous call site,
  /// never later.
  static TapTie? tieCall() {
    try {
      final tap = _window;
      if (tap == null || tap.closed || !tap.handling) return null;
      if (!_mayRecord(tap)) return null;
      // The first call pays for the tap's own row too.
      final cost = tap.rows == 0 ? 2 : 1;
      if (tap.rows + cost > maxRowsPerTap) {
        _overCap += 1;
        return null;
      }
      if (tap.rows == 0) {
        final traceId = Trace.newTraceId();
        // The tap's moment is the trace's T0, so every call under it sits at
        // its distance from the tap.
        if (Trace.rootStartFor(traceId, tap.t0) == null) return null;
        tap.traceId = traceId;
        tap.spanId = SpanScope.newSpanId();
      }
      tap.rows += cost;
      tap.pending += 1;
      _calls += 1;
      return TapTie._(tap, tap.traceId!);
    } catch (_) {
      return null;
    }
  }

  /// A tied call ended — it answered, or failed with no answer — at [at].
  /// [sent]: its own row was recorded. [waitsOnPurpose]: the developer
  /// declared it as waiting on purpose, so it is still the tap's and still
  /// drawn, but the tap does not wait on it. Once per call. Never throws.
  static void callEnded(
    TapTie? tie, {
    required double at,
    required bool sent,
    bool waitsOnPurpose = false,
  }) {
    try {
      if (tie == null || tie._released) return;
      tie._released = true;
      final tap = tie._tap;
      if (tap.closed) return;
      if (sent) tap.sent += 1;
      if (tap.pending > 0) tap.pending -= 1;
      if (!waitsOnPurpose && at > tap.lastEnd) tap.lastEnd = at;
      _maybeClose(tap);
    } catch (_) {
      /* never break the host */
    }
  }

  /// A tied call turned out not to be the tap's after all: it handed its place
  /// to the request it joined, or its request already names a trace of the
  /// app's own choosing. Its row is given back. Once per call. Never throws.
  static void untie(TapTie? tie) {
    try {
      if (tie == null || tie._released) return;
      tie._released = true;
      if (_calls > 0) _calls -= 1;
      final tap = tie._tap;
      if (tap.closed) return;
      if (tap.rows > 1) tap.rows -= 1;
      if (tap.pending > 0) tap.pending -= 1;
      _maybeClose(tap);
    } catch (_) {
      /* never break the host */
    }
  }

  /// A screen started mounting. When that happened while tap code ran, the
  /// tap opened it, and waits for its first frame before it closes.
  static void noteScreenOpened(Object token) {
    try {
      final tap = _window;
      if (tap == null || tap.closed || !tap.handling) return;
      tap.awaiting = token;
    } catch (_) {
      /* never break the host */
    }
  }

  /// The screen's first frame was reported drawn at [at].
  static void noteScreenDrawn(Object token, double at) =>
      _screenEnded(token, at);

  /// The screen will never be drawn as itself — it went away first, a newer
  /// screen replaced it, the app left the screen, or its frame could not be
  /// read honestly. A tap waiting on it claims no screen time for it.
  static void noteScreenGone(Object token) => _screenEnded(token, null);

  static void _screenEnded(Object token, double? at) {
    try {
      if (_open.isEmpty) return;
      for (final tap in List<_OpenTap>.of(_open)) {
        if (tap.closed || !identical(tap.awaiting, token)) continue;
        tap.awaiting = null;
        if (at != null && at >= tap.t0) {
          final before = tap.screenEnd;
          tap.screenEnd = before == null || at > before ? at : before;
        }
        _maybeClose(tap);
      }
    } catch (_) {
      /* never break the host */
    }
  }

  static void _closeTap(_OpenTap tap) {
    if (tap.closed) return;
    final pending = tap.pending;
    _forget(tap);
    final traceId = tap.traceId;
    final spanId = tap.spanId;
    if (traceId == null || spanId == null) return;
    // Nothing under it was sent, and nothing will be: a tap step with no call
    // beneath it says an action happened that the drawing cannot show.
    if (tap.sent == 0 && pending == 0) return;
    if (!_mayRecord(tap)) return;
    final now = Trace.nowMs();
    var end = tap.lastEnd;
    final screenEnd = tap.screenEnd;
    if (screenEnd != null && screenEnd > end) end = screenEnd;
    // A call still running at the close was still being waited on.
    if (pending > 0 && now > end) end = now;
    if (end < tap.t0) end = tap.t0;
    SpanEmitter.record(
      traceId,
      tap.label,
      end - tap.t0,
      0.0,
      spanId,
      null,
      'press',
    );
    _started += 1;
  }

  /// Drop every open tap unsent — the kit locked, forgot its measurements, or
  /// handed over. Nothing made before that leaves after it.
  static void dropOpenTaps() {
    for (final tap in List<_OpenTap>.of(_open)) {
      _forget(tap);
    }
    _window = null;
  }

  /// Forget every tap and every count (tests).
  static void resetForTests() {
    dropOpenTaps();
    capForTests = null;
    _seen = 0;
    _started = 0;
    _calls = 0;
    _overCap = 0;
  }
}
