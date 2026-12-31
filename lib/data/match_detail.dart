import 'package:supabase_flutter/supabase_flutter.dart';

import 'live_match.dart';
import 'models.dart' show isOver, matchPhase;

SupabaseClient get _db => Supabase.instance.client;

num _num(dynamic v) => v is num ? v : num.tryParse('$v') ?? 0;
Map<String, dynamic>? _map(dynamic v) => v is Map<String, dynamic> ? v : null;
String? _nameAr(dynamic v) => _map(v)?['name_ar'] as String?;

/// A person as the page shows them.
class Person {
  const Person({required this.id, required this.name, this.avatarPath});

  factory Person.fromJson(Map<String, dynamic>? j, [String? fallbackId]) =>
      Person(id: j?['id'] as String? ?? fallbackId ?? '', name: j?['display_name'] as String? ?? '', avatarPath: j?['avatar_path'] as String?);

  final String id, name;
  final String? avatarPath;
}

class MatchResult {
  const MatchResult({required this.home, required this.away, required this.status, this.reportedSide, this.disputeReason});

  final int home, away;

  /// reported, confirmed or disputed.
  final String status;
  final String? reportedSide, disputeReason;
}

/// A match with everything its page shows (the site's getMatch).
class MatchDetail {
  MatchDetail(this.j);

  final Map<String, dynamic> j;

  String get id => j['id'] as String;
  String get title => j['title'] as String? ?? '';
  String? get description => j['description'] as String?;
  String? get rules => j['rules'] as String?;
  String get status => j['status'] as String? ?? '';
  String get startsAt => j['starts_at'] as String;
  String get endsAt => j['ends_at'] as String? ?? startsAt;
  String get format => j['format'] as String? ?? '';
  String get matchType => j['match_type'] as String? ?? '';
  String? get skillLevel => j['skill_level'] as String?;
  String get joinPolicy => j['join_policy'] as String? ?? 'open';
  String get visibility => j['visibility'] as String? ?? 'public';
  int get totalPlayers => _num(j['total_players']).toInt();
  int get reservedSpots => _num(j['reserved_spots']).toInt();
  int get confirmedCount => _num(j['confirmed_count']).toInt();
  num get pricePerPlayer => _num(j['price_per_player']);
  num? get totalCost => j['total_cost'] == null ? null : _num(j['total_cost']);
  int? get payingPlayers => j['paying_players'] == null ? null : _num(j['paying_players']).toInt();
  bool get costIsEstimate => j['cost_is_estimate'] == true;
  String get paymentCollector => j['payment_collector'] as String? ?? 'organizer';
  String? get paymentNotes => j['payment_notes'] as String?;
  String get currency => j['currency'] as String? ?? 'IQD';
  int get leaveDeadlineHours => _num(j['leave_deadline_hours']).toInt();
  String get bookingStatus => j['booking_status'] as String? ?? 'none';
  Map<String, int> get positionsNeeded => {for (final e in (_map(j['positions_needed']) ?? const {}).entries) e.key: _num(e.value).toInt()};
  String? get locationNote => j['location_note'] as String?;
  String? get cancelledReason => j['cancelled_reason'] as String?;
  bool get isHidden => j['is_hidden'] == true;
  String? get hiddenReason => j['hidden_reason'] as String?;
  String get organizerId => j['organizer_id'] as String? ?? '';
  String? get venueId => j['venue_id'] as String?;
  String? get homeTeamId => j['home_team_id'] as String?;
  String? get awayTeamId => j['away_team_id'] as String?;
  String? get city => _nameAr(j['city']);
  String? get area => _nameAr(j['area']);
  String? get venueName => _map(j['venue'])?['name'] as String?;
  String? get venueAddress => _map(j['venue'])?['address'] as String?;
  String? get fieldName => _map(j['field'])?['name'] as String?;
  String? get teamName => _map(j['team'])?['name'] as String?;
  String? get homeTeamName => _map(j['home_team'])?['name'] as String?;
  String? get awayTeamName => _map(j['away_team'])?['name'] as String?;
  Person? get organizer => _map(j['organizer']) == null ? null : Person.fromJson(_map(j['organizer']));

