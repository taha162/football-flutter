import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/site_api.dart';
import 'models.dart';

SupabaseClient get _db => Supabase.instance.client;

String? _storageBase;

/// Public pictures (avatars, venue covers): the same addresses as on the site.
String? publicUrl(String bucket, String? path) {
  if (path == null || path.isEmpty) return null;
  _storageBase ??= '${_db.rest.url.replaceFirst(RegExp(r'/rest/v1/?$'), '')}/storage/v1/object/public';
  return '$_storageBase/$bucket/$path';
}

List<Map<String, dynamic>> _rows(dynamic data) => (data as List? ?? const []).whereType<Map<String, dynamic>>().toList();

/// The member's own coming matches: the ones they joined (confirmed, not a
/// request still waiting) and the ones they organize, soonest first.
Future<List<MatchCard>> myUpcomingMatches(String userId) async {
  final since = DateTime.now().toUtc().subtract(const Duration(hours: 2));
  final results = await Future.wait<dynamic>([
    _db.from('match_participants').select('match:matches($matchCardSelect)').eq('user_id', userId).eq('status', 'confirmed').limit(50),
    _db.from('matches').select(matchCardSelect).eq('organizer_id', userId).gte('starts_at', since.toIso8601String()).limit(50),
  ]);
  final byId = <String, MatchCard>{};
  for (final m in [
    ..._rows(results[0]).map((r) => r['match']).whereType<Map<String, dynamic>>().map(MatchCard.fromJson),
    ..._rows(results[1]).map(MatchCard.fromJson),
  ]) {
    if (DateTime.parse(m.startsAt).isAfter(since) && m.status != 'cancelled') byId[m.id] = m;
  }
  final list = byId.values.toList()..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  return list.take(10).toList();
}

/// Matches for the member (the site's dashboard suggestions): their city, the best fit first.
Future<List<MatchCard>> suggestedMatches(String? cityId, {int limit = 8}) async {
  final data = await _db
      // The soonest first, as in the matches list.
      .rpc('search_matches', params: {'p_sort': 'time', 'p_include_full': false, 'p_limit': limit, 'p_offset': 0, 'p_city_id': ?cityId})
      .select(matchCardSelect);
  return _rows(data).map(MatchCard.fromJson).toList();
}

/// Upcoming matches the member may see (the site's search_matches; its rules apply).
Future<({List<MatchCard> items, bool more})> searchMatches(int page, {String? query, String? cityId}) async {
  const size = 20;
  final data = await _db
      .rpc(
        'search_matches',
        params: {
          'p_sort': 'time',
          'p_include_full': true,
          'p_limit': size + 1,
          'p_offset': page * size,
          if (query != null && query.trim().isNotEmpty) 'p_query': query.trim(),
          'p_city_id': ?cityId,
        },
      )
      .select(matchCardSelect);
  final rows = _rows(data).map(MatchCard.fromJson).toList();
  return (items: rows.take(size).toList(), more: rows.length > size);
}

/// The first players of each match, to show their faces on its card.
Future<Map<String, List<Face>>> matchFaces(List<String> matchIds, {int perMatch = 5}) async {
  final ids = matchIds.toSet().take(24).toList();
  final faces = <String, List<Face>>{};
  if (ids.isEmpty) return faces;
  final data = await _db
      .from('match_participants')
      .select('match_id, profile:profiles!match_participants_user_id_fkey(id, display_name, avatar_path)')
      .inFilter('match_id', ids)
      .eq('status', 'confirmed')
      .order('joined_at')
      .limit(ids.length * 30);
  for (final row in _rows(data)) {
    final p = row['profile'];
    final list = faces.putIfAbsent(row['match_id'] as String, () => []);
    if (p is Map && list.length < perMatch) {
      list.add(Face(id: p['id'] as String, name: p['display_name'] as String? ?? '', avatarPath: p['avatar_path'] as String?));
    }
  }
  return faces;
}

const _venueCard =
    'id, name, cover_image_path, booking_mode, verification_status, city:cities(name_ar), area:areas(name_ar), fields:venue_fields(price_per_hour, is_active)';

