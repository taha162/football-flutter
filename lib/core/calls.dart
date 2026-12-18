/// Voice calls between the two members of a direct conversation: the same
/// calls as on the site (components/calls/call-provider.tsx) and the React
/// Native app, so a phone and a browser can call each other.
///
/// The sound goes phone to phone (WebRTC). The database rings the other
/// person (a `calls` row), carries the connection set-up (`call_signals`),
/// and records how the call ended. Both arrive live through Supabase
/// Realtime, with check-ins every few seconds as a fallback, so a missed live
/// update can't leave a call hanging. A call rings where the app or the site
/// is open; otherwise the person called gets a missed-call notification.
library;

import 'audio_focus.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:record/record.dart' show AudioRecorder;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repository.dart' show publicUrl;
import 'push.dart' show onPushedCall;
import 'session.dart';
import 'site_api.dart';
import 'system_call.dart';

SupabaseClient get _db => Supabase.instance.client;

enum CallPhase { idle, outgoing, incoming, connecting, active, ended }

/// How a call ended, or why it couldn't start (the site's `calls.note`).
enum CallNote { ended, noAnswer, busy, failed, micDenied, unsupported, blocked, unavailable, rateLimited, error }

class CallPeer {
  const CallPeer({required this.id, required this.name, this.avatarUrl});

  final String id, name;
  final String? avatarUrl;
}

const _heartbeat = Duration(seconds: 8);
const _incomingCheck = Duration(seconds: 4);
const _ringTimeout = Duration(seconds: 45);
const _incomingTimeout = Duration(seconds: 55);
const _connectTimeout = Duration(seconds: 30);
const _reconnectGrace = Duration(seconds: 15);
const _subscribeWait = Duration(seconds: 5);
const _noteShown = Duration(milliseconds: 2600);
const _open = {'ringing', 'active'};

/// The database's refusal, as the note shown.
CallNote noteFor(String message) => switch (message) {
  'user_busy' => CallNote.busy,
  'user_blocked' => CallNote.blocked,
  'rate_limited' => CallNote.rateLimited,
  'user_not_found' || 'conversation_not_found' || 'conversation_locked' || 'profile_incomplete' => CallNote.unavailable,
  _ => CallNote.error,
};

/// The call on this phone (one at a time), mounted once for the signed-in
/// member so a call carries on while they move between screens.
class CallEngine extends ChangeNotifier {
  CallEngine({SystemCalls? system}) : _system = system {
    _systemActions = system?.actions.listen(_onSystem);
  }

  /// The phone's own call screens (none on the web and in tests).
  final SystemCalls? _system;
  StreamSubscription<SystemCallAction>? _systemActions;

  /// This call as the phone knows it (its CallKit / Telecom identity).
  String? _systemId;
  bool _systemAnswered = false;

  /// A call answered on the phone's screen before the app knew of it (the
  /// app was closed: the site's push rang the phone, migration 0054).
  String? _answeredEarly;

  /// Calls the app itself took off the phone's screen. Their screen reports
  /// it back (an unanswered call ended by the app as a refusal): that is
  /// not the member refusing, and nothing is passed on to the site.
  final _selfEnded = <String>{};

  /// Tests: the calls ended on the site, instead of asking the database.
  @visibleForTesting
  List<String>? debugServerEnds;

  @visibleForTesting
  set debugSystemId(String id) => _systemId = id;

  CallPhase phase = CallPhase.idle;
  CallPeer? peer;
  // A call starts on the earpiece, as a phone call does; the button moves it to the loudspeaker.
  bool ringing = false, muted = false, speaker = false, reconnecting = false, minimized = false;
  DateTime? connectedAt;
  int? durationAtEnd;
  CallNote? note;

  String? _me, _callId, _role;
  RTCPeerConnection? _pc;
  Completer<RTCPeerConnection?> _peerWait = Completer();
  MediaStream? _local;
  RealtimeChannel? _watch, _signals;
  final _seen = <int>{};
  Future<void> _chain = Future.value();
  final _pending = <Map<String, dynamic>>[];
  Future<List<Map<String, dynamic>>>? _ice;
  final _timers = <Timer>{};
  Timer? _beat, _buzz;
  bool _offered = false, _disposed = false;
  int _generation = 0;

