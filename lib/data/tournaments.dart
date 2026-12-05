import 'package:supabase_flutter/supabase_flutter.dart';

import 'tournament_logic.dart';

SupabaseClient get _db => Supabase.instance.client;

List<Map<String, dynamic>> _rows(dynamic data) => (data as List? ?? const []).whereType<Map<String, dynamic>>().toList();

/// A date without a time ("2026-12-20") as a moment formatDay shows on that
/// same day in Baghdad, whatever the phone's own time zone.
String dateOnly(String day) => '${day.substring(0, 10)}T12:00:00Z';

const tournamentRowSelect =
    'id, name, status, starts_on, ends_on, format, tournament_format, team_capacity, registration_deadline, city:cities(name_ar), teams:tournament_teams(status)';

/// A tournament in a list.
class TournamentRow {
  TournamentRow(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String? ?? '',
      status = j['status'] as String? ?? '',
      startsOn = j['starts_on'] as String,
      endsOn = j['ends_on'] as String,
      format = j['format'] as String? ?? '',
      structure = j['tournament_format'] as String? ?? 'round_robin',
      capacity = (j['team_capacity'] as num?)?.toInt() ?? 0,
      deadline = j['registration_deadline'] as String,
      city = (j['city'] as Map?)?['name_ar'] as String?,
      approved = _rows(j['teams']).where((x) => x['status'] == 'approved').length,
      pending = _rows(j['teams']).where((x) => x['status'] == 'pending').length;

  final String id, name, status, startsOn, endsOn, format, structure, deadline;
  final String? city;
  final int capacity, approved, pending;
}

/// Current (or past) tournaments open to see (the site's /tournaments).
Future<List<TournamentRow>> listTournaments({required bool past}) async {
  var q = _db.from('tournaments').select(tournamentRowSelect).neq('status', 'draft');
  final data = past
      ? await q.inFilter('status', ['completed', 'cancelled']).order('starts_on', ascending: false).limit(50)
      : await q.inFilter('status', ['registration_open', 'registration_closed', 'in_progress']).order('starts_on').limit(50);
  return _rows(data).map(TournamentRow.new).toList();
}

/// The member's own tournaments, as organizer (the site's /manage/tournaments).
Future<List<TournamentRow>> myTournaments(String userId) async {
  final data = await _db.from('tournaments').select(tournamentRowSelect).eq('organizer_id', userId).order('starts_on', ascending: false);
  return _rows(data).map(TournamentRow.new).toList();
}

class Tournament {
  Tournament(this.j);

  final Map<String, dynamic> j;
  String get id => j['id'] as String;
  String get name => j['name'] as String? ?? '';
  String get status => j['status'] as String? ?? 'draft';
  String? get description => j['description'] as String?;
  String? get eligibility => j['eligibility'] as String?;
  String? get rules => j['rules'] as String?;
  String? get prizes => j['prizes'] as String?;
  String get cityId => j['city_id'] as String? ?? '';
  String? get venueId => j['venue_id'] as String?;
  String get format => j['format'] as String? ?? '5v5';
  String get structure => j['tournament_format'] as String? ?? 'round_robin';
  int _int(String k, int d) => (j[k] as num?)?.toInt() ?? d;
  int get capacity => _int('team_capacity', 8);
  int get groupCount => _int('group_count', 2);
  int get advancePerGroup => _int('advance_per_group', 2);
  int get minTeamSize => _int('min_team_size', 5);
  String get deadline => j['registration_deadline'] as String;
  String get startsOn => j['starts_on'] as String;
  String get endsOn => j['ends_on'] as String;
  num? get entryFee => j['entry_fee'] as num?;
  String get currency => j['currency'] as String? ?? 'IQD';
  PointsRules get points => PointsRules(win: _int('points_win', 3), draw: _int('points_draw', 1), loss: _int('points_loss', 0));
  String get organizerId => j['organizer_id'] as String? ?? '';
  String? get organizerName => (j['organizer'] as Map?)?['display_name'] as String?;
  bool get hidden => j['is_hidden'] == true;
  String? get hiddenReason => j['hidden_reason'] as String?;
  String? get city => (j['city'] as Map?)?['name_ar'] as String?;
  String? get venueName => (j['venue'] as Map?)?['name'] as String?;

  bool registrationOpen([DateTime? now]) => status == 'registration_open' && DateTime.parse(deadline).isAfter(now ?? DateTime.now());
}

class Registration {
  Registration(Map<String, dynamic> j)
    : id = j['id'] as String,
      teamId = j['team_id'] as String,
      status = j['status'] as String? ?? 'pending',
      groupLabel = j['group_label'] as String?,
      createdAt = j['created_at'] as String? ?? '',
      teamName = (j['team'] as Map?)?['name'] as String? ?? '—',
      logo = (j['team'] as Map?)?['logo_path'] as String?;

