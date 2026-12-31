import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient get _db => Supabase.instance.client;

List<Map<String, dynamic>> _rows(dynamic data) => (data as List? ?? const []).whereType<Map<String, dynamic>>().toList();
String? _nameAr(dynamic v) => v is Map ? v['name_ar'] as String? : null;

const teamCardSelect =
    'id, name, logo_path, description, visibility, join_policy, skill_level, preferred_format, city:cities(name_ar), area:areas(name_ar), members:team_members(count)';

/// A team in a list: its crest, name, place, size and how it plays.
class TeamCard {
  TeamCard(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String? ?? '',
      logoPath = j['logo_path'] as String?,
      visibility = j['visibility'] as String? ?? 'public',
      skill = j['skill_level'] as String?,
      format = j['preferred_format'] as String?,
      place = [_nameAr(j['area']), _nameAr(j['city'])].whereType<String>().join('، '),
      members = (_rows(j['members']).firstOrNull?['count'] as num?)?.toInt() ?? 0;

  final String id, name, visibility, place;
  final String? logoPath, skill, format;
  final int members;
}

/// Public teams (the site's /teams search), newest first; one extra row tells whether more follow.
Future<({List<TeamCard> items, bool more})> listTeams(int page, {String? query, String? cityId, String? format, String? skill}) async {
  const size = 18;
  var q = _db.from('teams').select(teamCardSelect).eq('is_archived', false).eq('is_hidden', false).eq('visibility', 'public');
  final name = query?.trim().replaceAll(RegExp(r'[%_\\]'), '') ?? '';
  if (name.isNotEmpty) q = q.ilike('name', '%$name%');
  if (cityId != null) q = q.eq('city_id', cityId);
  if (format != null) q = q.eq('preferred_format', format);
  if (skill != null) q = q.eq('skill_level', skill);
  final data = await q.order('created_at', ascending: false).order('id', ascending: false).range(page * size, page * size + size);
  final rows = _rows(data).map(TeamCard.new).toList();
  return (items: rows.take(size).toList(), more: rows.length > size);
}

/// The member's teams (not archived) and their role in each.
Future<List<({String role, TeamCard team})>> myTeams(String userId) async {
  final data = await _db.from('team_members').select('role, team:teams($teamCardSelect, is_archived)').eq('user_id', userId);
  return [
    for (final r in _rows(data))
      if (r['team'] is Map<String, dynamic> && (r['team'] as Map)['is_archived'] != true)
        (role: r['role'] as String? ?? 'player', team: TeamCard(r['team'] as Map<String, dynamic>)),
  ];
}

class TeamDetail {
  TeamDetail(this.j);

  final Map<String, dynamic> j;
  String get id => j['id'] as String;
  String get name => j['name'] as String? ?? '';
  String? get logoPath => j['logo_path'] as String?;
  String? get description => j['description'] as String?;
  String get visibility => j['visibility'] as String? ?? 'public';
  String get joinPolicy => j['join_policy'] as String? ?? 'request';
  String? get skill => j['skill_level'] as String?;
  String? get format => j['preferred_format'] as String?;
  String? get formation => j['preferred_formation'] as String?;
  String get cityId => j['city_id'] as String? ?? '';
  String? get areaId => j['area_id'] as String?;
  String? get homeVenueId => j['home_venue_id'] as String?;
  String? get homeVenueName => (j['home_venue'] as Map?)?['name'] as String?;
  bool get archived => j['is_archived'] == true;
  bool get hidden => j['is_hidden'] == true;
  String? get hiddenReason => j['hidden_reason'] as String?;
  String get place => [_nameAr(j['area']), _nameAr(j['city'])].whereType<String>().join('، ');
}

class Member {
  Member(Map<String, dynamic> j)
    : userId = j['user_id'] as String,
      role = j['role'] as String? ?? 'player',
      position = j['position'] as String?,
      name = (j['profile'] as Map?)?['display_name'] as String? ?? '?',
      avatar = (j['profile'] as Map?)?['avatar_path'] as String?;

  final String userId, role, name;
  final String? position, avatar;
  bool get manager => role == 'captain' || role == 'manager';
}

class TeamMatch {
  TeamMatch(Map<String, dynamic> j)
    : id = j['id'] as String,
      title = j['title'] as String? ?? '',
      startsAt = j['starts_at'] as String,
      home = j['home_team_id'] as String?,
      away = j['away_team_id'] as String?,
      result = (j['result'] is List ? _rows(j['result']).firstOrNull : j['result'] as Map<String, dynamic>?);

  final String id, title, startsAt;
  final String? home, away;
  final Map<String, dynamic>? result;
}

class Recruitment {
  Recruitment(Map<String, dynamic> j)
    : id = j['id'] as String,
      teamId = j['team_id'] as String?,
      title = j['title'] as String? ?? '',
      description = j['description'] as String?,
      positions = ((j['positions'] as List?) ?? const []).whereType<String>().toList(),
      needed = (j['players_needed'] as num?)?.toInt() ?? 1,
      skill = j['skill_level'] as String?,
      status = j['status'] as String? ?? 'open',
      expiresAt = j['expires_at'] as String;