  bool _current(int gen) => gen == _generation && !_disposed;

  void _set(void Function() change) {
    if (_disposed) return;
    change();
    callAudioActive.value = phase == CallPhase.outgoing || phase == CallPhase.connecting || phase == CallPhase.active;
    notifyListeners();
  }

  void _later(Duration d, void Function() fn) {
    late final Timer t;
    t = Timer(d, () {
      _timers.remove(t);
      fn();
    });
    _timers.add(t);
  }

  void _teardown() {
    _generation++;
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    _beat?.cancel();
    _beat = null;
    _buzz?.cancel();
    _buzz = null;
    final pc = _pc;
    _pc = null;
    if (pc != null) unawaited(pc.close());
    if (!_peerWait.isCompleted) _peerWait.complete(null);
    _peerWait = Completer();
    for (final t in _local?.getTracks() ?? const <MediaStreamTrack>[]) {
      unawaited(t.stop());
    }
    unawaited(_local?.dispose());
    _local = null;
    final ch = _signals;
    _signals = null;
    if (ch != null) unawaited(_db.removeChannel(ch));
    _callId = null;
    _role = null;
    _seen.clear();
    _chain = Future.value();
    _pending.clear();
    _ice = null;
    _offered = false;
    connectedAt = null;
    muted = false;
    speaker = false;
    reconnecting = false;
    ringing = false;
  }

  void _finish(CallNote? why) {
    _endSystem();
    final started = connectedAt;
    final seconds = started == null ? null : DateTime.now().difference(started).inSeconds;
    _teardown();
    if (why == null) {
      _set(() {
        phase = CallPhase.idle;
        peer = null;
        note = null;
        minimized = false;
      });
      return;
    }
    _set(() {
      phase = CallPhase.ended;
      note = why;
      durationAtEnd = why == CallNote.ended ? seconds : null;
      minimized = false;
    });
    final gen = _generation;
    _later(_noteShown, () {
      if (_current(gen) && phase == CallPhase.ended) dismiss();
    });
  }

  Future<void> _endOnServer(String? callId, String reason) async {
    if (callId == null) return;
    final record = debugServerEnds;
    if (record != null) return record.add('$callId $reason');
    try {
      await _db.rpc('end_call', params: {'p_call_id': callId, 'p_reason': reason});
    } catch (_) {}
  }

  void _startHeartbeat(Duration every) {
    final gen = _generation;
    final id = _callId;
    _beat?.cancel();
    _beat = Timer.periodic(every, (_) async {
      if (!_current(gen) || id == null) return;
      try {
        final status = await _db.rpc('call_heartbeat', params: {'p_call_id': id});
        if (!_current(gen)) return;
        _onStatus(id, '$status');
        // Set-up messages a live update may have dropped.
        if (_current(gen) && phase == CallPhase.connecting) unawaited(_catchUp(id, gen));
      } catch (_) {}
    });
  }

  void _onStatus(String callId, String status) {
    if (callId != _callId) return;
    if (status == 'active') {
      if (_role == 'caller' && phase == CallPhase.outgoing) {
        unawaited(_connectAsCaller());
      } else if (_role == 'callee' && phase == CallPhase.incoming) {
        // Picked up on another of this person's devices (the site, another phone).
        _finish(null);
      }
      return;
    }
    if (_open.contains(status)) return;
    if (phase == CallPhase.incoming) return _finish(null);
    if (status == 'ended') return _finish(CallNote.ended);
    if (status == 'failed') return _finish(CallNote.failed);
    _finish(_role == 'caller' ? CallNote.noAnswer : null);
  }

  void _onRow(Map<String, dynamic> row) {
    final me = _me;
    if (me == null) return;
    final id = row['id'] as String?;
    if (id == null) return;
    if (id == _callId) return _onStatus(id, '${row['status']}');
    if (row['callee_id'] == me && row['status'] == 'ringing' && (phase == CallPhase.idle || phase == CallPhase.ended)) unawaited(_ring(row));
  }