  ({double lat, double lng})? get point {
    final v = _map(j['venue']);
    if (v == null || v['latitude'] == null || v['longitude'] == null) return null;
    return (lat: _num(v['latitude']).toDouble(), lng: _num(v['longitude']).toDouble());
  }

  MatchResult? get result {
    final raw = j['result'];
    final r = raw is List ? (raw.isEmpty ? null : _map(raw.first)) : _map(raw);
    if (r == null) return null;
    return MatchResult(
      home: _num(r['home_score']).toInt(),
      away: _num(r['away_score']).toInt(),
      status: r['status'] as String? ?? 'reported',
      reportedSide: r['reported_side'] as String?,
      disputeReason: r['dispute_reason'] as String?,
    );
  }

  int get openSlots => (totalPlayers - reservedSpots - confirmedCount).clamp(0, 1 << 30);
  bool get joinableStatus => status == 'open' || status == 'full' || status == 'confirmed';
  bool get active => status != 'completed' && status != 'cancelled';
  bool started([DateTime? now]) => !DateTime.parse(startsAt).isAfter(now ?? DateTime.now());

  /// Played out: marked completed, or its time has passed (nobody may have
  /// marked it yet). A cancelled match, or a draft, never is.
  bool over([DateTime? now]) => isOver(status, endsAt, now);
  String phase([DateTime? now]) => matchPhase(status, startsAt, endsAt, now);

  /// After this, leaving counts as a late withdrawal.
  DateTime get leaveDeadline => DateTime.parse(startsAt).subtract(Duration(hours: leaveDeadlineHours));
  int get minutes => DateTime.parse(endsAt).difference(DateTime.parse(startsAt)).inMinutes;
}

class RosterRow {
  RosterRow(Map<String, dynamic> j)
    : id = j['id'] as String,
      userId = j['user_id'] as String,
      status = j['status'] as String? ?? '',
      position = j['position'] as String?,
      teamSide = j['team_side'] as String?,
      attendance = j['attendance'] as String?,
      paymentStatus = j['payment_status'] as String? ?? 'unpaid',
      promoted = j['promoted_from_waitlist'] == true,
      person = Person.fromJson(_map(j['profile']), j['user_id'] as String);

  final String id, userId, status, paymentStatus;
  final String? position, teamSide, attendance;
  final bool promoted;
  final Person person;
}

class MatchEvent {
  const MatchEvent({required this.userId, required this.type, required this.name});

  final String userId, type, name;
}

class MatchPage {
  const MatchPage({
    required this.match,
    required this.isOrganizer,
    required this.mySide,
    required this.roster,
    required this.waitlist,
    required this.invitations,
    required this.events,
    required this.myParticipant,
    required this.waitlistPosition,
    required this.invitationId,
    required this.conversationId,
    this.rated = const {},
    this.runsVenue = false,
    this.live,
  });

  final MatchDetail match;
  final bool isOrganizer;
  final String? mySide;
  final List<RosterRow> roster;
  final List<({String id, Person person})> waitlist;
  final List<({String id, Person person})> invitations;
  final List<MatchEvent> events;
  final ({String id, String status, String? position})? myParticipant;
  final int? waitlistPosition;
  final String? invitationId, conversationId;

  /// Whom this member has rated after it (the venue by its own id).
  final Set<String> rated;

  /// On the venue's staff: they don't rate it.
  final bool runsVenue;

  /// The score as it is played, while someone keeps it (migration 0073).
  final LiveMatch? live;
}

const _detail =
    '*, city:cities(id, timezone, name_ar), area:areas(name_ar), venue:venues(id, name, address, latitude, longitude), field:venue_fields(id, name), organizer:profiles!matches_organizer_id_fkey(id, display_name, avatar_path), team:teams!matches_team_id_fkey(id, name), home_team:teams!matches_home_team_id_fkey(id, name), away_team:teams!matches_away_team_id_fkey(id, name), result:match_results(*)';

List<Map<String, dynamic>> _rows(dynamic data) => (data as List? ?? const []).whereType<Map<String, dynamic>>().toList();