/// Everything the home screen shows, in one go (the site's dashboard).
Future<HomeData> loadHome(String userId, String? cityId) async {
  var venuesQuery = _db.from('venues').select(_venueCard).eq('is_hidden', false);
  if (cityId != null) venuesQuery = venuesQuery.eq('city_id', cityId);
  final results = await Future.wait<dynamic>([
    myUpcomingMatches(userId),
    suggestedMatches(cityId),
    _db.from('match_invitations').select('id, match:matches(id, title, starts_at)').eq('invitee_id', userId).eq('status', 'pending'),
    _db.from('team_invitations').select('id, team:teams(id, name)').eq('invitee_id', userId).eq('status', 'pending'),
    _db.from('venue_staff').select('venue_id').eq('user_id', userId),
    // The most booked first (…0056); before that update, verified first.
    venuesQuery
        .order('bookings_count', ascending: false)
        .order('name')
        .limit(8)
        .catchError(
          (Object _) =>
              (cityId == null
                      ? _db.from('venues').select(_venueCard).eq('is_hidden', false)
                      : _db.from('venues').select(_venueCard).eq('is_hidden', false).eq('city_id', cityId))
                  .order('verification_status', ascending: false)
                  .order('name')
                  .limit(8),
        ),
    _db
        .from('match_participants')
        .select('id, match:matches!inner(status)')
        .eq('user_id', userId)
        .eq('status', 'confirmed')
        .eq('match.status', 'completed')
        .count(CountOption.exact),
    _db.from('friendships').count(CountOption.exact).eq('status', 'accepted').or('user_a.eq.$userId,user_b.eq.$userId'),
    _db.from('team_members').count(CountOption.exact).eq('user_id', userId),
    // The admins' banners (…0058); none before that update.
    _db
        .from('home_banners')
        .select('id, image_path, link')
        .eq('is_active', true)
        .order('position')
        .order('created_at')
        .limit(10)
        .catchError((Object _) => <Map<String, dynamic>>[]),
  ]);
  final upcoming = results[0] as List<MatchCard>;
  final mine = upcoming.map((m) => m.id).toSet();
  final suggested = (results[1] as List<MatchCard>).where((m) => !mine.contains(m.id)).take(6).toList();
  final faces = await matchFaces([...upcoming.take(6), ...suggested].map((m) => m.id).toList());

  var pendingBookings = 0;
  final venueIds = _rows(results[4]).map((r) => r['venue_id'] as String).toList();
  if (venueIds.isNotEmpty) {
    pendingBookings = await _db.from('bookings').count(CountOption.exact).eq('status', 'requested').inFilter('venue_id', venueIds);
  }

  final invitations = <Invitation>[
    for (final i in _rows(results[2]))
      if (i['match'] is Map)
        Invitation(
          id: i['id'] as String,
          isMatch: true,
          targetId: i['match']['id'] as String,
          title: i['match']['title'] as String? ?? '',
          startsAt: i['match']['starts_at'] as String?,
        ),
    for (final i in _rows(results[3]))
      if (i['team'] is Map) Invitation(id: i['id'] as String, isMatch: false, targetId: i['team']['id'] as String, title: i['team']['name'] as String? ?? ''),
  ];

  return HomeData(
    upcoming: upcoming,
    suggested: suggested,
    faces: faces,
    invitations: invitations,
    pendingBookings: pendingBookings,
    venues: _rows(results[5]).map(VenueCard.fromJson).toList(),
    played: (results[6] as PostgrestResponse).count,
    friends: results[7] as int,
    teams: results[8] as int,
    banners: _rows(results[9]).map(HomeBanner.fromJson).toList(),
  );
}

/// Accepting or declining an invitation (the site's respond_*_invitation).
Future<void> answerInvitation(Invitation inv, bool accept) => inv.isMatch
    ? _db.rpc('respond_match_invitation', params: {'p_invitation_id': inv.id, 'p_accept': accept})
    : _db.rpc('respond_team_invitation', params: {'p_invitation_id': inv.id, 'p_accept': accept});

