/// The admin and moderator pages (the site's /admin). What they read comes
/// straight from the database, whose policies let only moderators and admins
/// see it; every action goes through the site (/api/app/admin), where the
/// database checks the role again, as on the site.
library;

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/site_api.dart';
import '../core/upload.dart';

SupabaseClient get _db => Supabase.instance.client;

const adminSections = ['overview', 'reports', 'users', 'venues', 'content', 'bookings', 'promotions', 'app', 'audit', 'settings'];

/// Admins only; moderators see the rest.
const adminOnly = {'users', 'promotions', 'app', 'audit', 'settings'};

/// The sections a member sees: none without a role.
List<String> sectionsFor(List<String> roles) {
  if (roles.contains('admin')) return adminSections;
  if (roles.contains('moderator')) {
    return [
      for (final s in adminSections)
        if (!adminOnly.contains(s)) s,
    ];
  }
  return const [];
}

const statKeys = [
  'users',
  'users_new_7d',
  'users_suspended',
  'matches_upcoming',
  'matches_completed_30d',
  'matches_cancelled_30d',
  'participations_30d',
  'teams',
  'venues',
  'venues_pending_verification',
  'bookings_pending',
  'bookings_confirmed_30d',
  'tournaments_active',
  'reports_open',
];
const reportStatuses = ['open', 'in_review', 'resolved', 'dismissed'];
const verificationStatuses = ['pending', 'unverified', 'verified', 'rejected'];
const contentKinds = ['match', 'team', 'tournament'];

num _num(Object? v) => v is num ? v : num.tryParse('$v') ?? 0;

/// Search terms as the site cleans them: no wildcards, at most 80 characters.
String cleanTerm(String q) {
  final t = q.trim();
  return (t.length > 80 ? t.substring(0, 80) : t).replaceAll(RegExp(r'[%_\\]'), '');
}

/// One admin action through the site; the site's wording of what happened.
Future<SiteResult> adminAction(String op, Map<String, dynamic> input) => siteApi('/api/app/admin', {'op': op, ...input}, withSession: true);

Future<({Map<String, num> stats, String? computedAt, bool error})> loadStats() async {
  try {
    final data = await _db.rpc('admin_stats');
    final m = data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{};
    return (stats: {for (final k in statKeys) k: _num(m[k])}, computedAt: m['computed_at'] as String?, error: false);
  } catch (_) {
    return (stats: const <String, num>{}, computedAt: null, error: true);
  }
}

class AdminReport {
  AdminReport(Map<String, dynamic> j)
    : id = j['id'] as String,
      targetType = j['target_type'] as String? ?? '',
      targetId = '${j['target_id']}',
      category = j['category'] as String? ?? 'other',
      details = j['details'] as String?,
      status = j['status'] as String? ?? 'open',
      resolutionNote = j['resolution_note'] as String?,
      snapshot = j['snapshot'] is Map ? Map<String, dynamic>.from(j['snapshot'] as Map) : const {},
      createdAt = j['created_at'] as String,
      reporter = (j['reporter'] as Map?)?['display_name'] as String?,
      reporterId = (j['reporter'] as Map?)?['id'] as String?;

  final String id, targetType, targetId, category, status, createdAt;
  final String? details, resolutionNote, reporter, reporterId;
  final Map<String, dynamic> snapshot;

  bool get isMessage => targetType == 'message' && RegExp(r'^\d+$').hasMatch(targetId);
  bool get hideable => const {'match', 'team', 'venue', 'tournament', 'review'}.contains(targetType);

  /// Whose account a moderator may suspend from this report.
  String? get userTarget => targetType == 'user' ? targetId : (targetType == 'message' && snapshot['sender_id'] != null ? '${snapshot['sender_id']}' : null);