  final String id, title, status, expiresAt;
  final String? teamId, description, skill;
  final List<String> positions;
  final int needed;

  bool open([DateTime? now]) => status == 'open' && DateTime.parse(expiresAt).isAfter(now ?? DateTime.now());
}

Future<TeamDetail?> getTeam(String id) async {
  final d = await _db.from('teams').select('*, city:cities(id, name_ar), area:areas(name_ar), home_venue:venues(id, name)').eq('id', id).maybeSingle();
  return d == null ? null : TeamDetail(d);
}

const _roleOrder = {'captain': 0, 'manager': 1, 'player': 2};

Future<List<Member>> teamMembers(String id) async {
  final data = await _db
      .from('team_members')
      .select('user_id, role, position, profile:profiles(id, display_name, avatar_path, skill_level)')
      .eq('team_id', id)
      .order('joined_at');
  return _rows(data).map(Member.new).toList()..sort((a, b) => (_roleOrder[a.role] ?? 3).compareTo(_roleOrder[b.role] ?? 3));
}

final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', caseSensitive: false);

/// Whether [s] is an id as the database makes them (a UUID).
bool isUuid(String s) => _uuid.hasMatch(s);

/// Everything the team's page shows.
Future<({TeamDetail? team, List<Member> members, List<TeamMatch> matches, List<Recruitment> recruitment, String? myRequestId, String? conversationId})>
loadTeamPage(String id, String userId) async {
  // The id goes into a filter expression below: only a real id may (never
  // text that could add conditions), as on the site.
  if (!isUuid(id)) {
    return (team: null, members: const <Member>[], matches: const <TeamMatch>[], recruitment: const <Recruitment>[], myRequestId: null, conversationId: null);
  }
  final r = await Future.wait<dynamic>([
    getTeam(id),
    teamMembers(id),
    _db
        .from('matches')
        .select('id, title, starts_at, status, home_team_id, away_team_id, result:match_results(home_score, away_score, status)')
        .or('team_id.eq.$id,home_team_id.eq.$id,away_team_id.eq.$id')
        .order('starts_at', ascending: false)
        .limit(30),
    _db.from('team_recruitment').select().eq('team_id', id).eq('status', 'open').gt('expires_at', DateTime.now().toUtc().toIso8601String()),
    _db.from('team_join_requests').select('id').eq('team_id', id).eq('user_id', userId).eq('status', 'pending').maybeSingle(),
    _db.rpc('entity_conversation_id', params: {'p_kind': 'team', 'p_entity_id': id}).then<Object?>((v) => v, onError: (_) => null),
  ]);
  return (
    team: r[0] as TeamDetail?,
    members: r[1] as List<Member>,
    matches: _rows(r[2]).map(TeamMatch.new).toList(),
    recruitment: _rows(r[3]).map(Recruitment.new).toList(),
    myRequestId: (r[4] as Map?)?['id'] as String?,
    conversationId: r[5] as String?,
  );
}

/// Wins, draws and losses from results the other team confirmed (the site's teamRecord).
({int won, int drawn, int lost, int played}) teamRecord(String teamId, List<TeamMatch> matches) {
  var won = 0, drawn = 0, lost = 0;
  for (final m in matches) {
    final r = m.result;
    if (r == null || r['status'] != 'confirmed' || m.home == null || m.away == null) continue;
    final home = (r['home_score'] as num?)?.toInt() ?? 0;
    final away = (r['away_score'] as num?)?.toInt() ?? 0;
    final mine = m.home == teamId ? home : away;
    final theirs = m.home == teamId ? away : home;
    if (mine > theirs) {
      won++;
    } else if (mine < theirs) {
      lost++;
    } else {
      drawn++;
    }
  }
  return (won: won, drawn: drawn, lost: lost, played: won + drawn + lost);
}

/// What the manage screen adds: requests, invitations, recruitment adverts.
Future<
  ({
    List<({String id, String userId, String? position, String? message, String name, String? avatar})> requests,
    List<({String id, String name, String? personId})> invitations,
    List<Recruitment> recruitment,
  })
>
loadTeamManage(String id) async {
  final r = await Future.wait<dynamic>([
    _db
        .from('team_join_requests')
        .select('id, user_id, position, message, profile:profiles!team_join_requests_user_id_fkey(id, display_name, avatar_path)')
        .eq('team_id', id)
        .eq('status', 'pending')
        .order('created_at'),
    _db.from('team_invitations').select('id, invitee:profiles!team_invitations_invitee_id_fkey(id, display_name)').eq('team_id', id).eq('status', 'pending'),
    _db.from('team_recruitment').select().eq('team_id', id).order('created_at', ascending: false).limit(20),
  ]);
  return (
    requests: [
      for (final x in _rows(r[0]))
        (
          id: x['id'] as String,
          userId: x['user_id'] as String,
          position: x['position'] as String?,
          message: x['message'] as String?,
          name: (x['profile'] as Map?)?['display_name'] as String? ?? '?',
          avatar: (x['profile'] as Map?)?['avatar_path'] as String?,
        ),
    ],
    invitations: [
      for (final x in _rows(r[1]))
        (id: x['id'] as String, name: (x['invitee'] as Map?)?['display_name'] as String? ?? '', personId: (x['invitee'] as Map?)?['id'] as String?),
    ],
    recruitment: _rows(r[2]).map(Recruitment.new).toList(),
  );
}

/// A team's details, as create_team / update_team take them.
class TeamValues {
  TeamValues({
    this.name = '',
    required this.cityId,
    this.areaId,
    this.description = '',
    this.visibility = 'public',
    this.joinPolicy = 'request',
    this.skill,
    this.format,
    this.formation = '',
    this.homeVenueId,
  });