/// The member's conversations (pinned first, then the newest) and, for
/// one-to-one ones, the other person's name and picture.
Future<({List<Conversation> rows, Map<String, Face> others, Map<String, String> photos})> myConversations(String userId) async {
  final data = await _db.rpc('my_conversations', params: {'p_limit': 100});
  final rows = _rows(data).map(Conversation.fromJson).toList()..sort((a, b) => (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0));
  final direct = rows.where((r) => r.kind == 'direct').map((r) => r.id).toList();
  final others = <String, Face>{};
  if (direct.isNotEmpty) {
    final o = await _db
        .from('conversation_members')
        .select('conversation_id, user_id, profile:profiles(display_name, avatar_path)')
        .inFilter('conversation_id', direct)
        .neq('user_id', userId);
    for (final r in _rows(o)) {
      final p = r['profile'];
      others[r['conversation_id'] as String] = Face(
        id: r['user_id'] as String,
        name: p is Map ? p['display_name'] as String? ?? '' : '',
        avatarPath: p is Map ? p['avatar_path'] as String? : null,
      );
    }
  }
  // Group chats' own photos (set by their admins).
  final photos = <String, String>{};
  final groups = rows.where((r) => r.kind == 'group').map((r) => r.id).toList();
  if (groups.isNotEmpty) {
    try {
      final g = await _db.from('conversations').select('id, photo_path').inFilter('id', groups).not('photo_path', 'is', null);
      for (final r in _rows(g)) {
        photos[r['id'] as String] = r['photo_path'] as String;
      }
    } catch (_) {}
  }
  return (rows: rows, others: others, photos: photos);
}

String _withoutExtension(String path) => path.replaceFirst(RegExp(r'\.[a-z0-9]+$', caseSensitive: false), '');
String _thumbOf(String path) => '${_withoutExtension(path)}.thumb.jpg';
String _posterOf(String path) => '${_withoutExtension(path)}.poster.jpg';

Future<Map<String, String>> _sign(String bucket, List<String> paths) async {
  if (paths.isEmpty) return const {};
  try {
    final signed = await _db.storage.from(bucket).createSignedUrlsResult(paths, 3600);
    return {for (final s in signed.whereType<SignedUrlSuccess>()) s.path: s.signedUrl};
  } catch (_) {
    return const {};
  }
}

/// One private file's link, signed again (a chat's links last an hour).
Future<String?> signedFile(String bucket, String path) async => (await _sign(bucket, [path]))[path];

/// The files are private: signed links for an hour, made with the member's
/// own session (the storage rules let only the conversation's members sign
/// them). Pictures show their small copy when there is one; videos their
/// still. A file sent before small copies existed has none: only what
/// exists is signed.
Future<List<ChatMessage>> _signFiles(List<ChatMessage> list) async {
  final live = [
    for (final m in list)
      if (!m.deleted) m,
  ];
  final r = await Future.wait([
    _sign('message-images', [
      for (final m in live)
        if (m.imagePath != null) ...[_thumbOf(m.imagePath!), m.imagePath!],
    ]),
    _sign('message-voice', [
      for (final m in live)
        if (m.voicePath != null) m.voicePath!,
    ]),
    _sign('message-videos', [
      for (final m in live)
        if (m.videoPath != null) ...[m.videoPath!, _posterOf(m.videoPath!)],
    ]),
  ]);
  final (pictures, voices, videos) = (r[0], r[1], r[2]);
  return [
    for (final m in list)
      if (m.deleted || (m.imagePath == null && m.voicePath == null && m.videoPath == null))
        m
      else
        m.withUrls(
          thumb: m.imagePath == null ? null : pictures[_thumbOf(m.imagePath!)],
          full: m.imagePath == null ? null : pictures[m.imagePath!],
          voice: m.voicePath == null ? null : voices[m.voicePath!],
          video: m.videoPath == null ? null : videos[m.videoPath!],
          poster: m.videoPath == null ? null : videos[_posterOf(m.videoPath!)],
        ),
  ];
}