  Future<void> _ring(Map<String, dynamic> row) async {
    _teardown();
    final gen = _generation;
    final caller = row['caller_id'] as String;
    _callId = row['id'] as String;
    _role = 'callee';
    _set(() {
      phase = CallPhase.incoming;
      peer = CallPeer(id: caller, name: '');
      note = null;
      minimized = false;
    });
    // The phone buzzes while it rings.
    _buzz = Timer.periodic(const Duration(milliseconds: 1400), (_) => HapticFeedback.heavyImpact());
    unawaited(HapticFeedback.heavyImpact());
    _later(_incomingTimeout, () {
      if (_current(gen) && phase == CallPhase.incoming) {
        unawaited(_endOnServer(row['id'] as String, 'timeout'));
        _finish(null);
      }
    });
    _startHeartbeat(_incomingCheck);
    try {
      final p = await _db.from('profiles').select('display_name, avatar_path').eq('id', caller).maybeSingle();
      if (_current(gen)) {
        _set(() => peer = CallPeer(id: caller, name: p?['display_name'] as String? ?? '', avatarUrl: publicUrl('avatars', p?['avatar_path'] as String?)));
      }
    } catch (_) {}
    final system = _system;
    final callId = _callId;
    if (system == null || callId == null || !_current(gen) || phase != CallPhase.incoming) return;
    // The phone's ringing screen has the call's own id: the site's push may
    // already show it (the app was closed), so answering or declining here
    // also takes it away there.
    _systemId = callId;
    final known = await system.isKnown(callId);
    if (!_current(gen) || phase != CallPhase.incoming) return;
    // Out of the app (or the screen locked): the phone's own ringing screen,
    // unless the push already rings it there (a second one would ring again
    // after an answer, and its time running out would end the call).
    if (!known && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      unawaited(system.incoming(callId, name: peer?.name ?? '', avatarUrl: peer?.avatarUrl));
    }
    // Answered there already: the call goes on at once.
    final early = _answeredEarly == callId.toLowerCase() || (await system.answered()).contains(callId.toLowerCase());
    if (early && _current(gen) && phase == CallPhase.incoming) {
      _answeredEarly = null;
      _systemAnswered = true;
      unawaited(accept());
    }
  }

  bool get _free => phase == CallPhase.idle || phase == CallPhase.ended;

  Future<void> _checkWaiting() async {
    final me = _me;
    if (me == null || !_free) return;
    try {
      final rows = await _db.from('calls').select().eq('callee_id', me).eq('status', 'ringing').order('created_at', ascending: false).limit(1);
      if (rows.isEmpty || !_free) return;
      final row = rows.first;
      // The check-in closes a call that rang out long ago instead of ringing again.
      final status = await _db.rpc('call_heartbeat', params: {'p_call_id': row['id']});
      if (status == 'ringing' && _free) unawaited(_ring(row));
    } catch (_) {}
  }

  /// The site's push says a call rings while the app is on the screen
  /// (Android): the app rings it itself, if a live update didn't already.
  void pushedCall(String id) {
    if (_me == null || !_free) return;
    unawaited(_checkWaiting());
  }