  /// The app's page for what was reported.
  String? get route => switch (targetType) {
    'user' => '/player/$targetId',
    'match' => '/match/$targetId',
    'team' => '/team/$targetId',
    'venue' => '/venue/$targetId',
    'tournament' => '/tournament/$targetId',
    'message' => snapshot['sender_id'] != null ? '/player/${snapshot['sender_id']}' : null,
    _ => null,
  };
}

typedef ReportMedia = ({String? image, String? voice, String? video});

Future<({List<AdminReport> rows, Map<String, ReportMedia> media})> loadReports(String status) async {
  final open = status == 'open';
  final data = await _db
      .from('reports')
      .select('*, reporter:profiles!reports_reporter_id_fkey(id, display_name)')
      .eq('status', status)
      .order('created_at', ascending: open)
      .order('id', ascending: open)
      .limit(100);
  final rows = [for (final r in data) AdminReport(r)];
  final ids = [
    for (final r in rows)
      if (r.isMessage) int.parse(r.targetId),
  ];
  final media = <String, ReportMedia>{};
  if (ids.isNotEmpty) {
    final res = await siteApi('/api/app/reported-media', {'message_ids': ids}, withSession: true);
    final m = res.data['media'];
    if (m is Map) {
      for (final e in m.entries) {
        final v = e.value is Map ? e.value as Map : const {};
        media['${e.key}'] = (image: v['image'] as String?, voice: v['voice'] as String?, video: v['video'] as String?);
      }
    }
  }
  return (rows: rows, media: media);
}

class AdminUser {
  AdminUser(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['display_name'] as String? ?? '',
      email = j['email'] as String?,
      phone = j['phone'] as String?,
      status = j['status'] as String? ?? 'active',
      createdAt = j['created_at'] as String,
      roles = [for (final r in (j['roles'] as List?) ?? const []) '$r'];

  final String id, name, status, createdAt;
  final String? email, phone;
  final List<String> roles;

  /// Members who signed up with a phone get a stand-in address nobody sees.
  String get contact => [if (phone != null && phone!.isNotEmpty) '+$phone', if (email != null && !email!.endsWith('@phone.malaab.invalid')) email!].join(' · ');
}

Future<({List<AdminUser> rows, bool more, Set<String> secondFactor})> loadUsers(String q, int page) async {
  final data = await _db.rpc('admin_list_users', params: {'p_search': q.isEmpty ? null : q, 'p_limit': 51, 'p_offset': page * 50});
  final all = [for (final u in (data as List? ?? const [])) AdminUser(Map<String, dynamic>.from(u as Map))];
  final rows = all.take(50).toList();
  final withApp = rows.isEmpty
      ? const []
      : await _db.rpc(
              'admin_users_with_second_factor',
              params: {
                'p_user_ids': [for (final u in rows) u.id],
              },
            ) as List? ??
            const [];
  return (rows: rows, more: all.length > 50, secondFactor: {for (final id in withApp) '$id'});
}

class DeletionPreview {
  DeletionPreview(Map<String, dynamic> j)
    : name = j['display_name'] as String? ?? '',
      self = (j['blockers'] as Map?)?['self'] == true,
      admin = (j['blockers'] as Map?)?['admin'] == true,
      ownsVenues = [for (final v in ((j['blockers'] as Map?)?['owns_venues'] as List?) ?? const []) '$v'],
      matches = _num(j['matches']).toInt(),
      tournaments = _num(j['tournaments']).toInt(),
      messages = _num(j['messages']).toInt(),
      bookings = _num(j['bookings']).toInt(),
      upcomingBookings = _num(j['upcoming_bookings']).toInt(),
      teams = _num(j['teams']).toInt(),
      reviews = _num(j['reviews']).toInt();

