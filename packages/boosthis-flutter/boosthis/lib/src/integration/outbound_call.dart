/// One outbound request, as every Boosthis network adapter reports it.
///
/// Two adapters watch outbound HTTP in a Flutter app: the chained
/// `BoosthisHttpOverrides` (every `dart:io` `HttpClient`, which covers
/// package:http and Dio on its default IO adapter) and the optional
/// `boosthis_dio` add-on's interceptor (every call a Dio instance makes, on any
/// adapter). Both report through this ONE class, so the clock, the trace
/// headers, the AI classification, the cache and screen readings and the
/// outcome mapping cannot drift apart between them.
///
/// Lifecycle, each step at most once and in this order:
///   1. [OutboundCall.begin] at the adapter's synchronous call site. It starts
///      the clock and mints the span, whose parent is the scope open NOW.
///   2. [attachTraceHeaders] just before the request leaves.
///   3. [sent] at the send boundary. It notes the screen the call was sent
///      from and classifies the call by host for the AI readings.
///   4. [responded] when a status line and headers arrive, or [failed] when the
///      request ends without one (an error, a timeout, a cancel). Never both.
///
/// PRIVACY: the host and the path are read in process only — the host by the
/// AI classifier, the path only to recognise an inference-shaped POST — and,
/// only while the developer has declared calls that wait on purpose, the
/// address is compared against those names. None of them, nor any header,
/// query or body, is kept or put in a payload. Every step is guarded, so a
/// failure in here can never break or delay the request.
///
/// COUNT ONCE. An adapter that sits ABOVE dart:io (the Dio interceptor) begins
/// with `yieldsToHttpClient: true`. If that same request then reaches the
/// chained overrides, the overrides' call adopts it — including a
/// classification already made — and measures it, while the yielding call
/// records nothing. The evidence is per call, never a guess from which
/// adapter or which overrides happen to be installed:
///   - where the yielding call WROTE the trace headers, its own span id in the
///     parent header names it exactly;
///   - where it wrote nothing (the destination may not see the trace, the app
///     wrote its own, or Dio will follow redirects itself), the request's own
///     method and address name it, oldest first. Two identical requests in
///     flight at once through both adapters are the one case this cannot tell
///     apart, and then each is still counted once — only possibly under the
///     other's adapter.
///
/// WHERE THE TRACE GOES (BOOSTHIS_TRACE_PROPAGATION_V1, trace_propagation.dart).
/// The three headers are written only to a destination the developer named or
/// to one of the project's own servers by code, never over a header the app
/// wrote itself, and never by a yielding adapter that cannot stop its client
/// from carrying them across a redirect to another host. Passing the trace on
/// is kept apart from measuring: every call is measured and every call's step
/// is filed (while full details are on) whether or not anything was written.
///
/// A yielding call is remembered WEAKLY until it ends or is adopted, and is
/// never forgotten while anything still holds it. Forgetting a live call
/// would let the overrides measure a request the call then measures again;
/// a call nobody holds can never record, so dropping it costs nothing.
///
/// A PERSON'S TAP. A call begun while tap code the app handed to
/// `Instrument.trackTap` is running is tied to that tap (tap_trace.dart): it
/// joins the tap's trace, names no parent, and sits at its distance from the
/// tap. Whether a call is the tap's is decided at [begin] — the synchronous
/// call site — and nowhere later; the overrides' call that adopts a yielding
/// one takes over the yielding call's answer with the rest of it.
library;

import '../boosthis_facade.dart' show Boosthis;
import '../core/runtime_flags.dart' show RuntimeFlags;
import '../core/kill_switch.dart';
import '../core/telemetry.dart' show Telemetry;
import 'ai_calls.dart' show AiCallHandle, AiCalls;
import 'declared_calls.dart' show DeclaredCallRule, DeclaredCalls;
import 'span_emitter.dart' show SpanEmitter;
import 'span_scope.dart' show SpanHandle, SpanScope;
import 'span_work.dart' show outcomeForStatus;
import 'tap_trace.dart' show TapTie, TapTrace;
import 'trace.dart' show Trace;
import 'trace_propagation.dart' show TracePropagation;

class OutboundCall {
  static final OutboundCall _inactive =
      OutboundCall._('', '', null, 0, false, Stopwatch());
  OutboundCall._(
    this._method,
    this._host,
    this._span,
    this._startedAt,
    this._yields,
    this._watch,
  );