/// The latest page of a conversation (newest first), without what the
/// member cleared for themselves.
Future<({List<ChatMessage> messages, bool group, bool locked, String kind, String? title, String? photo})> loadConversation(
  String conversationId,
  String userId,
) async {
  final conv = await _db.from('conversations').select('kind, is_locked, title, photo_path').eq('id', conversationId).maybeSingle();
  final pref = await _db.from('conversation_prefs').select('cleared_at').eq('conversation_id', conversationId).eq('user_id', userId).maybeSingle();
  final cleared = pref?['cleared_at'] as String?;
  Future<dynamic> page(String columns) {
    var q = _db.from('messages').select(columns).eq('conversation_id', conversationId);
    if (cleared != null) q = q.gt('created_at', cleared);
    return q.order('id', ascending: false).limit(50);
  }

  dynamic data;
  try {
    data = await page('$messageColumns, reply_to_id');
  } on PostgrestException catch (e) {
    // A database without replies yet (column missing): the messages without them.
    if (e.code != '42703') rethrow;
    data = await page(messageColumns);
  }
  final messages = await _signFiles(_rows(data).map(ChatMessage.fromJson).toList());
  return (
    messages: messages,
    group: conv?['kind'] != 'direct',
    locked: conv?['is_locked'] == true,
    kind: conv?['kind'] as String? ?? '',
    title: conv?['title'] as String?,
    photo: conv?['photo_path'] as String?,
  );
}

Future<List<ChatMessage>> signOne(ChatMessage m) => _signFiles([m]);

/// Messages newer than [afterId] (oldest first): what a live update may have
/// missed, asked for every few seconds while the chat is open. Cheap: the
/// conversation's newest rows by their key.
Future<List<ChatMessage>> newerMessages(String conversationId, int afterId) async {
  Future<dynamic> page(String columns) => _db.from('messages').select(columns).eq('conversation_id', conversationId).gt('id', afterId).order('id').limit(30);
  dynamic data;
  try {
    data = await page('$messageColumns, reply_to_id');
  } on PostgrestException catch (e) {
    if (e.code != '42703') rethrow;
    data = await page(messageColumns);
  }
  final list = _rows(data).map(ChatMessage.fromJson).toList();
  return list.isEmpty ? list : _signFiles(list);
}

/// The other member of a direct conversation (to call them from its header).
Future<({String id, String name, String? avatar})?> otherMember(String conversationId, String me) async {
  try {
    final r = await _db
        .from('conversation_members')
        .select('user_id, profile:profiles(display_name, avatar_path)')
        .eq('conversation_id', conversationId)
        .neq('user_id', me)
        .maybeSingle();
    if (r == null) return null;
    final p = r['profile'] as Map?;
    return (id: r['user_id'] as String, name: p?['display_name'] as String? ?? '', avatar: p?['avatar_path'] as String?);
  } catch (_) {
    return null;
  }
}

Future<void> markRead(String conversationId) async {
  try {
    await _db.rpc('mark_conversation_read', params: {'p_conversation_id': conversationId});
  } catch (_) {}
}

/// Sends a text message (the database checks membership, locks, blocks and limits).
Future<int> sendMessage(String conversationId, String body) async {
  final id = await _db.rpc('send_message', params: {'p_conversation_id': conversationId, 'p_body': body});
  return (id as num).toInt();
}

/// Sends a text answering [replyTo] (swiped to reply). Where the database
/// has no replies yet, it goes as an ordinary message.
Future<({int id, bool linked})> sendReply(String conversationId, String body, int replyTo) async {
  try {
    final id = await _db.rpc('send_reply', params: {'p_conversation_id': conversationId, 'p_body': body, 'p_reply_to_id': replyTo});
    return (id: (id as num).toInt(), linked: true);
  } on PostgrestException catch (e) {
    if (e.code != 'PGRST202' && e.code != '42883') rethrow;
    return (id: await sendMessage(conversationId, body), linked: false);
  }
}

/// Names of senders (for group conversations).
Future<Map<String, String>> profileNames(List<String> ids) async {
  if (ids.isEmpty) return {};
  final data = await _db.from('profiles').select('id, display_name').inFilter('id', ids);
  return {for (final r in _rows(data)) r['id'] as String: r['display_name'] as String? ?? ''};
}

/// The code a failed database call carries (the functions raise named codes, as on the site).
String dbCode(Object error) {
  if (error is SiteError) return error.code;
  if (error is PostgrestException) {
    // Refused by the tables' own rules, unless a function named its reason (as the site reads them).
    if (error.message.contains('permission denied') || error.message.contains('row-level security')) return 'forbidden';
    // A function from a database update that hasn't been run yet.
    if (error.code == 'PGRST202') return 'feature_not_ready';
    if (RegExp(r'^[a-z][a-z0-9_]{2,60}$').hasMatch(error.message)) return error.message;
    if (error.code == '42501') return 'forbidden';
  }
  return 'generic';
}
