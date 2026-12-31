/// The member's voice calls: with one other person (a direct conversation), or
/// in a group (up to 8 at once). The same calls as on the site
/// (components/calls/engine.ts), so a phone and a browser can call each other.
///
/// The sound goes phone to phone (WebRTC; [PeerLink] keeps each connection up
/// through a change of network). The database rings the others, carries the
/// connection set-up, and records how the call ended:
///   one to one   calls, call_signals (0017)
///   in a group   group_calls, group_call_members, group_call_signals (0072);
///                everyone on it is connected to everyone else
/// All of it arrives live through Supabase Realtime, with check-ins every few
/// seconds as a fallback, so a missed live update can't leave a call hanging.
/// A call rings where the app or the site is open, and through the site's push
/// where the app is closed (migration 0054).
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
import 'peer_link.dart';
import 'push.dart' show onPushedCall;
import 'session.dart';
import 'site_api.dart';
import 'system_call.dart';

SupabaseClient get _db => Supabase.instance.client;

enum CallPhase { idle, outgoing, incoming, connecting, active, ended }

/// How a call ended, or why it couldn't start (the site's `calls.note`).
enum CallNote { ended, noAnswer, busy, failed, micDenied, unsupported, blocked, unavailable, rateLimited, full, error }

class CallPeer {
  const CallPeer({required this.id, required this.name, this.avatarUrl});

  final String id, name;
  final String? avatarUrl;
}

/// Someone on a group's call, or being rung for it.
class CallPerson extends CallPeer {
  const CallPerson({required super.id, required super.name, super.avatarUrl, required this.me, required this.joined, required this.muted, this.link});

  /// On the call; otherwise their phone is still ringing.
  final bool me, joined, muted;

  /// This phone's connection to them (null: themselves, or still ringing).
  final LinkState? link;
}

/// The group a call is in, and who is on it.
class CallGroup {
  const CallGroup({required this.conversationId, required this.title, this.photoUrl, this.by, this.people = const []});

  final String conversationId, title;
  final String? photoUrl;

  /// Who started it.
  final String? by;
  final List<CallPerson> people;
}

const _heartbeat = Duration(seconds: 8);
const _incomingCheck = Duration(seconds: 4);
const _ringTimeout = Duration(seconds: 45);
const _incomingTimeout = Duration(seconds: 55);

/// The first connection, with its new attempts (peer_link.dart).
const _connectTimeout = Duration(seconds: 45);

/// Sound lost: how long the two sides keep trying before the call is given up.
const _reconnectGrace = Duration(seconds: 50);

/// While a connection is being made (again), set-up messages are also read this often.
const _catchUpEvery = Duration(milliseconds: 2500);

/// Everyone else left a group's call: a moment for who is only changing networks.
const _aloneFor = Duration(seconds: 4);

/// A group's call without any sound, or without any answer from the site.
const _groupSilence = Duration(seconds: 60);
const _groupOffline = Duration(seconds: 90);
const _talkingEvery = Duration(milliseconds: 600);
const _iceFresh = Duration(seconds: 60);

/// Everyone else on a full group call.
const _mostOthers = 7;

/// Voice bit rates: one call, and one of up to seven at once.
const _kbps = 32, _groupKbps = 24;

/// The one connection of a call with one person.
const _direct = 'direct';
const _subscribeWait = Duration(seconds: 5);
const _noteShown = Duration(milliseconds: 2600);
const _open = {'ringing', 'active'};