  final String name;
  final bool self, admin;
  final List<String> ownsVenues;
  final int matches, tournaments, messages, bookings, upcomingBookings, teams, reviews;
}

Future<DeletionPreview?> deletionPreview(String userId) async {
  try {
    final data = await _db.rpc('admin_user_deletion_preview', params: {'p_user_id': userId});
    return data is Map ? DeletionPreview(Map<String, dynamic>.from(data)) : null;
  } catch (_) {
    return null;
  }
}

class AdminVenue {
  AdminVenue(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String? ?? '',
      address = j['address'] as String?,
      phone = j['phone'] as String?,
      createdAt = j['created_at'] as String,
      verification = j['verification_status'] as String? ?? 'unverified',
      note = j['verification_note'] as String?,
      hidden = j['is_hidden'] == true,
      city = (j['city'] as Map?)?['name_ar'] as String?,
      owner = _owner(j)?['display_name'] as String?,
      ownerId = _owner(j)?['id'] as String?;

  static Map? _owner(Map<String, dynamic> j) => [
    for (final s in (j['owner'] as List?) ?? const [])
      if ((s as Map)['role'] == 'owner') s['profile'],
  ].whereType<Map>().firstOrNull;

  final String id, name, createdAt, verification;
  final String? address, phone, note, city, owner, ownerId;
  final bool hidden;
}

Future<List<AdminVenue>> loadAdminVenues(String status) async {
  final data = await _db
      .from('venues')
      .select(
        'id, name, address, phone, created_at, verification_status, verification_note, is_hidden, city:cities(name_ar), owner:venue_staff(role, profile:profiles!venue_staff_user_id_fkey(id, display_name))',
      )
      .eq('verification_status', status)
      .order('created_at')
      .order('id')
      .limit(100);
  return [for (final v in data) AdminVenue(v)];
}

typedef VenueDeletion = ({String name, int upcoming, int refunds, int bookings, int reviews, int images, int staff, int matches});

/// What deleting a venue for good takes with it; null when the database
/// can't (migration 0070) or it is gone.
Future<VenueDeletion?> venueDeletion(String id) async {
  try {
    final j = Map<String, dynamic>.from(await _db.rpc('admin_venue_deletion', params: {'p_venue_id': id}) as Map);
    final blockers = (j['blockers'] as Map?) ?? const {};
    int n(Object? v) => _num(v).toInt();
    return (
      name: j['name'] as String? ?? '',
      upcoming: n(blockers['upcoming_bookings']),
      refunds: n(blockers['refunds_due']),
      bookings: n(j['bookings']),
      reviews: n(j['reviews']),
      images: n(j['images']),
      staff: n(j['staff']),
      matches: n(j['matches']),
    );
  } catch (_) {
    return null;
  }
}

typedef MatchDeletion = ({String title, String startsAt, bool blocked, int players, int messages, int reviews});

Future<MatchDeletion?> matchDeletion(String id) async {
  try {
    final j = Map<String, dynamic>.from(await _db.rpc('admin_match_deletion', params: {'p_match_id': id}) as Map);
    return (
      title: j['title'] as String? ?? '',
      startsAt: j['starts_at'] as String,
      blocked: j['blocked'] == true,
      players: _num(j['players']).toInt(),
      messages: _num(j['messages']).toInt(),
      reviews: _num(j['reviews']).toInt(),
    );
  } catch (_) {
    return null;
  }
}

/// How long ago a match ended, to be cleared with the old ones. 0 is every
/// match that is over, or was called off.
const oldMatchDays = [0, 7, 30, 90, 180, 365];

/// How many matches there are of each age; null when the database can't tell yet.
Future<Map<int, int>?> oldMatchCounts() async {
  try {
    Future<int> count(int days) async {
      if (days > 0) return _num((await _db.rpc('admin_old_matches', params: {'p_days': days}) as Map)['matches']).toInt();
      return _db.from('matches').count().or('status.in.(completed,cancelled),ends_at.lte.${DateTime.now().toUtc().toIso8601String()}');
    }

    final all = await Future.wait([for (final d in oldMatchDays) count(d)]);
    return {for (final (i, n) in all.indexed) oldMatchDays[i]: n};
  } catch (_) {
    return null;
  }
}

typedef ContentRow = ({String id, String name, String createdAt, bool hidden, String? status, bool over});

Future<List<ContentRow>> loadContent(String kind, String q) async {
  final term = cleanTerm(q);
  final (table, name, columns) = switch (kind) {
    'match' => ('matches', 'title', 'id, title, created_at, is_hidden, status, ends_at'),
    'team' => ('teams', 'name', 'id, name, created_at, is_hidden'),
    _ => ('tournaments', 'name', 'id, name, created_at, is_hidden, status'),
  };
  var query = _db.from(table).select(columns);
  if (term.isNotEmpty) query = query.ilike(name, '%$term%');
  final data = await query.order('created_at', ascending: false).order('id', ascending: false).limit(50);
  return [
    for (final r in data)
      (
        id: r['id'] as String,
        name: r[name] as String? ?? '',
        createdAt: r['created_at'] as String,
        hidden: r['is_hidden'] == true,
        status: r['status'] as String?,
        over: r['ends_at'] is String && !DateTime.parse(r['ends_at'] as String).isAfter(DateTime.now()),
      ),
  ];
}

typedef AdminBooking = ({
  String id,
  String status,
  String kind,
  String startsAt,
  num price,
  String currency,
  String? venueId,
  String? venue,
  String? requester,
  String? requesterId,
});

Future<List<AdminBooking>> loadAdminBookings() async {
  final data = await _db
      .from('bookings')
      .select(
        'id, status, kind, starts_at, price_total, currency, created_at, venue:venues(id, name), requester:profiles!bookings_requested_by_fkey(id, display_name)',
      )
      .order('created_at', ascending: false)
      .order('id', ascending: false)
      .limit(100);
  return [
    for (final r in data)
      (
        id: r['id'] as String,
        status: r['status'] as String? ?? '',
        kind: r['kind'] as String? ?? 'customer',
        startsAt: r['starts_at'] as String,
        price: _num(r['price_total']),
        currency: r['currency'] as String? ?? 'IQD',
        venueId: (r['venue'] as Map?)?['id'] as String?,
        venue: (r['venue'] as Map?)?['name'] as String?,
        requester: (r['requester'] as Map?)?['display_name'] as String?,
        requesterId: (r['requester'] as Map?)?['id'] as String?,
      ),
  ];
}

typedef AuditRow = ({int id, String createdAt, String action, String entityType, String? entityId, Object? details, String? actor, String? actorId});

/// Newest first, 50 at a time, continuing from the oldest shown (as the site does).
Future<({List<AuditRow> rows, int? older})> loadAudit(int? before) async {
  var query = _db.from('audit_logs').select('*, actor:profiles!audit_logs_actor_id_fkey(display_name)');
  if (before != null) query = query.lt('id', before);
  final data = await query.order('id', ascending: false).limit(51);
  final all = [
    for (final r in data)
      (
        id: _num(r['id']).toInt(),
        createdAt: r['created_at'] as String,
        action: r['action'] as String? ?? '',
        entityType: r['entity_type'] as String? ?? '',
        entityId: r['entity_id'] as String?,
        details: r['details'],
        actor: (r['actor'] as Map?)?['display_name'] as String?,
        actorId: r['actor_id'] as String?,
      ),
  ];
  return (rows: all.take(50).toList(), older: all.length > 50 ? all[49].id : null);
}

typedef Setting = ({String key, Object? value, String? description});
typedef CityRow = Map<String, dynamic>;

Future<({List<Setting> settings, List<CityRow> cities, List<({String id, String slug, String name, String cityId})> areas})> loadSettings() async {
  final r = await Future.wait([
    // Telegram's settings do nothing since Telegram sign-up was removed.
    _db.from('platform_settings').select().not('key', 'like', 'telegram.%').order('key'),
    _db.from('cities').select().order('sort_order'),
    _db.from('areas').select().order('slug'),
  ]);
  return (
    settings: [for (final s in r[0]) (key: s['key'] as String, value: s['value'], description: s['description'] as String?)],
    cities: [for (final c in r[1]) Map<String, dynamic>.from(c)],
    areas: [
      for (final a in r[2])
        (id: a['id'] as String, slug: a['slug'] as String? ?? '', name: a['name_ar'] as String? ?? '', cityId: a['city_id'] as String? ?? ''),
    ],
  );
}

class Campaign {
  Campaign(Map<String, dynamic> j)
    : id = j['id'] as String,
      body = j['body'] as String? ?? '',
      cityId = j['city_id'] as String?,
      status = j['status'] as String? ?? 'done',
      recipients = _num(j['recipients']).toInt(),
      by = j['created_by_name'] as String?,
      createdAt = j['created_at'] as String,
      waiting = _num(j['queued']).toInt() + _num(j['sending']).toInt(),
      sent = _num(j['sent']).toInt(),
      failed = _num(j['failed']).toInt(),
      skipped = _num(j['skipped']).toInt(),
      image = j['image_path'] != null,
      place = j['place_name'] as String?,
      link = j['link_url'] != null;