  /// How many remembered yielding calls may build up before the set is swept.
  /// A sweep forgets only calls nothing holds any more (a request another
  /// interceptor dropped before it was sent, once the collector reclaims it)
  /// and NEVER a live one, so the set stays bounded by the requests actually
  /// in flight and no request is ever measured twice, however many run at
  /// once. While live calls alone exceed this, the next sweep waits until the
  /// set has doubled, so sweeping stays cheap per call.
  static const int maxYielding = 256;

  static final Map<String, WeakReference<OutboundCall>> _yielding =
      <String, WeakReference<OutboundCall>>{};

  /// Yielding calls that wrote no trace header, by their request's method and
  /// address, oldest first — the evidence the overrides adopt them by.
  static final Map<String, List<WeakReference<OutboundCall>>> _byAddress =
      <String, List<WeakReference<OutboundCall>>>{};

  /// Yielding calls adopted by address whose own end has not come yet. Two
  /// identical requests can be paired the wrong way round; see [_finish].
  static final Map<String, List<WeakReference<OutboundCall>>> _adoptedByAddress =
      <String, List<WeakReference<OutboundCall>>>{};
  static int _sweepAt = maxYielding;

  /// Test seam: the clock each new call is timed with, so a test can run a
  /// 25-second long-poll without waiting 25 seconds. Null — always, outside
  /// tests — times every call with a real [Stopwatch].
  static Stopwatch Function()? clockForTests;

  final String _method;
  final String _host;
  final SpanHandle? _span;
  final double _startedAt;
  final bool _yields;
  final Stopwatch _watch;
  final int _generation = KillSwitch.handoverGeneration;
  bool get _allowed => !identical(this, _inactive) && KillSwitch.isActive() &&
      _generation == KillSwitch.handoverGeneration;

  String? _traceId;
  double? _startOffsetMs;
  bool _sent = false;
  String? _routeAtSend;
  AiCallHandle? _aiCall;
  OutboundCall? _adopted;
  bool _handedOver = false;
  bool _done = false;
  String? _addressKey;

  /// The overrides' call that adopted this one, when adopted by address.
  OutboundCall? _adopter;

  /// The tap this call was tied to, until it ends or hands its place over.
  TapTie? _tie;

  /// The declared name this call matched at [sent], or null. Never the
  /// address itself.
  DeclaredCallRule? _declared;

  /// Begin one request. [method] is the HTTP verb as the client spells it;
  /// [host] is used in process only. Set [yieldsToHttpClient] for an adapter
  /// that sits above `dart:io` and must stand down when the chained overrides
  /// measure the same request.
  static OutboundCall begin({
    required String method,
    required String host,
    bool yieldsToHttpClient = false,
  }) {
    if (!KillSwitch.isActive()) return _inactive;
    final watch = (clockForTests?.call() ?? Stopwatch())..start();
    SpanHandle? span;
    var startedAt = 0.0;
    var verb = 'GET';
    try {
      verb = method.toUpperCase();
      // Mint at the synchronous call site, so the parent is the scope open
      // NOW, never one that happens to be open after a Future resolves.
      span = RuntimeFlags.disabled ? null : SpanScope.beginSpan();
      startedAt = Trace.nowMs();
    } catch (_) {
      /* instrumentation must never break the request */
    }
    final call = OutboundCall._(
      verb,
      host,
      span,
      startedAt,
      yieldsToHttpClient,
      watch,
    );
    // A call inside a span the app opened belongs to that span, never to a
    // tap: the app already said what caused it.
    if (span != null && span.parentSpanId == null) {
      call._tie = TapTrace.tieCall();
    }
    if (yieldsToHttpClient && span != null) {
      try {
        _yielding[span.spanId] = WeakReference<OutboundCall>(call);
        if (_yielding.length > _sweepAt) _sweep();
      } catch (_) {
        /* bookkeeping only */
      }
    }
    return call;
  }

  /// The three trace headers, lowercased: never copied onto a redirect's next
  /// request by a hook that follows redirects itself.
  static const List<String> traceHeaderNames = <String>[
    Trace.traceHeader,
    SpanScope.parentHeader,
    Trace.elapsedHeader,
  ];

  /// Whether the chained overrides took this request over, so this call
  /// records nothing. Only a yielding call can be handed over.
  bool get handedOver => _handedOver;