  final String id, teamId, status, createdAt, teamName;
  final String? groupLabel, logo;
}

class Fixture {
  Fixture(Map<String, dynamic> j)
    : id = j['id'] as String,
      stage = j['stage'] as String? ?? 'group',
      round = (j['round'] as num?)?.toInt() ?? 1,
      matchNumber = (j['match_number'] as num?)?.toInt() ?? 0,
      groupLabel = j['group_label'] as String?,
      home = j['home_team_id'] as String?,
      away = j['away_team_id'] as String?,
      scheduledAt = j['scheduled_at'] as String?,
      locationNote = j['location_note'] as String?,
      status = j['status'] as String? ?? 'scheduled',
      homeScore = (j['home_score'] as num?)?.toInt(),
      awayScore = (j['away_score'] as num?)?.toInt(),
      homePens = (j['home_penalties'] as num?)?.toInt(),
      awayPens = (j['away_penalties'] as num?)?.toInt(),
      isBye = j['is_bye'] == true,
      winner = j['winner_team_id'] as String?,
      resultStatus = j['result_status'] as String? ?? 'none',
      disputeReason = j['dispute_reason'] as String?;

  final String id, stage, status, resultStatus;
  final int round, matchNumber;
  final String? groupLabel, home, away, scheduledAt, locationNote, winner, disputeReason;
  final int? homeScore, awayScore, homePens, awayPens;
  final bool isBye;

  ResultInput get result =>
      ResultInput(home: home, away: away, homeScore: homeScore, awayScore: awayScore, status: status, resultStatus: resultStatus, isBye: isBye);
}

class TournamentPage {
  const TournamentPage({
    required this.tournament,
    required this.teams,
    required this.fixtures,
    required this.announcements,
    required this.managed,
    required this.conversationId,
  });

  final Tournament? tournament;
  final List<Registration> teams;
  final List<Fixture> fixtures;
  final List<({String id, String title, String body, String createdAt})> announcements;

  /// The member's teams they captain or manage.
  final List<({String id, String name})> managed;
  final String? conversationId;
}

/// Everything a tournament's page shows.
Future<TournamentPage> loadTournament(String id, String userId) async {
  final r = await Future.wait<dynamic>([
    _db
        .from('tournaments')
        .select('*, city:cities(id, name_ar), venue:venues(id, name), organizer:profiles!tournaments_organizer_id_fkey(id, display_name)')
        .eq('id', id)
        .maybeSingle(),
    _db.from('tournament_teams').select('*, team:teams(id, name, logo_path)').eq('tournament_id', id).order('created_at'),
    _db.from('tournament_matches').select().eq('tournament_id', id).order('stage').order('round').order('match_number'),
    _db.from('tournament_announcements').select().eq('tournament_id', id).order('created_at', ascending: false).limit(20),
    _db.from('team_members').select('team:teams(id, name, is_archived)').eq('user_id', userId).inFilter('role', ['captain', 'manager']),
    _db.rpc('entity_conversation_id', params: {'p_kind': 'tournament', 'p_entity_id': id}).then<Object?>((v) => v, onError: (_) => null),
  ]);
  return TournamentPage(
    tournament: r[0] == null ? null : Tournament(r[0] as Map<String, dynamic>),
    teams: _rows(r[1]).map(Registration.new).toList(),
    fixtures: _rows(r[2]).map(Fixture.new).toList(),
    announcements: [
      for (final a in _rows(r[3]))
        (id: a['id'] as String, title: a['title'] as String? ?? '', body: a['body'] as String? ?? '', createdAt: a['created_at'] as String),
    ],
    managed: [
      for (final m in _rows(r[4]))
        if (m['team'] is Map && (m['team'] as Map)['is_archived'] != true)
          (id: (m['team'] as Map)['id'] as String, name: (m['team'] as Map)['name'] as String? ?? ''),
    ],
    conversationId: r[5] as String?,
  );
}

/// The fixtures to save, from the approved teams, as the site's
/// generateFixturesAction makes them (registration order is the seeding).
/// Null when there aren't enough teams. For groups and knockout, the first
/// call makes the groups; the second (once every group match is played)
/// makes the knockout from the standings.
({List<FixtureSpec> fixtures, Map<String, String>? groups})? fixturesToGenerate(Tournament t, List<Registration> teams, List<Fixture> existing) {
  final approved = teams.where((x) => x.status == 'approved').toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  final seeded = approved.map((x) => x.teamId).toList();
  if (seeded.length < 2) return null;
  try {
    if (t.structure == 'round_robin') {
      return (fixtures: groupStage({for (final id in seeded) id: 'A'}), groups: null);
    }
    if (t.structure == 'single_elimination') {
      return (fixtures: singleElimination(seeded), groups: null);
    }
    if (existing.isEmpty) {
      final groups = assignGroups(seeded, t.groupCount);
      return (fixtures: groupStage(groups), groups: groups);
    }
    final assigned = {
      for (final x in approved)
        if (x.groupLabel != null) x.teamId: x.groupLabel!,
    };
    final labels = assigned.values.toSet().toList()..sort();
    final byGroup = {
      for (final label in labels)
        label: computeStandings(
          seeded.where((id) => assigned[id] == label).toList(),
          existing.where((m) => m.stage == 'group' && m.groupLabel == label).map((m) => m.result).toList(),
          rules: t.points,
          order: seeded,
        ),
    };
    return (fixtures: knockoutFromGroups(byGroup, t.advancePerGroup), groups: null);
  } on ArgumentError {
    return null;
  }
}

/// A tournament's settings, as upsert_tournament takes them.
class TournamentValues {
  TournamentValues({
    this.name = '',
    required this.cityId,
    this.venueId,
    this.format = '5v5',
    this.structure = 'round_robin',
    this.capacity = 8,
    this.groupCount = 2,
    this.advancePerGroup = 2,
    this.minTeamSize = 5,
    required this.deadlineDay,
    this.deadlineTime = '23:00',
    required this.startsOn,
    required this.endsOn,
    this.entryFee,
    this.description = '',
    this.eligibility = '',
    this.rules = '',
    this.prizes = '',
    this.pointsWin = 3,
    this.pointsDraw = 1,
    this.pointsLoss = 0,
  });