/// Everything the match page needs, as the member is allowed to see it (the database's rules decide).
Future<MatchPage?> loadMatchPage(String id, String userId) async {
  final data = await _db.from('matches').select(_detail).eq('id', id).maybeSingle();
  if (data == null) return null;
  final m = MatchDetail(data);

  // Organizer: the creator or, for team matches, a manager of either team
  // (only for what to show: the database checks every action again).
  var isOrganizer = userId == m.organizerId;
  String? mySide;
  if (m.matchType == 'team_vs_team') {
    final teams = [m.homeTeamId, m.awayTeamId].whereType<String>().toList();
    if (teams.isNotEmpty) {
      final ms = await _db.from('team_members').select('team_id, role').eq('user_id', userId).inFilter('team_id', teams);
      for (final r in _rows(ms)) {
        if (r['role'] != 'player') {
          isOrganizer = true;
          mySide = r['team_id'] == m.homeTeamId ? 'home' : 'away';
        }
      }
    }
  }

  Future<dynamic> none() async => const [];
  final r = await Future.wait<dynamic>([
    _db
        .from('match_participants')
        .select('*, profile:profiles!match_participants_user_id_fkey(id, display_name, avatar_path, skill_level)')
        .eq('match_id', id)
        .inFilter('status', ['confirmed', 'pending'])
        .order('joined_at'),
    isOrganizer
        ? _db
              .from('match_waitlist')
              .select('id, user_id, profile:profiles!match_waitlist_user_id_fkey(display_name, avatar_path)')
              .eq('match_id', id)
              .eq('status', 'waiting')
              .order('seq')
        : none(),
    isOrganizer
        ? _db
              .from('match_invitations')
              .select('id, invitee:profiles!match_invitations_invitee_id_fkey(id, display_name, avatar_path)')
              .eq('match_id', id)
              .eq('status', 'pending')
        : none(),
    _db.from('match_events').select('user_id, event_type, profile:profiles!match_events_user_id_fkey(id, display_name)').eq('match_id', id),
    _db.from('match_participants').select('id, status, position').eq('match_id', id).eq('user_id', userId).inFilter('status', [
      'confirmed',
      'pending',
    ]).maybeSingle(),
    _db.from('match_waitlist').select('id, seq').eq('match_id', id).eq('user_id', userId).eq('status', 'waiting').maybeSingle(),
    _db.from('match_invitations').select('id').eq('match_id', id).eq('invitee_id', userId).eq('status', 'pending').maybeSingle(),
    _db.rpc('entity_conversation_id', params: {'p_kind': 'match', 'p_entity_id': id}),
    _db.from('reviews').select('subject_user_id, venue_id').eq('match_id', id).eq('reviewer_id', userId),
    m.venueId == null ? none() : _db.from('venue_staff').select('venue_id').eq('venue_id', m.venueId!).eq('user_id', userId),
    // Not worth the page: without it, there is simply no running score.
    livePhase(startsAt: m.startsAt, endsAt: m.endsAt, status: m.status).near
        ? LiveMatchApi.state(id).then<LiveMatch?>((l) => l, onError: (_) => null)
        : Future<LiveMatch?>.value(),
  ]);

  int? waitlistPosition;
  final w = _map(r[5]);
  if (w != null) {
    waitlistPosition = await _db.from('match_waitlist').count(CountOption.exact).eq('match_id', id).eq('status', 'waiting').lte('seq', w['seq'] as Object);
  }
  final p = _map(r[4]);

  return MatchPage(
    match: m,
    isOrganizer: isOrganizer,
    mySide: mySide,
    roster: _rows(r[0]).map(RosterRow.new).toList(),
    waitlist: [for (final x in _rows(r[1])) (id: x['id'] as String, person: Person.fromJson(_map(x['profile']), x['user_id'] as String))],
    invitations: [for (final x in _rows(r[2])) (id: x['id'] as String, person: Person.fromJson(_map(x['invitee'])))],
    events: [
      for (final e in _rows(r[3]))
        MatchEvent(userId: e['user_id'] as String, type: e['event_type'] as String? ?? '', name: _map(e['profile'])?['display_name'] as String? ?? '?'),
    ],
    myParticipant: p == null ? null : (id: p['id'] as String, status: p['status'] as String, position: p['position'] as String?),
    waitlistPosition: waitlistPosition,
    invitationId: _map(r[6])?['id'] as String?,
    conversationId: r[7] as String?,
    rated: {for (final x in _rows(r[8])) ?(x['subject_user_id'] ?? x['venue_id']) as String?},
    runsVenue: _rows(r[9]).isNotEmpty,
    live: r[10] as LiveMatch?,
  );
}