  /// Whether this call took over a yielding call (the overrides' side).
  bool get adoptedAnother => _adopted != null;

  /// How many yielding calls are remembered right now. A call nothing holds
  /// any more still counts until the next sweep.
  static int get yieldingCount => _yielding.length;

  /// Forget every remembered call that nothing holds any more, or that has
  /// already ended. A live call is never forgotten.
  static void _sweep() {
    _yielding.removeWhere((_, WeakReference<OutboundCall> ref) {
      final call = ref.target;
      return call == null || call._done;
    });
    _byAddress.removeWhere((_, List<WeakReference<OutboundCall>> refs) {
      refs.removeWhere((ref) {
        final call = ref.target;
        return call == null || call._done || call._handedOver;
      });
      return refs.isEmpty;
    });
    _adoptedByAddress.removeWhere((_, List<WeakReference<OutboundCall>> refs) {
      refs.removeWhere((ref) {
        final call = ref.target;
        return call == null || call._done || !call._handedOver;
      });
      return refs.isEmpty;
    });
    final live = _yielding.length;
    _sweepAt = live * 2 > maxYielding ? live * 2 : maxYielding;
  }

  /// The request's method and address as one key: scheme, host and port
  /// lowercased, an empty path as "/", the query kept, the fragment dropped —
  /// the same request read the same way by Dio and by dart:io.
  static String? _keyOf(String method, Uri? uri) {
    if (uri == null || !uri.hasAuthority) return null;
    final path = uri.path.isEmpty ? '/' : uri.path;
    final query = uri.hasQuery ? '?${uri.query}' : '';
    return '${method.toUpperCase()} ${uri.scheme.toLowerCase()}://'
        '${uri.host.toLowerCase()}:${uri.port}$path$query';
  }

  /// Attach the three trace headers, under the destination rule.
  ///
  /// [read] returns the first value of a header or null, [remove] removes
  /// every value of a header and [set] sets one value. [uri] is the address
  /// the client will dial. [mayWrite] is false for a yielding adapter whose
  /// client would carry the headers across a redirect to another host.
  ///
  /// The headers are written only when the destination may see the trace and
  /// the request carries none of the three already. A request whose headers
  /// were written by the yielding call this one adopts is OURS, and is
  /// re-stamped with this call's span. Returns whether the headers were
  /// written; the call's step is filed either way.
  bool attachTraceHeaders({
    required String? Function(String name) read,
    required void Function(String name) remove,
    required void Function(String name, String value) set,
    Uri? uri,
    bool mayWrite = true,
  }) {
    if (!_allowed) return false;
    final span = _span;
    if (span == null) return false;
    try {
      var ours = false;
      if (!_yields) {
        ours = _adoptFrom(read(SpanScope.parentHeader));
        if (!ours) _adoptByAddress(_keyOf(_method, uri));
      }
      final incoming = read(Trace.traceHeader);
      final carriesApps = !ours &&
          (incoming != null ||
              read(SpanScope.parentHeader) != null ||
              read(Trace.elapsedHeader) != null);
      var tie = _tie;
      if (tie != null &&
          Trace.isValidTraceId(incoming) &&
          incoming != tie.traceId) {
        // The request already names a trace of the app's own choosing. That
        // choice wins, and the call is not drawn under the tap.
        TapTrace.untie(tie);
        _tie = tie = null;
      }
      final traceId = tie?.traceId ?? Trace.sanitizeTraceId(incoming);
      final offset = Trace.spanStartOffset(traceId, _startedAt);
      _traceId = traceId;
      _startOffsetMs = offset;
      final write = mayWrite &&
          !carriesApps &&
          (ours ||
              TracePropagation.shouldPropagateTo(
                uri?.scheme,
                uri?.host ?? _host,
              ));
      if (!write) {
        if (_yields) _rememberByAddress(_keyOf(_method, uri));
        return false;
      }
      remove(Trace.traceHeader);
      remove(Trace.elapsedHeader);
      remove(SpanScope.parentHeader);
      set(Trace.traceHeader, traceId);
      set(SpanScope.parentHeader, span.spanId);
      if (offset != null) set(Trace.elapsedHeader, offset.round().toString());
      return true;
    } catch (_) {
      // Header propagation is instrumentation and must never block a request.
      return false;
    }
  }