/// The database's refusal, as the note shown.
CallNote noteFor(String message) => switch (message) {
  'user_busy' => CallNote.busy,
  'user_blocked' => CallNote.blocked,
  'rate_limited' => CallNote.rateLimited,
  'call_full' => CallNote.full,
  'call_ended' => CallNote.ended,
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

  /// A group's call (then [peer] is null), and the ids of those speaking right now.
  CallGroup? group;
  Set<String> talking = const {};
  // A call starts on the earpiece, as a phone call does; the button moves it to the loudspeaker.
  bool ringing = false, muted = false, speaker = false, reconnecting = false, minimized = false;
  DateTime? connectedAt;
  int? durationAtEnd;
  CallNote? note;

  String? _me, _callId, _role;

  /// Connections by the other side's visit (a group), or the single one.
  final _links = <String, ({PeerLink link, String userId})>{};

  /// Set-up messages that came before their connection here.
  var _early = <Map<String, dynamic>>[];

  /// A group's call: this visit (each time someone joins they get a new one), and its conversation.
  bool _inGroup = false, _joining = false;
  String? _session, _conversation;
  Map<String, dynamic>? _lastState;

  /// When the site last answered a check-in, and since when the call has had no sound.
  DateTime _answeredAt = DateTime.now();
  DateTime? _silentSince;
  Timer? _alone, _refresh;
  MediaStream? _local;
  RealtimeChannel? _watch, _watchGroups, _signals;
  final _seen = <int>{};
  int _lastSignal = 0;
  ({DateTime at, Future<Servers> list})? _ice;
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

  Timer _later(Duration d, void Function() fn) {
    late final Timer t;
    t = Timer(d, () {
      _timers.remove(t);
      fn();
    });
    _timers.add(t);
    return t;
  }

  /// Again and again, until the call ends.
  void _every(Duration d, void Function() fn) => _timers.add(Timer.periodic(d, (_) => fn()));

  void _closeLink(String key) => _links.remove(key)?.link.close();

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
    [..._links.keys].forEach(_closeLink);
    _early = [];
    _inGroup = false;
    _joining = false;
    _session = null;
    _conversation = null;
    _lastState = null;
    _silentSince = null;
    _alone = null;
    _refresh = null;
    group = null;
    talking = const {};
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
    _lastSignal = 0;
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
    final of = group;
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
      group = of == null ? null : CallGroup(conversationId: of.conversationId, title: of.title, photoUrl: of.photoUrl);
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
    if (_inGroup && callId == _callId) return _leaveGroup(callId, reason, session: _session);
    try {
      await _db.rpc('end_call', params: {'p_call_id': callId, 'p_reason': reason});
    } on PostgrestException catch (e) {
      // Refused on the phone's own screen before the app knew what rang: it was a group's.
      if (e.message == 'call_not_found') await _leaveGroup(callId, reason);
    } catch (_) {}
  }

  Future<void> _leaveGroup(String callId, String reason, {String? session}) async {
    // Rung out: the database writes that down as a missed call by itself.
    if (reason == 'timeout') return;
    try {
      await _db.rpc('leave_group_call', params: {'p_call_id': callId, 'p_session': ?session});
    } catch (_) {}
  }

  void _startHeartbeat(Duration every) {
    final gen = _generation;
    final id = _callId;
    _beat?.cancel();
    _answeredAt = DateTime.now();
    _beat = Timer.periodic(every, (_) async {
      if (!_current(gen) || id == null) return;
      if (_inGroup) return unawaited(_checkIn(gen));
      try {
        final status = await _db.rpc('call_heartbeat', params: {'p_call_id': id});
        if (_current(gen)) _onStatus(id, '$status');
      } catch (_) {}
    });
  }

  void _onStatus(String callId, String status) {
    if (callId != _callId || _inGroup) return;
    if (status == 'active') {
      if (_role == 'caller' && phase == CallPhase.outgoing) {
        _connectAsCaller();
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
    if (row['callee_id'] == me && row['status'] == 'ringing' && _free) unawaited(_ring(row));
  }

  /// The screen and the buzz of a call coming in, for as long as calls ring.
  void _startRinging(String callId, {CallPeer? from, CallGroup? inGroup}) {
    final gen = _generation;
    _callId = callId;
    _role = 'callee';
    _set(() {
      phase = CallPhase.incoming;
      peer = from;
      group = inGroup;
      note = null;
      minimized = false;
    });
    // The phone buzzes while it rings.
    _buzz = Timer.periodic(const Duration(milliseconds: 1400), (_) => HapticFeedback.heavyImpact());
    unawaited(HapticFeedback.heavyImpact());
    _later(_incomingTimeout, () {
      if (_current(gen) && phase == CallPhase.incoming) {
        unawaited(_endOnServer(callId, 'timeout'));
        _finish(null);
      }
    });
    _startHeartbeat(_incomingCheck);
  }

  Future<void> _ring(Map<String, dynamic> row) async {
    _teardown();
    final gen = _generation;
    final caller = row['caller_id'] as String;
    _startRinging(
      row['id'] as String,
      from: CallPeer(id: caller, name: ''),
    );
    try {
      final p = await _db.from('profiles').select('display_name, avatar_path').eq('id', caller).maybeSingle();
      if (_current(gen)) {
        _set(() => peer = CallPeer(id: caller, name: p?['display_name'] as String? ?? '', avatarUrl: publicUrl('avatars', p?['avatar_path'] as String?)));
      }
    } catch (_) {}
    await _ringOnPhone(gen);
  }

  /// The name and picture the phone's own call screen shows.
  String get _shownName => group?.title ?? peer?.name ?? '';
  String? get _shownPicture => group == null ? peer?.avatarUrl : group!.photoUrl;

  /// The phone's own ringing screen, where the app isn't on the screen.
  Future<void> _ringOnPhone(int gen) async {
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
      unawaited(system.incoming(callId, name: _shownName, avatarUrl: _shownPicture));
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
      if (!_free) return;
      if (rows.isEmpty) return await _checkWaitingGroup();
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
    unawaited(_watchGroupCalls(me));
  }

  /// Groups' calls, on a channel of their own, once the database has them (0072).
  Future<void> _watchGroupCalls(String me) async {
    try {
      await _db.from('group_call_members').select('call_id').eq('user_id', me).limit(1);
    } catch (_) {
      return;
    }
    if (_disposed || _me != me || _watchGroups != null) return;
    _watchGroups = _db
        .channel('gcalls:$me')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'group_call_members',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: me),
          callback: (p) {
            final id = p.newRecord['call_id'] as String?;
            if (id == null) return;
            if (id == _callId) {
              _refreshSoon(_generation);
            } else if (p.newRecord['status'] == 'ringing' && _free) {
              unawaited(_ringGroup(id));
            }
          },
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
    final groups = _watchGroups;
    _watchGroups = null;
    if (groups != null) unawaited(_db.removeChannel(groups));
    if (_callId != null) {
      unawaited(_endOnServer(_callId, phase == CallPhase.incoming ? 'decline' : 'hangup'));
      _finish(null);
    }
    _me = null;
  }

  /// Listens for the other side's set-up messages, and reads any already sent.
  Future<void> _openSignals(String callId, int gen) async {
    final ready = Completer<void>();
    var channel = _db
        .channel('${_inGroup ? 'gcall' : 'call'}:$callId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: _inGroup ? 'group_call_signals' : 'call_signals',
          filter: _inGroup
              ? PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: _me)
              : PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'call_id', value: callId),
          callback: (p) {
            if (p.newRecord['call_id'] == callId) _onSignal(p.newRecord, gen);
          },
        );
    if (_inGroup) {
      // Who joins, leaves or mutes.
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'group_call_members',
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'call_id', value: callId),
        callback: (_) => _refreshSoon(gen),
      );
    }
    _signals = channel.subscribe((status, _) {
      if (!ready.isCompleted && status != RealtimeSubscribeStatus.closed) ready.complete();
      // Back after a drop: what was missed meanwhile.
      if (status == RealtimeSubscribeStatus.subscribed && _current(gen)) unawaited(_catchUp(callId, gen));
    });
    await ready.future.timeout(_subscribeWait, onTimeout: () {});
    if (!_current(gen)) return;
    await _catchUp(callId, gen);
    if (!_current(gen)) return;
    // A live update can be lost just when a connection needs it most.
    _every(_catchUpEvery, () {
      if (_current(gen) && _links.values.any((e) => e.link.state != LinkState.connected)) unawaited(_catchUp(callId, gen));
    });
  }

  Future<void> _catchUp(String callId, int gen) async {
    final me = _me;
    if (me == null) return;
    // From a little before the last one read: two sent together can arrive in either order.
    final from = _lastSignal > 50 ? _lastSignal - 50 : 0;
    try {
      final rows = _inGroup
          ? await _db.from('group_call_signals').select().eq('call_id', callId).eq('receiver_id', me).gt('id', from).order('id', ascending: true)
          : await _db.from('call_signals').select().eq('call_id', callId).neq('sender_id', me).gt('id', from).order('id', ascending: true);
      if (!_current(gen)) return;
      for (final r in rows) {
        _onSignal(r, gen);
      }
    } catch (_) {}
  }

  static Map<String, dynamic> _payload(Map<String, dynamic> row) => Map<String, dynamic>.from(row['payload'] as Map? ?? const {});

  void _onSignal(Map<String, dynamic> row, int gen) {
    final id = (row['id'] as num?)?.toInt();
    if (!_current(gen) || id == null || row['sender_id'] == _me || !_seen.add(id)) return;
    if (id > _lastSignal) _lastSignal = id;
    // Sent to an earlier visit of this member: that one is over.
    if (_inGroup && row['receiver_session'] != _session) return;
    final entry = _links[row['sender_session'] ?? _direct];
    if (entry != null) return entry.link.signal('${row['kind']}', _payload(row));
    _early.add(row);
    // From someone this phone doesn't know is there yet.
    if (_inGroup) _refreshSoon(gen);
  }

  /// A message to the other side, tried again when the network swallows it.
  Future<void> _deliver(String function, Map<String, dynamic> params, int gen) async {
    for (var i = 1; i <= 3 && _current(gen); i++) {
      try {
        await _db.rpc(function, params: params);
        return;
      } on PostgrestException {
        // Refused by the database (the call ended, …): saying it again changes nothing.
        return;
      } catch (_) {
        await Future<void>.delayed(Duration(milliseconds: 700 * i));
      }
    }
  }

  /// TURN credentials only for a call this member is on (asked of the site, as
  /// on the site); those of the last minute serve again (a group connects to
  /// several people at once).
  Future<Servers> _servers(String callId) {
    final held = _ice;
    if (held != null && DateTime.now().difference(held.at) < _iceFresh) return held.list;
    final list = _iceFor(callId);
    final fresh = _ice = (at: DateTime.now(), list: list);
    list.then((servers) {
      if (servers.isEmpty && _ice == fresh) _ice = null;
    });
    return list;
  }

  Future<Servers> _iceFor(String callId) async {
    final res = await siteApi('/api/app/call-ice', {'call_id': callId}, withSession: true);
    final servers = res.data['servers'];
    return servers is List ? [for (final s in servers) Map<String, dynamic>.from(s as Map)] : const [];
  }

  /// The connection to one other phone, with the microphone attached.
  void _openLink(String key, String userId, {required bool offerer, required Future<void> Function(String kind, Map<String, dynamic> payload) send}) {
    final gen = _generation;
    final callId = _callId;
    if (callId == null) return;
    late final PeerLink link;
    link = PeerLink(
      offerer: offerer,
      stream: _local,
      kbps: _inGroup ? _groupKbps : _kbps,
      servers: () => _servers(callId),
      send: send,
      onState: (state) {
        if (_current(gen) && identical(_links[key]?.link, link)) _onLink(state);
      },
    );
    _links[key] = (link: link, userId: userId);
    final waiting = [
      for (final s in _early)
        if ((s['sender_session'] ?? _direct) == key) s,
    ];
    _early = [
      for (final s in _early)
        if (!waiting.contains(s)) s,
    ];
    if (offerer) link.start();
    for (final s in waiting) {
      link.signal('${s['kind']}', _payload(s));
    }
  }

  void _openDirect({required bool offerer}) {
    final callId = _callId;
    final gen = _generation;
    if (callId == null) return;
    _openLink(
      _direct,
      peer?.id ?? '',
      offerer: offerer,
      send: (kind, payload) => _deliver('send_call_signal', {'p_call_id': callId, 'p_kind': kind, 'p_payload': payload}, gen),
    );
  }

  bool get _anyConnected => _links.values.any((e) => e.link.state == LinkState.connected);

  /// A connection came up, dropped, or is back.
  void _onLink(LinkState state) {
    if (_anyConnected) {
      _silentSince = null;
      _connected();
    } else if (phase == CallPhase.active) {
      final since = _silentSince ??= DateTime.now();
      _set(() => reconnecting = true);
      if (!_inGroup && state == LinkState.reconnecting) {
        final gen = _generation;
        _later(_reconnectGrace, () {
          if (_current(gen) && _silentSince == since) _failed(gen);
        });
      }
    }
    if (_inGroup) _showPeople();
  }

  void _connected() {
    if (phase == CallPhase.active) {
      if (reconnecting) _set(() => reconnecting = false);
      return;
    }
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

  /// The app is on the screen again: a connection that dropped meanwhile
  /// doesn't wait for its next turn.
  void resumed() {
    if (_links.isEmpty) return;
    for (final e in _links.values) {
      e.link.nudge();
    }
    if (_inGroup) unawaited(_checkIn(_generation));
  }

  void _armConnectTimeout(int gen) => _later(_connectTimeout, () {
    if (_current(gen) && phase != CallPhase.active) _failed(gen);
  });

  /// The other person picked up: the caller starts the connection.
  void _connectAsCaller() {
    if (_offered) return;
    _offered = true;
    _set(() {
      phase = CallPhase.connecting;
      ringing = false;
    });
    _armConnectTimeout(_generation);
    _openDirect(offerer: true);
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
    if (_me == null || !_free) return;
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
    // Asked now: they are ready when the other person picks up, and asking rings that person's phone.
    unawaited(_servers(callId));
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
    if (_inGroup) return joinGroup(_conversation);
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
    _openDirect(offerer: false);
    // Listen before picking up, so the caller's first message can't slip past.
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
  }

  // ---------------------------------------------------------------------------
  // In a group (migration 0072)
  // ---------------------------------------------------------------------------

  /// A group's call rings here: whose, and in which group.
  Future<void> _ringGroup(String callId) async {
    final Map<String, dynamic> state;
    try {
      state = Map<String, dynamic>.from(await _db.rpc('group_call_state', params: {'p_call_id': callId}) as Map);
    } catch (_) {
      return;
    }
    if (state['status'] != 'open' || state['mine'] != 'ringing' || !_free || _disposed) return;
    _teardown();
    final gen = _generation;
    _inGroup = true;
    _conversation = state['conversation_id'] as String;
    _lastState = state;
    _startRinging(callId, inGroup: _groupOf(state));
    await _ringOnPhone(gen);
  }

  Future<void> _checkWaitingGroup() async {
    final me = _me;
    if (me == null || !_free) return;
    final rows = await _db.from('group_call_members').select('call_id').eq('user_id', me).eq('status', 'ringing').order('rung_at', ascending: false).limit(1);
    if (rows.isNotEmpty && _free) await _ringGroup(rows.first['call_id'] as String);
  }

  static List<Map<String, dynamic>> _members(Map<String, dynamic> state) => [
    for (final m in state['members'] as List? ?? const []) Map<String, dynamic>.from(m as Map),
  ];

  CallGroup _groupOf(Map<String, dynamic> state) {
    final members = _members(state);
    final links = {for (final e in _links.values) e.userId: e.link.state};
    final starter = members.where((m) => m['user_id'] == state['started_by']).firstOrNull;
    return CallGroup(
      conversationId: state['conversation_id'] as String,
      title: state['title'] as String? ?? '',
      photoUrl: publicUrl('group-photos', state['photo_path'] as String?),
      by: starter?['name'] as String? ?? group?.by,
      people: [
        for (final m in members)
          CallPerson(
            id: m['user_id'] as String,
            name: m['name'] as String? ?? '',
            avatarUrl: publicUrl('avatars', m['avatar_path'] as String?),
            me: m['user_id'] == _me,
            joined: m['status'] == 'joined',
            muted: m['muted'] == true,
            link: m['user_id'] == _me || m['status'] != 'joined' ? null : (links[m['user_id']] ?? LinkState.connecting),
          ),
      ],
    );
  }

  void _showPeople() {
    final state = _lastState;
    if (state != null) _set(() => group = _groupOf(state));
  }

  /// Someone came, went or muted: a moment later, so several at once are asked about once.
  void _refreshSoon(int gen) {
    if (!_current(gen) || _refresh != null) return;
    _refresh = _later(const Duration(milliseconds: 120), () {
      _refresh = null;
      unawaited(_checkIn(gen));
    });
  }

  /// Tells the site this phone is still on the call, and learns who else is.
  Future<void> _checkIn(int gen) async {
    final callId = _callId;
    if (!_current(gen) || callId == null || _joining) return;
    final session = _session;
    Map<String, dynamic>? state;
    try {
      final answer = await _db.rpc(
        'group_call_state',
        params: {
          'p_call_id': callId,
          if (session != null) ...{'p_session': session, 'p_muted': muted},
        },
      );
      state = Map<String, dynamic>.from(answer as Map);
    } on PostgrestException catch (e) {
      // Out of the group: someone removed this member.
      if (_current(gen) && _session == session && e.message == 'call_not_found') return _finish(phase == CallPhase.incoming ? null : CallNote.ended);
    } catch (_) {}
    if (!_current(gen) || _session != session) return;
    if (state == null) {
      if (phase != CallPhase.incoming && !_anyConnected && DateTime.now().difference(_answeredAt) > _groupOffline) _failed(gen);
      return;
    }
    _answeredAt = DateTime.now();
    _onGroupState(state, gen);
  }

  /// The group's call as the site has it now: connections follow who is on it.
  void _onGroupState(Map<String, dynamic> state, int gen) {
    if (!_current(gen) || state['id'] != _callId) return;
    _lastState = state;
    final open = state['status'] == 'open';
    if (phase == CallPhase.incoming) {
      // Answered or declined on another of this member's devices, or it is over.
      if (!open || state['mine'] != 'ringing') return _finish(null);
      return _showPeople();
    }
    final over = connectedAt == null ? CallNote.noAnswer : CallNote.ended;
    if (!open) return _finish(over);
    final session = _session;
    if (session == null || state['session'] != session) {
      // Joined again from another phone, or the site: the call goes on there.
      if (state['mine'] == 'joined') return _finish(null);
      // Without a network for so long that the site took this member off: back on.
      unawaited(_rejoin(gen));
      return;
    }
    final members = _members(state);
    final others = [
      for (final m in members)
        if (m['status'] == 'joined' && m['user_id'] != _me && m['session'] != null) m,
    ];
    final here = {for (final m in others) m['session'] as String};
    [
      for (final key in _links.keys)
        if (!here.contains(key)) key,
    ].forEach(_closeLink);
    final callId = state['id'] as String;
    for (final m in others) {
      final key = m['session'] as String;
      if (_links.containsKey(key) || _links.length >= _mostOthers) continue;
      // One of the two makes the offers; both work out which without asking.
      _openLink(
        key,
        m['user_id'] as String,
        offerer: session.compareTo(key) > 0,
        send: (kind, payload) => _deliver('send_group_call_signal', {
          'p_call_id': callId,
          'p_session': session,
          'p_to': m['user_id'],
          'p_to_session': key,
          'p_kind': kind,
          'p_payload': payload,
        }, gen),
      );
    }
    if (_anyConnected || others.isEmpty) {
      _silentSince = null;
    } else {
      final since = _silentSince ??= DateTime.now();
      if (DateTime.now().difference(since) > _groupSilence) return _failed(gen);
    }
    _set(() {
      if (others.isNotEmpty && phase == CallPhase.outgoing) {
        phase = CallPhase.connecting;
        ringing = false;
      }
      reconnecting = phase == CallPhase.active && others.isNotEmpty && !_anyConnected;
      group = _groupOf(state);
    });
    // Nobody left, and nobody still being rung.
    if (members.length > 1) {
      _alone?.cancel();
      _alone = null;
    } else {
      _alone ??= _later(_aloneFor, () {
        if (!_current(gen)) return;
        unawaited(_endOnServer(_callId, 'hangup'));
        _finish(connectedAt == null ? CallNote.noAnswer : CallNote.ended);
      });
    }
  }

  Future<void> _rejoin(int gen) async {
    if (_joining || _conversation == null) return;
    _joining = true;
    [..._links.keys].forEach(_closeLink);
    Map<String, dynamic>? state;
    var refused = false;
    try {
      state = Map<String, dynamic>.from(await _db.rpc('join_group_call', params: {'p_conversation_id': _conversation, 'p_call_id': ?_callId}) as Map);
    } on PostgrestException {
      refused = true;
    } catch (_) {
      // The network gave out again: the next check-in comes back here.
    }
    if (!_current(gen)) return;
    _joining = false;
    if (state == null && !refused) return;
    // The call may have ended and started afresh meanwhile: that is another one.
    if (state == null || state['id'] != _callId) {
      if (state != null) unawaited(_leaveGroup(state['id'] as String, 'hangup'));
      return _finish(connectedAt == null ? CallNote.failed : CallNote.ended);
    }
    _session = state['session'] as String?;
    _answeredAt = DateTime.now();
    _onGroupState(state, gen);
  }

  /// Starts the group's call, or joins the one it has (answering it included).
  Future<void> joinGroup(String? conversationId, {String title = '', String? photoUrl}) async {
    final answering = phase == CallPhase.incoming && _inGroup;
    if (_me == null || conversationId == null || (!_free && !answering)) return;
    final rung = _callId;
    if (answering) {
      _buzz?.cancel();
      _set(() => phase = CallPhase.connecting);
    } else {
      _teardown();
      _inGroup = true;
      _conversation = conversationId;
      _set(() {
        phase = CallPhase.connecting;
        peer = null;
        group = CallGroup(conversationId: conversationId, title: title, photoUrl: photoUrl);
        note = null;
        minimized = false;
      });
    }
    // From here, not once the microphone is ready: a check-in meanwhile would join a second time.
    _joining = true;
    final gen = _generation;
    if (answering) await _untilInFront();
    if (!_current(gen)) return;
    final stream = await _mic(gen);
    if (!_current(gen)) return;
    if (stream == null) {
      if (answering) unawaited(_endOnServer(rung, 'decline'));
      return _finish(CallNote.micDenied);
    }
    if (answering && rung != null && !_systemAnswered) {
      await _takeOverSystemCall(rung);
      if (!_current(gen)) return;
    }
    _local = stream;
    Map<String, dynamic>? state;
    var why = CallNote.error;
    try {
      state = Map<String, dynamic>.from(
        await _db.rpc('join_group_call', params: {'p_conversation_id': conversationId, if (answering) 'p_call_id': ?rung}) as Map,
      );
    } on PostgrestException catch (e) {
      // The database has no group calls yet (0072), or refused this one.
      why = e.code == 'PGRST202' ? CallNote.unavailable : noteFor(e.message);
    } catch (_) {}
    if (!_current(gen)) {
      if (state != null) unawaited(_leaveGroup(state['id'] as String, 'hangup'));
      return;
    }
    _joining = false;
    if (state == null) return _finish(why);
    final callId = _callId = state['id'] as String;
    _session = state['session'] as String?;
    _role = state['started_by'] == _me ? 'caller' : 'callee';
    // Asking also rings the members' phones.
    unawaited(_servers(callId));
    if (!answering) _showOngoing(callId);
    _startHeartbeat(_heartbeat);
    if (!_members(state).any((m) => m['status'] == 'joined' && m['user_id'] != _me)) {
      _set(() {
        phase = CallPhase.outgoing;
        ringing = true;
      });
    }
    _every(_talkingEvery, () => unawaited(_listen(gen)));
    _onGroupState(state, gen);
    if (_current(gen)) unawaited(_openSignals(callId, gen));
  }

  bool _listening = false;

  /// Whose voice is heard right now (nobody looks while the call is minimized).
  Future<void> _listen(int gen) async {
    if (_listening || minimized || phase != CallPhase.active) return;
    _listening = true;
    final now = <String>{};
    try {
      for (final e in [..._links.values]) {
        if (await e.link.level() > 0.015) now.add(e.userId);
      }
    } finally {
      _listening = false;
    }
    if (_current(gen) && !setEquals(now, talking)) _set(() => talking = now);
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
    // The others see it.
    if (_inGroup) unawaited(_checkIn(_generation));
  }

  void _setMuted(bool value) {
    if (value == muted) return;
    final tracks = _local?.getAudioTracks() ?? const <MediaStreamTrack>[];
    _set(() => muted = value);
    for (final t in tracks) {
      t.enabled = !value;
    }
    if (_inGroup) unawaited(_checkIn(_generation));
  }

  void _showOngoing(String id) {
    final system = _system;
    if (system == null) return;
    _systemId = id;
    unawaited(system.ongoing(id, name: _shownName, avatarUrl: _shownPicture));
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
    group = null;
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
