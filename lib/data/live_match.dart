import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'repository.dart' show dbCode;

/// One goal of a match whose score is being kept (the site's migration 0073).
@immutable
class LiveGoal {
  const LiveGoal({required this.id, required this.side, this.scorerId, this.scorer, this.minute = 0});

  final String id;

  /// home or away.
  final String side;
  final String? scorerId, scorer;

  /// 0 until the database has said it.
  final int minute;

  LiveGoal by(String id, String name) => LiveGoal(id: this.id, side: side, scorerId: id, scorer: name, minute: minute);
}

/// The running score (public.match_live_state), or no object at all while
/// nobody keeps it: a match without one never shows a made-up 0 - 0.
@immutable
class LiveMatch {
  const LiveMatch({required this.home, required this.away, this.goals = const []});

  static LiveMatch? fromJson(dynamic data) {
    if (data is! Map) return null;
    final home = data['home'], away = data['away'];
    if (home is! int || away is! int) return null;
    return LiveMatch(
      home: home,
      away: away,
      goals: [
        for (final g in (data['goals'] as List? ?? const []).whereType<Map>())
          if (g['id'] is String)
            LiveGoal(
              id: g['id'] as String,
              side: g['side'] == 'away' ? 'away' : 'home',
              scorerId: g['scorer_id'] as String?,
              scorer: g['scorer'] as String?,
              minute: g['minute'] is int ? g['minute'] as int : 0,
            ),
      ],
    );
  }

  final int home, away;
  final List<LiveGoal> goals;

  LiveMatch _with(List<LiveGoal> goals) =>
      LiveMatch(goals: goals, home: goals.where((g) => g.side == 'home').length, away: goals.where((g) => g.side == 'away').length);

  /// With a goal added, or (one already there) with who scored it, in its place.
  LiveMatch withGoal(LiveGoal goal) {
    final i = goals.indexWhere((g) => g.id == goal.id);
    if (i < 0) return _with([...goals, goal]);
    final was = goals[i];
    final named = LiveGoal(
      id: was.id,
      side: was.side,
      scorerId: goal.scorerId ?? was.scorerId,
      scorer: goal.scorer ?? was.scorer,
      minute: was.minute > 0 ? was.minute : goal.minute,
    );
    return _with([...goals]..[i] = named);
  }

  LiveMatch without(String id) => _with([
    for (final g in goals)
      if (g.id != id) g,
  ]);
}

/// The score can be kept from half an hour before kick-off until three hours
/// after the end (as the database's match_live_start).
({bool near, bool inPlay, bool canStart}) livePhase({required String startsAt, required String endsAt, required String status, DateTime? now}) {
  final at = now ?? DateTime.now();
  final near = !DateTime.parse(startsAt).subtract(const Duration(minutes: 30)).isAfter(at);
  final inPlay = near && const ['open', 'full', 'confirmed', 'in_progress'].contains(status);
  return (near: near, inPlay: inPlay, canStart: inPlay && DateTime.parse(endsAt).add(const Duration(hours: 3)).isAfter(at));
}

abstract final class LiveMatchApi {
  static SupabaseClient get _db => Supabase.instance.client;

  /// Null while nobody keeps the score, and before the site's update.
  static Future<LiveMatch?> state(String matchId) async {
    try {
      return LiveMatch.fromJson(await _db.rpc('match_live_state', params: {'p_match_id': matchId}));
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') return null;
      rethrow;
    }
  }

  static Future<LiveMatch?> start(String matchId) async => LiveMatch.fromJson(await _db.rpc('match_live_start', params: {'p_match_id': matchId}));

  static Future<LiveMatch?> goal(String matchId, LiveGoal g) async => LiveMatch.fromJson(
    await _db.rpc('match_live_goal', params: {'p_match_id': matchId, 'p_goal_id': g.id, 'p_side': g.side, if (g.scorerId != null) 'p_scorer_id': g.scorerId}),
  );

  static Future<LiveMatch?> undo(String matchId, String goalId) async =>
      LiveMatch.fromJson(await _db.rpc('match_live_undo', params: {'p_match_id': matchId, 'p_goal_id': goalId}));