  void _rememberByAddress(String? key) {
    if (key == null) return;
    try {
      _addressKey = key;
      (_byAddress[key] ??= <WeakReference<OutboundCall>>[])
          .add(WeakReference<OutboundCall>(this));
    } catch (_) {
      /* bookkeeping only */
    }
  }

  bool _adoptFrom(String? incomingParent) {
    if (incomingParent == null || incomingParent.isEmpty) return false;
    final upstream = _yielding.remove(incomingParent)?.target;
    if (upstream == null || upstream._done || upstream._handedOver) {
      return false;
    }
    _takeOver(upstream);
    return true;
  }

  void _adoptByAddress(String? key) {
    if (key == null) return;
    final refs = _byAddress[key];
    if (refs == null) return;
    while (refs.isNotEmpty) {
      final upstream = refs.removeAt(0).target;
      if (upstream == null || upstream._done || upstream._handedOver) continue;
      final span = upstream._span;
      if (span != null) _yielding.remove(span.spanId);
      _takeOver(upstream);
      upstream._adopter = this;
      (_adoptedByAddress[key] ??= <WeakReference<OutboundCall>>[])
          .add(WeakReference<OutboundCall>(upstream));
      break;
    }
    if (refs.isEmpty) _byAddress.remove(key);
  }

  void _takeOver(OutboundCall upstream) {
    upstream._handedOver = true;
    _adopted = upstream;
    // It is the request the upstream call began, so whether a tap caused it
    // was decided there, at its own call site — this side's answer is let go.
    final mine = _tie;
    final theirs = upstream._tie;
    upstream._tie = null;
    if (mine != null && !identical(mine, theirs)) TapTrace.untie(mine);
    _tie = theirs;
  }

  /// The send boundary: note the screen and classify the call by host. A call
  /// that adopted a yielding one keeps the classification already made there,
  /// so one request is never classified twice.
  ///
  /// [uri] is the address the call is made to. It is compared here against
  /// the calls the developer declared as waiting on purpose (a long-poll) and
  /// then dropped: only the answer "declared or not" is kept, never the
  /// address. An adapter that passes no address is never matched.
  void sent({required String path, Uri? uri}) {
    if (!_allowed) return;
    if (_sent) return;
    _sent = true;
    try {
      _declared = DeclaredCalls.matchUri(uri);
    } catch (_) {
      /* matching must never break the request */
    }
    try {
      _routeAtSend = Boosthis.currentRoute;
      final upstream = _adopted;
      if (upstream != null && upstream._sent) {
        _aiCall = upstream._aiCall;
        upstream._aiCall = null;
        return;
      }
      _aiCall = Boosthis.recordOutboundSent(
        host: _host,
        method: _method,
        path: path,
      );
    } catch (_) {
      /* classification must never break the request */
    }
  }

  /// A status line and headers arrived. A status of 400 or above is a failed
  /// call; [readHeader] is read only for the cache verdict on the reply.
  void responded(int? statusCode, String? Function(String name) readHeader) {
    if (!_allowed) return;
    if (!_finish()) return;
    try {
      final failed = statusCode != null && statusCode >= 400;
      Boosthis.recordUpstreamCacheReply(readHeader);
      Boosthis.recordRouteOutboundResult(route: _routeAtSend, failed: failed);
      _finishAiCall(failed: failed);
      _record(stalled: false, statusCode: statusCode);
    } catch (_) {
      /* sampling must never break the request */
    }
  }

  /// The request ended without a response: an error, a timeout or a cancel.
  void failed() {
    if (!_allowed) return;
    if (!_finish()) return;
    try {
      Boosthis.recordRouteOutboundResult(route: _routeAtSend, failed: true);
      _finishAiCall(failed: true);
      _record(stalled: true);
    } catch (_) {
      /* sampling must never break the request */
    }
  }

  /// Close this call's AI-call handle, if the host made it one. A call
  /// declared as waiting on purpose still counts in the AI reading, and so
  /// does its failure, but its wait stays out of the AI timings, as it stays
  /// out of the network reading.
  void _finishAiCall({required bool failed}) {
    if (_declared != null) {
      AiCalls.finished(
        _aiCall,
        durationMs: _watch.elapsedMilliseconds,
        failed: failed,
        timed: false,
      );
      return;
    }
    Boosthis.recordOutboundFinished(
      _aiCall,
      durationMs: _watch.elapsedMilliseconds,
      failed: failed,
    );
  }