  String name, cityId, format, structure, deadlineDay, deadlineTime, startsOn, endsOn, description, eligibility, rules, prizes;
  String? venueId;
  int capacity, groupCount, advancePerGroup, minTeamSize, pointsWin, pointsDraw, pointsLoss;
  int? entryFee;

  bool get valid => name.trim().length >= 3 && cityId.isNotEmpty && endsOn.compareTo(startsOn) >= 0;

  String? _blank(String s) => s.trim().isEmpty ? null : s.trim();

  Map<String, dynamic> args(String? id) => {
    'p_tournament_id': id,
    'p_name': name.trim(),
    'p_city_id': cityId,
    'p_format': format,
    'p_tournament_format': structure,
    'p_team_capacity': capacity,
    'p_registration_deadline_local': '$deadlineDay $deadlineTime',
    'p_starts_on': startsOn,
    'p_ends_on': endsOn,
    'p_description': ?_blank(description),
    'p_venue_id': ?venueId,
    'p_group_count': structure == 'groups_knockout' ? groupCount : 1,
    'p_advance_per_group': advancePerGroup,
    'p_min_team_size': minTeamSize,
    'p_entry_fee': ?entryFee,
    'p_eligibility': ?_blank(eligibility),
    'p_rules': ?_blank(rules),
    'p_prizes': ?_blank(prizes),
    'p_points_win': pointsWin,
    'p_points_draw': pointsDraw,
    'p_points_loss': pointsLoss,
  };
}

/// Every tournament action, as the site's server actions call them (the database checks each).
abstract final class TournamentActions {
  static Future<Object?> upsert(String? id, TournamentValues v) => _db.rpc('upsert_tournament', params: v.args(id));
  static Future<void> status(String id, String status) => _db.rpc('set_tournament_status', params: {'p_tournament_id': id, 'p_status': status});
  static Future<Object?> register(String id, String team) => _db.rpc('register_tournament_team', params: {'p_tournament_id': id, 'p_team_id': team});
  static Future<void> withdraw(String id, String team) => _db.rpc('withdraw_tournament_team', params: {'p_tournament_id': id, 'p_team_id': team});
  static Future<void> decide(String registration, bool approve) =>
      _db.rpc('decide_tournament_registration', params: {'p_registration_id': registration, 'p_approve': approve});
  static Future<void> schedule(String match, String? when, String note) =>
      _db.rpc('set_tournament_fixture_schedule', params: {'p_match_id': match, 'p_scheduled_local': when, if (note.isNotEmpty) 'p_location_note': note});
  static Future<void> result(String match, int home, int away, [int? hp, int? ap]) => _db.rpc(
    'record_tournament_result',
    params: {'p_match_id': match, 'p_home_score': home, 'p_away_score': away, 'p_home_penalties': ?hp, 'p_away_penalties': ?ap},
  );
  static Future<void> confirm(String match) => _db.rpc('confirm_tournament_result', params: {'p_match_id': match});
  static Future<void> dispute(String match, String reason) => _db.rpc('dispute_tournament_result', params: {'p_match_id': match, 'p_reason': reason});
  static Future<void> announce(String id, String title, String body) =>
      _db.rpc('post_tournament_announcement', params: {'p_tournament_id': id, 'p_title': title, 'p_body': body});

  /// Saves the generated fixtures (only the organizer, once; the database checks).
  static Future<void> saveFixtures(String id, ({List<FixtureSpec> fixtures, Map<String, String>? groups}) g) => _db.rpc(
    'save_tournament_fixtures',
    params: {
      'p_tournament_id': id,
      'p_fixtures': [for (final f in g.fixtures) f.toJson()],
      'p_groups': ?g.groups,
    },
  );
}