  factory TeamValues.of(TeamDetail t) => TeamValues(
    name: t.name,
    cityId: t.cityId,
    areaId: t.areaId,
    description: t.description ?? '',
    visibility: t.visibility,
    joinPolicy: t.joinPolicy,
    skill: t.skill,
    format: t.format,
    formation: t.formation ?? '',
    homeVenueId: t.homeVenueId,
  );

  String name, cityId, description, visibility, joinPolicy, formation;
  String? areaId, skill, format, homeVenueId;

  /// "2-2-1": two to five lines of one or two digits (the site's check).
  bool get formationValid => formation.trim().isEmpty || RegExp(r'^[0-9]{1,2}(-[0-9]{1,2}){1,4}$').hasMatch(formation.trim());

  Map<String, dynamic> args() => {
    'p_name': name.trim(),
    'p_city_id': cityId,
    'p_area_id': ?areaId,
    if (description.trim().isNotEmpty) 'p_description': description.trim(),
    'p_visibility': visibility,
    'p_join_policy': joinPolicy,
    'p_skill_level': ?skill,
    'p_preferred_format': ?format,
    if (formation.trim().isNotEmpty) 'p_preferred_formation': formation.trim(),
  };
}

/// Every team action, as the site's server actions call them (the database checks each).
abstract final class TeamActions {
  static Future<String> create(TeamValues v) async => await _db.rpc('create_team', params: v.args()) as String;
  static Future<void> update(String id, TeamValues v) => _db.rpc('update_team', params: {'p_team_id': id, ...v.args(), 'p_home_venue_id': ?v.homeVenueId});
  static Future<void> invite(String team, String user) => _db.rpc('invite_to_team', params: {'p_team_id': team, 'p_user_id': user});
  static Future<void> revoke(String invitation) => _db.rpc('revoke_team_invitation', params: {'p_invitation_id': invitation});
  static Future<void> requestJoin(String team, String? position, String message, [String? recruitment]) => _db.rpc(
    'request_to_join_team',
    params: {'p_team_id': team, 'p_position': ?position, if (message.isNotEmpty) 'p_message': message, 'p_recruitment_id': ?recruitment},
  );
  static Future<void> withdraw(String request) => _db.rpc('withdraw_join_request', params: {'p_request_id': request});
  static Future<void> decide(String request, bool approve) => _db.rpc('decide_join_request', params: {'p_request_id': request, 'p_approve': approve});
  static Future<void> setRole(String team, String user, String role) =>
      _db.rpc('set_team_member_role', params: {'p_team_id': team, 'p_user_id': user, 'p_role': role});
  static Future<void> remove(String team, String user) => _db.rpc('remove_team_member', params: {'p_team_id': team, 'p_user_id': user});
  static Future<void> leave(String team) => _db.rpc('leave_team', params: {'p_team_id': team});
  static Future<void> setMyPosition(String team, String position) => _db.rpc('set_my_team_position', params: {'p_team_id': team, 'p_position': position});
  static Future<void> archive(String team) => _db.rpc('archive_team', params: {'p_team_id': team});
  static Future<void> recruit(
    String team, {
    required String title,
    String? description,
    required List<String> positions,
    required int playersNeeded,
    String? skill,
    required int days,
  }) => _db.rpc(
    'create_recruitment',
    params: {
      'p_team_id': team,
      'p_title': title,
      'p_description': ?description,
      'p_positions': positions,
      'p_players_needed': playersNeeded,
      'p_skill_level': ?skill,
      'p_expires_in_days': days,
    },
  );
  static Future<void> closeRecruitment(String id) => _db.rpc('close_recruitment', params: {'p_recruitment_id': id});
}