/// Goals per player, the most first.
List<({String id, String name, int goals})> scorers(List<MatchEvent> events) {
  final by = <String, ({String id, String name, int goals})>{};
  for (final e in events.where((e) => e.type == 'goal')) {
    final was = by[e.userId];
    by[e.userId] = (id: e.userId, name: e.name, goals: (was?.goals ?? 0) + 1);
  }
  return by.values.toList()..sort((a, b) => b.goals.compareTo(a.goals));
}

/// Every action on the page, as the site's server actions call them (the database checks each).
abstract final class MatchActions {
  static Future<dynamic> join(String id, String? position, {required bool waitlist}) =>
      _db.rpc('join_match', params: {'p_match_id': id, 'p_position': ?position, 'p_waitlist_if_full': waitlist});
  static Future<dynamic> leave(String id) => _db.rpc('leave_match', params: {'p_match_id': id});
  static Future<dynamic> position(String id, String position) => _db.rpc('update_my_match_position', params: {'p_match_id': id, 'p_position': position});

  /// publish_match, confirm_match, start_match, complete_match or cancel_match.
  static Future<dynamic> lifecycle(String id, String op, [String? reason]) =>
      _db.rpc(op, params: {'p_match_id': id, if (op == 'cancel_match' && reason != null && reason.isNotEmpty) 'p_reason': reason});
  static Future<dynamic> decide(String participantId, bool approve) =>
      _db.rpc('decide_match_participant', params: {'p_participant_id': participantId, 'p_approve': approve});
  static Future<dynamic> invite(String id, String userId) => _db.rpc('invite_to_match', params: {'p_match_id': id, 'p_user_id': userId});
  static Future<dynamic> revoke(String invitationId) => _db.rpc('revoke_match_invitation', params: {'p_invitation_id': invitationId});
  static Future<dynamic> answerInvite(String invitationId, bool accept, String? position) =>
      _db.rpc('respond_match_invitation', params: {'p_invitation_id': invitationId, 'p_accept': accept, 'p_position': ?position});
  static Future<dynamic> reportResult(String id, int home, int away) =>
      _db.rpc('report_match_result', params: {'p_match_id': id, 'p_home_score': home, 'p_away_score': away});

  /// A player's rating after the match (the site's submitPlayerReviewAction): [stars] by part.
  static Future<dynamic> ratePlayer(String id, String userId, Map<String, int> stars, String comment) => _db.rpc(
    'submit_player_review',
    params: {'p_match_id': id, 'p_subject_user_id': userId, for (final e in stars.entries) 'p_${e.key}': e.value, if (comment.isNotEmpty) 'p_comment': comment},
  );

  /// A venue's, after a match there or a booking.
  static Future<dynamic> rateVenue(String venueId, int stars, {String? matchId, String? bookingId, String comment = ''}) => _db.rpc(
    'submit_venue_review',
    params: {'p_venue_id': venueId, 'p_rating': stars, 'p_match_id': ?matchId, 'p_booking_id': ?bookingId, if (comment.isNotEmpty) 'p_comment': comment},
  );
  static Future<dynamic> respondResult(String id, bool confirm, [String? reason]) =>
      _db.rpc('respond_match_result', params: {'p_match_id': id, 'p_confirm': confirm, if (reason != null && reason.isNotEmpty) 'p_reason': reason});
}

/// Members to invite, by name (the site's organizer search): active, not already in or invited.
/// A player to invite, by their exact username (the site's find_member: no
/// listing of members by part of a name). Empty when none, or already in.
Future<List<Person>> searchInvitees(String query, Set<String> exclude) async {
  final name = query.trim().replaceFirst(RegExp(r'^@+'), '');
  if (name.isEmpty) return const [];
  final data = await _db.rpc('find_member', params: {'p_username': name});
  return _rows(data).map(Person.fromJson).where((p) => p.id.isNotEmpty && !exclude.contains(p.id)).toList();
}