  final String id, body, status, createdAt;
  final String? cityId, by, place;
  final int recipients, waiting, sent, failed, skipped;
  final bool image, link;
}

typedef Promotions = ({
  int total,
  Map<String, int> byCity,
  bool audienceError,
  List<Campaign> campaigns,
  int? optedIn,
  int leftToday,
  bool media,
  List<({String id, String name})> cities,
  List<({String id, String name, String? address})> venues,
  bool canSend,
  String bot,
});

Future<Promotions> loadPromotions() async {
  Future<Object?> rpc(String name, [Map<String, dynamic>? params]) async {
    try {
      return await _db.rpc(name, params: params);
    } catch (_) {
      return null;
    }
  }

  final r = await Future.wait<Object?>([
    rpc('admin_whatsapp_audience'),
    rpc('admin_whatsapp_campaigns', {'p_limit': 20}),
    rpc('admin_whatsapp_summary'),
    _db.from('cities').select('id, name_ar').order('sort_order'),
    _db.from('venues').select('id, name, address').eq('is_hidden', false).not('latitude', 'is', null).not('longitude', 'is', null).order('name').limit(300),
    siteUpload('/api/app/promotion', field: 'image', fields: {'op': 'status'}),
  ]);
  final audience = r[0] is Map ? r[0] as Map : null;
  final summary = r[2] is Map ? r[2] as Map : null;
  final status = r[5] as SiteResult;
  return (
    total: _num(audience?['total']).toInt(),
    byCity: {for (final e in ((audience?['by_city'] as Map?) ?? const {}).entries) '${e.key}': _num(e.value).toInt()},
    audienceError: audience == null,
    campaigns: [for (final c in (r[1] as List?) ?? const []) Campaign(Map<String, dynamic>.from(c as Map))],
    optedIn: summary == null ? null : _num(summary['opted_in']).toInt(),
    leftToday: _num(summary?['promo_left_today']).toInt(),
    media: _num(summary?['schema']) >= 31,
    cities: [for (final c in r[3] as List) (id: (c as Map)['id'] as String, name: c['name_ar'] as String? ?? '')],
    venues: [for (final v in r[4] as List) (id: (v as Map)['id'] as String, name: v['name'] as String? ?? '', address: v['address'] as String?)],
    canSend: status.data['canSend'] == true,
    bot: status.data['bot'] as String? ?? (status.ok ? 'not_configured' : 'unreachable'),
  );
}

abstract final class PromotionActions {
  static Future<SiteResult> start({required String body, String? cityId, String? venueId, String? link, XFile? image}) => siteUpload(
    '/api/app/promotion',
    field: 'image',
    file: image,
    fields: {'op': 'start', 'body': body, 'city_id': ?cityId, 'venue_id': ?venueId, 'link': ?link},
  );

  static Future<SiteResult> stop(String id) => siteUpload('/api/app/promotion', field: 'image', fields: {'op': 'stop', 'campaign_id': id});
}