  /// True when this call should record now: the first end, not handed over.
  bool _finish() {
    if (_done) return false;
    _done = true;
    try {
      final span = _span;
      if (_yields &&
          span != null &&
          identical(_yielding[span.spanId]?.target, this)) {
        _yielding.remove(span.spanId);
      }
      final key = _addressKey;
      if (key != null) {
        final refs = _byAddress[key];
        refs?.removeWhere((ref) => identical(ref.target, this));
        if (refs != null && refs.isEmpty) _byAddress.remove(key);
        _settleTwin(key);
      }
    } catch (_) {
      /* bookkeeping only */
    }
    return !_handedOver;
  }

  /// Two identical requests in flight at once are told apart by nothing: the
  /// overrides adopt the OLDEST yielding call with that address, which may be
  /// the other request's. When this call ends un-adopted while a twin's
  /// adopter has already ended, the adopter measured THIS request: the two
  /// swap places, so this call stands down and the twin waits for its own
  /// request's adopter. Each request is then counted once, by one side.
  void _settleTwin(String key) {
    final adopted = _adoptedByAddress[key];
    if (adopted == null) return;
    if (_handedOver) {
      adopted.removeWhere((ref) => identical(ref.target, this));
    } else {
      for (var i = 0; i < adopted.length; i++) {
        final twin = adopted[i].target;
        if (twin == null || twin._done || identical(twin, this)) continue;
        final adopter = twin._adopter;
        if (adopter == null || !adopter._done) continue;
        adopted.removeAt(i);
        twin
          .._handedOver = false
          .._adopter = null
          .._aiCall = _aiCall
          .._tie = _tie;
        _aiCall = null;
        _tie = null;
        _handedOver = true;
        _adopter = adopter;
        (_byAddress[key] ??= <WeakReference<OutboundCall>>[])
            .insert(0, WeakReference<OutboundCall>(twin));
        break;
      }
    }
    adopted.removeWhere((ref) => ref.target == null);
    if (adopted.isEmpty) _adoptedByAddress.remove(key);
  }

  void _record({required bool stalled, int? statusCode}) {
    final tie = _tie;
    _tie = null;
    var recorded = false;
    try {
      _watch.stop();
      final declared = _declared;
      if (declared != null) {
        // A call declared as waiting on purpose: an answer is kept out of the
        // network reading and counted; no answer is still a failure, never a
        // stall, and its wait is never banked.
        Boosthis.recordDeclaredOutbound(
          declared,
          durationMs: _watch.elapsedMilliseconds,
          answered: !stalled,
        );
      } else {
        // Host + duration + stalled flag ONLY; the sampler keeps a coarse
        // duration and an outcome, never the host.
        Boosthis.recordOutbound(
          host: _host,
          durationMs: _watch.elapsedMilliseconds,
          stalled: stalled,
        );
      }
      final traceId = _traceId;
      final offset = _startOffsetMs;
      final span = _span;
      if (Telemetry.fullTelemetry &&
          traceId != null &&
          offset != null &&
          span != null) {
        SpanEmitter.record(
          traceId,
          SpanEmitter.outboundLabel(_method),
          _watch.elapsedMilliseconds.toDouble(),
          offset,
          span.spanId,
          // A call tied to a tap names no parent: the server draws the tap as
          // the parent of the steps in its trace that name none.
          tie != null ? null : span.parentSpanId,
          'http',
          outcomeForStatus(statusCode, stalled),
          // The server draws a declared call's span as waiting on purpose
          // and never rates it.
          declared != null ? SpanEmitter.declaredWait : null,
        );
        recorded = true;
      }
    } catch (_) {
      /* sampling must never break the request */
    } finally {
      if (tie != null) {
        // A call declared as waiting on purpose is still the tap's, and still
        // drawn under it, but the tap does not wait on it.
        TapTrace.callEnded(
          tie,
          at: _startedAt + _watch.elapsedMilliseconds,
          sent: recorded,
          waitsOnPurpose: _declared != null,
        );
      }
    }
  }

  /// Forget every yielding call on a lock, and between isolated tests.
  static void resetForTests() {
    _yielding.clear();
    _byAddress.clear();
    _adoptedByAddress.clear();
    _sweepAt = maxYielding;
  }
}