  static Future<LiveMatch?> finish(String matchId) async => LiveMatch.fromJson(await _db.rpc('match_live_finish', params: {'p_match_id': matchId}));
}

/// The database read the step and said no. Anything else (no network, a busy
/// server, a session being renewed) may pass a moment later.
bool refused(Object e) {
  if (e is! PostgrestException) return false;
  final code = e.code ?? '';
  return !RegExp(r'^(5\d\d|401|429|PGRST00\d|PGRST30[13])$').hasMatch(code);
}

final _random = Random.secure();

/// A random id for a goal, made on the phone: the same goal sent twice counts once.
String newGoalId() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final hex = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

sealed class _Step {
  const _Step();
}

class _Goal extends _Step {
  const _Goal(this.goal);

  final LiveGoal goal;
}

class _Undo extends _Step {
  const _Undo(this.id);

  final String id;
}

/// Keeping the score beside a pitch, where the network comes and goes: each
/// tap shows at once, and is sent in order; what didn't get through is sent
/// again by itself until it does. Goals carry their own ids, so sending one
/// twice changes nothing.
class LiveKeeper extends ChangeNotifier {
  LiveKeeper(
    this.matchId,
    LiveMatch? saved, {
    this.sendGoal = LiveMatchApi.goal,
    this.sendUndo = LiveMatchApi.undo,
    this.retryAfter = const Duration(seconds: 4),
  }) : _saved = saved;

  final String matchId;
  final Future<LiveMatch?> Function(String matchId, LiveGoal goal) sendGoal;
  final Future<LiveMatch?> Function(String matchId, String goalId) sendUndo;
  final Duration retryAfter;

  LiveMatch? _saved;
  final _waiting = <_Step>[];
  bool _sending = false, _closed = false;
  Timer? _retry;

  /// The last refusal (the match is over, for one), as a code; null when none.
  String? error;

  /// The network is down and something waits for it.
  bool offline = false;

  /// Nothing is waiting to be sent.
  bool get settled => _waiting.isEmpty;

  /// What the screen shows: the saved score with every tap not yet sent on it.
  LiveMatch? get live {
    var l = _saved;
    if (l == null) return null;
    for (final s in _waiting) {
      l = switch (s) {
        _Goal(:final goal) => l!.withGoal(goal),
        _Undo(:final id) => l!.without(id),
      };
    }
    return l;
  }

  /// What the database said, newer than what is here.
  void read(LiveMatch? saved) {
    if (saved == null) return;
    _saved = saved;
    _tell();
  }

  LiveGoal add(String side) {
    final goal = LiveGoal(id: newGoalId(), side: side);
    _push(_Goal(goal));
    return goal;
  }

  void name(LiveGoal goal, String playerId, String playerName) => _push(_Goal(goal.by(playerId, playerName)));

  void undo(String goalId) => _push(_Undo(goalId));

  void _push(_Step step) {
    if (_saved == null) return;
    _waiting.add(step);
    error = null;
    _tell();
    unawaited(flush());
  }

  /// Sends what waits, in order. Answers whether all of it got through.
  Future<bool> flush() async {
    if (_sending) return false;
    _retry?.cancel();
    _sending = true;
    try {
      while (_waiting.isNotEmpty && !_closed) {
        final step = _waiting.first;
        try {
          final said = switch (step) {
            _Goal(:final goal) => await sendGoal(matchId, goal),
            _Undo(:final id) => await sendUndo(matchId, id),
          };
          _waiting.remove(step);
          offline = false;
          if (said != null) _saved = said;
        } catch (e) {
          if (!refused(e)) {
            offline = true;
            _tell();
            if (!_closed) _retry = Timer(retryAfter, flush);
            return false;
          }
          // Refused: it won't pass a second time either.
          _waiting.remove(step);
          offline = false;
          error = dbCode(e);
        }
        _tell();
      }
    } finally {
      _sending = false;
    }
    return _waiting.isEmpty;
  }

  void _tell() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _retry?.cancel();
    super.dispose();
  }
}