  /// Listens for calls to (and answers to calls from) [me].
  void watch(String me) {
    if (_me == me) return;
    unwatch();
    _me = me;
    _watch = _db
        .channel('calls:$me')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'calls',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'callee_id', value: me),
          callback: (p) => _onRow(p.newRecord),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'calls',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'callee_id', value: me),
          callback: (p) => _onRow(p.newRecord),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'calls',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'caller_id', value: me),
          callback: (p) => _onRow(p.newRecord),
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) unawaited(_checkWaiting());
        });
  }

  /// Signed out: any call ends.
  void unwatch() {
    final ch = _watch;
    _watch = null;
    if (ch != null) unawaited(_db.removeChannel(ch));
    if (_callId != null) {
      unawaited(_endOnServer(_callId, phase == CallPhase.incoming ? 'decline' : 'hangup'));
      _finish(null);
    }
    _me = null;
  }

  Future<void> _openSignals(String callId, int gen) async {
    final ready = Completer<void>();
    _signals = _db
        .channel('call:$callId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'call_signals',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'call_id', value: callId),
          callback: (p) => _onSignal(p.newRecord, gen),
        )
        .subscribe((status, _) {
          if (!ready.isCompleted && status != RealtimeSubscribeStatus.closed) ready.complete();
        });
    await ready.future.timeout(_subscribeWait, onTimeout: () {});
    if (_current(gen)) await _catchUp(callId, gen);
  }

  Future<void> _catchUp(String callId, int gen) async {
    try {
      final rows = await _db.from('call_signals').select().eq('call_id', callId).order('id');
      if (!_current(gen)) return;
      for (final r in rows) {
        _onSignal(r, gen);
      }
    } catch (_) {}
  }

  void _onSignal(Map<String, dynamic> row, int gen) {
    final id = (row['id'] as num?)?.toInt();
    if (!_current(gen) || id == null || row['sender_id'] == _me || _seen.contains(id)) return;
    _seen.add(id);
    _chain = _chain.then((_) => _handleSignal(row, gen)).catchError((_) {});
  }

  Future<void> _handleSignal(Map<String, dynamic> row, int gen) async {
    final pc = await _peerWait.future;
    if (pc == null || !_current(gen)) return;
    final payload = Map<String, dynamic>.from(row['payload'] as Map? ?? const {});
    final kind = row['kind'];
    if (kind == 'offer' && _role == 'callee') {
      await pc.setRemoteDescription(RTCSessionDescription(payload['sdp'] as String?, payload['type'] as String?));
      await _flushCandidates(pc);
      final answer = await pc.createAnswer();
      await pc.setLocalDescription(answer);
      await _sendSignal('answer', {'type': answer.type, 'sdp': answer.sdp ?? ''});
    } else if (kind == 'answer' && _role == 'caller') {
      if (pc.signalingState != RTCSignalingState.RTCSignalingStateHaveLocalOffer) return;
      await pc.setRemoteDescription(RTCSessionDescription(payload['sdp'] as String?, payload['type'] as String?));
      await _flushCandidates(pc);
    } else if (kind == 'candidate') {
      if (await pc.getRemoteDescription() != null) {
        await pc.addCandidate(_candidate(payload)).catchError((_) {});
      } else {
        _pending.add(payload);
      }
    }
  }

  static RTCIceCandidate _candidate(Map<String, dynamic> c) =>
      RTCIceCandidate(c['candidate'] as String?, c['sdpMid'] as String?, (c['sdpMLineIndex'] as num?)?.toInt());

  Future<void> _flushCandidates(RTCPeerConnection pc) async {
    final list = [..._pending];
    _pending.clear();
    for (final c in list) {
      await pc.addCandidate(_candidate(c)).catchError((_) {});
    }
  }

  Future<void> _sendSignal(String kind, Map<String, dynamic> payload) async {
    final id = _callId;
    if (id == null) return;
    try {
      await _db.rpc('send_call_signal', params: {'p_call_id': id, 'p_kind': kind, 'p_payload': payload});
    } catch (_) {}
  }

  /// TURN credentials only for a call this member is on (asked of the site, as on the site).
  Future<List<Map<String, dynamic>>> _iceFor(String callId) async {
    final res = await siteApi('/api/app/call-ice', {'call_id': callId}, withSession: true);
    final servers = res.data['servers'];
    if (servers is List && servers.isNotEmpty) return [for (final s in servers) Map<String, dynamic>.from(s as Map)];
    return const [
      {'urls': 'stun:stun.l.google.com:19302'},
    ];
  }

  Future<RTCPeerConnection?> _createPeer(int gen) async {
    final callId = _callId;
    if (callId == null) return null;
    final servers = await (_ice ??= _iceFor(callId));
    if (!_current(gen)) return null;
    final pc = await createPeerConnection({'iceServers': servers, 'sdpSemantics': 'unified-plan'});
    if (!_current(gen)) {
      await pc.close();
      return null;
    }
    _pc = pc;
    final local = _local;
    if (local != null) {
      for (final t in local.getTracks()) {
        await pc.addTrack(t, local);
      }
    }
    pc.onIceCandidate = (c) {
      if (c.candidate != null && _current(gen)) unawaited(_sendSignal('candidate', c.toMap() as Map<String, dynamic>));
    };
    void onState() {
      if (!_current(gen)) return;
      final ice = pc.iceConnectionState;
      final state = pc.connectionState;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
          ice == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          ice == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _connected();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed || ice == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _failed(gen);
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected || ice == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        _disconnected(gen, pc);
      }
    }

    pc.onConnectionState = (_) => onState();
    pc.onIceConnectionState = (_) => onState();
    if (!_peerWait.isCompleted) _peerWait.complete(pc);
    return pc;
  }

  void _connected() {
    if (phase == CallPhase.active) return _set(() => reconnecting = false);
    _set(() {
      connectedAt = DateTime.now();
      phase = CallPhase.active;
      ringing = false;
      reconnecting = false;
    });
    unawaited(HapticFeedback.mediumImpact());
    final id = _systemId;
    final system = _system;
    if (id != null && system != null) {
      unawaited(() async {
        await system.keepAlive(id);
        await system.connected(id);
        await _applyRoute();
      }());
    } else {
      unawaited(_applyRoute());
    }
  }

  void _failed(int gen) {
    if (!_current(gen)) return;
    unawaited(_endOnServer(_callId, 'failed'));
    _finish(CallNote.failed);
  }

  void _disconnected(int gen, RTCPeerConnection pc) {
    _set(() => reconnecting = true);
    _later(_reconnectGrace, () {
      if (_current(gen) &&
          (pc.connectionState == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
              pc.iceConnectionState == RTCIceConnectionState.RTCIceConnectionStateDisconnected)) {
        _failed(gen);
      }
    });
  }

  void _armConnectTimeout(int gen) => _later(_connectTimeout, () {
    if (_current(gen) && phase != CallPhase.active) _failed(gen);
  });

  Future<void> _connectAsCaller() async {
    if (_offered) return;
    _offered = true;
    final gen = _generation;
    _set(() {
      phase = CallPhase.connecting;
      ringing = false;
    });
    _armConnectTimeout(gen);
    final pc = await _createPeer(gen);
    if (pc == null || !_current(gen)) return;
    try {
      final offer = await pc.createOffer({'offerToReceiveAudio': true});
      await pc.setLocalDescription(offer);
      await _sendSignal('offer', {'type': offer.type, 'sdp': offer.sdp ?? ''});
    } catch (_) {
      _failed(gen);
    }
  }

  /// Waits (a few seconds at most) for the app to be on the screen.
  static Future<void> _untilInFront({Duration most = const Duration(seconds: 6)}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final binding = WidgetsBinding.instance;
    final until = DateTime.now().add(most);
    while (binding.lifecycleState != AppLifecycleState.resumed && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }

  /// Ahead of any call, with the app in front (the Messages tab): the
  /// microphone, and on Android the notifications and full-screen ringing.
  /// Once per install; a call then never stops to ask.
  Future<void> prepare() async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_preparedKey) ?? false) return;
      await prefs.setBool(_preparedKey, true);
      await _system?.prepare();
      final recorder = AudioRecorder();
      try {
        await recorder.hasPermission();
      } finally {
        await recorder.dispose();
      }
    } catch (_) {}
  }

  static const _preparedKey = 'calls.prepared';

  Future<MediaStream?> _mic(int gen) async {
    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
        'video': false,
      });
      if (!_current(gen)) {
        for (final t in stream.getTracks()) {
          await t.stop();
        }
        return null;
      }
      return stream;
    } catch (_) {
      return null;
    }
  }

  /// Calls [to]; with no [conversationId], their direct conversation is
  /// opened first (from a player's page).
  Future<void> start(String? conversationId, CallPeer to) async {
    if (_me == null || (phase != CallPhase.idle && phase != CallPhase.ended)) return;
    _teardown();
    final gen = _generation;
    _set(() {
      phase = CallPhase.outgoing;
      peer = to;
      note = null;
      minimized = false;
    });
    final stream = await _mic(gen);
    if (!_current(gen)) return;
    if (stream == null) return _finish(CallNote.micDenied);
    _local = stream;
    var conversation = conversationId;
    try {
      conversation ??= '${await _db.rpc('start_direct_conversation', params: {'p_user_id': to.id})}';
    } on PostgrestException catch (e) {
      if (_current(gen)) _finish(noteFor(e.message));
      return;
    } catch (_) {
      if (_current(gen)) _finish(CallNote.error);
      return;
    }
    if (!_current(gen)) return;
    String callId;
    try {
      callId = '${await _db.rpc('start_call', params: {'p_conversation_id': conversation})}';
    } on PostgrestException catch (e) {
      if (_current(gen)) _finish(noteFor(e.message));
      return;
    } catch (_) {
      if (_current(gen)) _finish(CallNote.error);
      return;
    }
    if (!_current(gen)) {
      unawaited(_endOnServer(callId, 'hangup'));
      return;
    }
    _callId = callId;
    _role = 'caller';
    _set(() => ringing = true);
    _showOngoing(callId);
    _ice = _iceFor(callId);
    _startHeartbeat(_heartbeat);
    _later(_ringTimeout, () {
      if (_current(gen) && phase == CallPhase.outgoing) {
        unawaited(_endOnServer(callId, 'timeout'));
        _finish(CallNote.noAnswer);
      }
    });
    unawaited(_openSignals(callId, gen));
  }

  Future<void> accept() async {
    final callId = _callId;
    if (phase != CallPhase.incoming || callId == null) return;
    final gen = _generation;
    _buzz?.cancel();
    _set(() => phase = CallPhase.connecting);
    // Answered on Android's call notification: the app is still coming to the
    // front. The microphone (and, the first time, its permission) waits for
    // it: asked from the background it is refused, and the call was declined.
    await _untilInFront();
    if (!_current(gen)) return;
    final stream = await _mic(gen);
    if (!_current(gen)) return;
    if (stream == null) {
      unawaited(_endOnServer(callId, 'decline'));
      return _finish(CallNote.micDenied);
    }
    // Answered on the phone's screen: that call carries on there. Answered
    // in the app while the phone's screen rings it too (the site's push):
    // the phone's call is answered (Android), and goes on under its id with
    // the service that keeps the microphone outside the app. Ending it
    // instead was reported back as a refusal and ended the call. Where the
    // phone can't be told (iPhone), its ringing screen is taken away and the
    // call shown under a new id; where it never rang, the call is shown.
    if (!_systemAnswered) {
      await _takeOverSystemCall(callId);
      if (!_current(gen)) return;
    }
    _local = stream;
    _ice = _iceFor(callId);
    await _openSignals(callId, gen);
    if (!_current(gen)) return;
    Object? status;
    try {
      status = await _db.rpc('answer_call', params: {'p_call_id': callId});
    } catch (_) {
      if (_current(gen)) _finish(CallNote.error);
      return;
    }
    if (!_current(gen)) return;
    if (status != 'active') return _finish(null);
    _startHeartbeat(_heartbeat);
    _armConnectTimeout(gen);
    await _createPeer(gen);
  }

  /// Answered in the app: the phone's own screens follow (see [accept]).
  Future<void> _takeOverSystemCall(String callId) async {
    final system = _system;
    final id = _systemId;
    if (system == null) return;
    if (id != null && await system.acceptRinging(id)) {
      _systemAnswered = true;
      return;
    }
    if (id != null && await system.isRinging(id)) {
      _endSystem();
      _showOngoing(SystemCalls.newId());
      return;
    }
    _showOngoing(callId);
  }

  @visibleForTesting
  Future<void> debugTakeOverSystemCall(String callId) => _takeOverSystemCall(callId);

  void decline() {
    unawaited(_endOnServer(_callId, 'decline'));
    _finish(null);
  }

  void hangUp() {
    final talking = phase == CallPhase.active;
    unawaited(_endOnServer(_callId, 'hangup'));
    _finish(talking ? CallNote.ended : null);
  }

  void toggleMute() {
    final tracks = _local?.getAudioTracks() ?? const <MediaStreamTrack>[];
    if (tracks.isEmpty) return;
    _set(() => muted = !muted);
    for (final t in tracks) {
      t.enabled = !muted;
    }
    final id = _systemId;
    if (id != null) unawaited(_system?.mute(id, muted));
  }

  void _setMuted(bool value) {
    if (value == muted) return;
    final tracks = _local?.getAudioTracks() ?? const <MediaStreamTrack>[];
    _set(() => muted = value);
    for (final t in tracks) {
      t.enabled = !value;
    }
  }

  void _showOngoing(String id) {
    final system = _system;
    if (system == null) return;
    _systemId = id;
    unawaited(system.ongoing(id, name: peer?.name ?? '', avatarUrl: peer?.avatarUrl));
  }

  void _endSystem() {
    final id = _systemId;
    _systemId = null;
    _systemAnswered = false;
    if (id == null) return;
    _selfEnded.add(id.toLowerCase());
    if (_selfEnded.length > 16) _selfEnded.remove(_selfEnded.first);
    unawaited(_system?.ended(id));
  }

  /// The member answered, declined, ended or muted on the phone's screen.
  void _onSystem(SystemCallAction a) {
    // The app's own ending, reported back: not the member's doing.
    if (a is! SystemMute && _selfEnded.contains(a.id.toLowerCase())) return;
    if (a.id != _systemId) {
      // A call the app doesn't follow yet (rung by the site's push).
      switch (a) {
        case SystemAccept():
          _answeredEarly = a.id.toLowerCase();
          if (_me != null && phase == CallPhase.idle) unawaited(_checkWaiting());
        case SystemDecline():
          if (_isCallId(a.id)) unawaited(_endOnServer(a.id, 'decline'));
        default:
          break;
      }
      return;
    }
    switch (a) {
      case SystemAccept():
        if (phase == CallPhase.incoming) {
          _systemAnswered = true;
          unawaited(accept());
        }
      case SystemDecline():
        if (phase == CallPhase.incoming) {
          _systemId = null;
          decline();
        }
      case SystemEnd():
        _systemId = null;
        if (phase == CallPhase.incoming) {
          decline();
        } else if (phase != CallPhase.idle && phase != CallPhase.ended) {
          hangUp();
        }
      case SystemMute(:final muted):
        _setMuted(muted);
    }
  }

  static final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', caseSensitive: false);
  bool _isCallId(String id) => _uuid.hasMatch(id);

  void toggleSpeaker() {
    _set(() => speaker = !speaker);
    unawaited(_applyRoute());
  }

  /// The sound to the loudspeaker or the earpiece. On Android a call lives
  /// in the phone's Telecom, which owns the route: it is asked through the
  /// call itself (a change made the usual way is undone at once). Elsewhere,
  /// or before the phone knows of the call, WebRTC sets it.
  Future<void> _applyRoute() async {
    final id = _systemId;
    final system = _system;
    if (id != null && system != null && await system.route(id, speaker: speaker)) return;
    try {
      await Helper.setSpeakerphoneOn(speaker);
    } catch (_) {}
  }

  void setMinimized(bool value) => _set(() => minimized = value);

  void dismiss() => _set(() {
    phase = CallPhase.idle;
    peer = null;
    note = null;
    durationAtEnd = null;
  });

  @override
  void dispose() {
    unawaited(_systemActions?.cancel());
    unwatch();
    _teardown();
    _disposed = true;
    super.dispose();
  }
}

/// The signed-in member's calls: a new engine for each member.
final callProvider = ChangeNotifierProvider<CallEngine>((ref) {
  final engine = CallEngine(system: SystemCalls.forPlatform());
  // The site's push for a call while the app is on the screen (Android).
  onPushedCall = engine.pushedCall;
  ref.onDispose(() {
    if (onPushedCall == engine.pushedCall) onPushedCall = null;
  });
  final me = ref.watch(authProvider.select((a) => a.userId));
  if (me != null) engine.watch(me);
  return engine;
});
