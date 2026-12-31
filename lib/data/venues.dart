import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'repository.dart' show matchFaces;

SupabaseClient get _db => Supabase.instance.client;

num _num(dynamic v) => v is num ? v : num.tryParse('$v') ?? 0;
Map<String, dynamic>? _map(dynamic v) => v is Map<String, dynamic> ? v : null;
List<Map<String, dynamic>> _rows(dynamic data) => (data as List? ?? const []).whereType<Map<String, dynamic>>().toList();

const venueCardSelect =
    'id, name, cover_image_path, booking_mode, verification_status, city:cities(name_ar), area:areas(name_ar), fields:venue_fields(price_per_hour, is_active)';

/// The active cities (they rarely change: asked once per app run).
Future<List<({String id, String name})>>? _cities;
Future<List<({String id, String name})>> cities() => _cities ??= _db
    .from('cities')
    .select('id, name_ar')
    .eq('is_active', true)
    .order('sort_order')
    .then((d) => [for (final r in _rows(d)) (id: r['id'] as String, name: r['name_ar'] as String? ?? '')])
    .catchError((Object e) {
      _cities = null;
      throw e;
    });

/// The areas of every city (asked once per app run).
Future<List<({String id, String cityId, String name})>>? _areas;
Future<List<({String id, String cityId, String name})>> areas() => _areas ??= _db
    .from('areas')
    .select('id, city_id, name_ar')
    .order('name_ar')
    .then((d) => [for (final r in _rows(d)) (id: r['id'] as String, cityId: r['city_id'] as String? ?? '', name: r['name_ar'] as String? ?? '')])
    .catchError((Object e) {
      _areas = null;
      throw e;
    });

/// The visible venues matching the search: by name, city, bookable, or a size.
PostgrestFilterBuilder<PostgrestList> _venuesQuery({String? query, String? cityId, bool bookable = false, String? size}) {
  // A size (5×5…): only venues with an open court of that size, as their owner set it.
  var q = _db.from('venues').select(size == null ? venueCardSelect : '$venueCardSelect, sized:venue_fields!inner(formats, is_active)').eq('is_hidden', false);
  if (size != null) q = q.contains('sized.formats', [size]).eq('sized.is_active', true);
  final name = query?.trim().replaceAll(RegExp(r'[%_\\]'), '') ?? '';
  if (name.isNotEmpty) q = q.ilike('name', '%$name%');
  if (cityId != null) q = q.eq('city_id', cityId);
  if (bookable) q = q.eq('booking_mode', 'platform').eq('verification_status', 'verified');
  return q;
}

/// The venues (the site's «الملاعب»): by name, by city, or only those taking
/// bookings in the app; the most booked first. One extra row tells whether more follow.
Future<({List<VenueCard> items, bool more})> searchVenues(int page, {String? query, String? cityId, bool bookable = false, String? size}) async {
  const pageSize = 20;
  final q = _venuesQuery(query: query, cityId: cityId, bookable: bookable, size: size);
  // Most booked first (the site's bookings_count, …0056); before that update
  // the database doesn't have it, and verified ones come first instead.
  dynamic data;
  try {
    data = await q.order('bookings_count', ascending: false).order('name').order('id').range(page * pageSize, page * pageSize + pageSize);
  } on PostgrestException catch (e) {
    if (e.code != '42703' && e.code != 'PGRST100' && !e.message.contains('bookings_count')) rethrow;
    data = await (_venuesQuery(
      query: query,
      cityId: cityId,
      bookable: bookable,
      size: size,
    )).order('verification_status', ascending: false).order('name').order('id').range(page * pageSize, page * pageSize + pageSize);
  }
  final rows = _rows(data).map(VenueCard.fromJson).toList();
  return (items: rows.take(pageSize).toList(), more: rows.length > pageSize);
}

class PricingRule {
  PricingRule(Map<String, dynamic> j)
    : weekdays = ((j['weekdays'] as List?) ?? const []).map((d) => _num(d).toInt()).toList(),
      start = j['start_time'] as String? ?? '00:00',
      end = j['end_time'] as String? ?? '00:00',
      price = _num(j['price_per_hour']);

  final List<int> weekdays;
  final String start, end;
  final num price;
}

class Field {
  Field(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String? ?? '',
      price = _num(j['price_per_hour']),
      active = j['is_active'] == true,
      formats = ((j['formats'] as List?) ?? const []).whereType<String>().toList(),
      surface = j['surface'] as String?,
      covered = j['is_covered'] == true,
      lights = j['has_lights'] == true,
      rules = _rows(j['rules']).map(PricingRule.new).toList();

  final String id, name;
  final num price;
  final bool active, covered, lights;
  final List<String> formats;
  final String? surface;
  final List<PricingRule> rules;
}

class Venue {
  Venue(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String? ?? '',
      description = j['description'] as String?,
      address = j['address'] as String?,
      lat = j['latitude'] == null ? null : _num(j['latitude']).toDouble(),
      lng = j['longitude'] == null ? null : _num(j['longitude']).toDouble(),
      coverPath = j['cover_image_path'] as String?,
      bookingMode = j['booking_mode'] as String? ?? '',
      verification = j['verification_status'] as String? ?? '',
      depositInstructions = j['deposit_instructions'] as String?,
      autoConfirm = j['auto_confirm_bookings'] == true,
      cancellationHours = _num(j['cancellation_deadline_hours']).toInt(),
      cancellationPolicy = j['cancellation_policy'] as String?,
      facilities = ((j['facilities'] as List?) ?? const []).whereType<String>().toList(),
      hidden = j['is_hidden'] == true,
      hiddenReason = j['hidden_reason'] as String?,
      city = _map(j['city'])?['name_ar'] as String?,
      currency = _map(j['city'])?['currency'] as String? ?? 'IQD',
      area = _map(j['area'])?['name_ar'] as String?,
      fields = _rows(j['fields']).map(Field.new).toList(),
      hours = [
        for (final h in _rows(j['hours'])) (weekday: _num(h['weekday']).toInt(), opens: h['opens'] as String? ?? '', closes: h['closes'] as String? ?? ''),
      ]..sort((a, b) => a.weekday.compareTo(b.weekday)),
      images = [for (final i in _rows(j['images'])) i['path'] as String];

  final String id, name, bookingMode, verification, currency;
  final String? description, address, coverPath, depositInstructions, cancellationPolicy, hiddenReason, city, area;
  final double? lat, lng;
  final bool autoConfirm, hidden;
  final int cancellationHours;
  final List<String> facilities, images;
  final List<Field> fields;
  final List<({int weekday, String opens, String closes})> hours;

  List<Field> get activeFields => fields.where((f) => f.active).toList();
  num? get minPrice => activeFields.isEmpty ? null : activeFields.map((f) => f.price).reduce((a, b) => a < b ? a : b);
  List<String> get photos => [?coverPath, ...images];
  String get place => [address, area, city].whereType<String>().where((s) => s.isNotEmpty).join('، ');
}

class VenuePage {
  const VenuePage({
    required this.venue,
    required this.matches,
    required this.faces,
    required this.reviews,
    required this.ratingCount,
    required this.ratingAverage,
    required this.staff,
    required this.depositAmount,
    required this.depositHoldMinutes,
  });

  final Venue venue;
  final List<MatchCard> matches;
  final Map<String, List<Face>> faces;
  final List<({String id, int stars, String? comment, String createdAt})> reviews;
  final int ratingCount;
  final num? ratingAverage;
  final bool staff;
  final num depositAmount;
  final int depositHoldMinutes;

  bool get depositOn => depositAmount > 0;

  /// Takes bookings in the app: the site's own rule (a deposit needs instructions for paying it).
  bool get bookable =>
      venue.bookingMode == 'platform' && venue.verification == 'verified' && (!depositOn || (venue.depositInstructions ?? '').trim().isNotEmpty);
}

/// A venue's page (the site's /venues/[id]), as the member may see it.
Future<VenuePage?> loadVenuePage(String id, String? userId) async {
  Future<dynamic> none() async => null;
  final r = await Future.wait<dynamic>([
    _db
        .from('venues')
        .select(
          '*, city:cities(name_ar, currency), area:areas(name_ar), fields:venue_fields(*, rules:venue_pricing_rules(*)), hours:venue_opening_hours(*), images:venue_images(*)',
        )
        .eq('id', id)
        .maybeSingle(),
    _db
        .from('matches')
        .select(matchCardSelect)
        .eq('venue_id', id)
        .inFilter('status', ['open', 'full', 'confirmed'])
        .gt('starts_at', DateTime.now().toUtc().toIso8601String())
        .order('starts_at')
        .limit(6),
    _db
        .from('reviews')
        .select('id, venue_rating, comment, created_at')
        .eq('venue_id', id)
        .eq('status', 'published')
        .order('created_at', ascending: false)
        .limit(10),
    _db.rpc('venue_rating', params: {'p_venue_id': id}),
    userId == null ? none() : _db.from('venue_staff').select('role').eq('venue_id', id).eq('user_id', userId).maybeSingle(),
    _db.from('platform_settings').select('key, value').eq('is_public', true).inFilter('key', ['booking.deposit_amount', 'booking.deposit_hold_minutes']),
  ]);
  final v = _map(r[0]);
  if (v == null) return null;
  num setting(String key, num fallback) {
    for (final s in _rows(r[5])) {
      if (s['key'] == key) {
        final n = num.tryParse('${s['value']}');
        if (n != null) return n;
      }
    }
    return fallback;
  }

  final matches = _rows(r[1]).map(MatchCard.fromJson).toList();
  final rating = _map(r[3]);
  return VenuePage(
    venue: Venue(v),
    matches: matches,
    faces: await matchFaces(matches.map((m) => m.id).toList()),
    reviews: [
      for (final x in _rows(r[2]))
        (id: x['id'] as String, stars: _num(x['venue_rating']).toInt(), comment: x['comment'] as String?, createdAt: x['created_at'] as String),
    ],
    ratingCount: _num(rating?['count']).toInt(),
    ratingAverage: rating?['average'] == null ? null : _num(rating!['average']),
    staff: r[4] != null,
    depositAmount: setting('booking.deposit_amount', 5000),
    depositHoldMinutes: setting('booking.deposit_hold_minutes', 60).toInt(),
  );
}

/// "17:30:00" → "5:30 م".
String clockTime(String t) {
  final parts = t.split(':');
  final h = int.tryParse(parts.first) ?? 0;
  final m = parts.length > 1 ? parts[1].padLeft(2, '0') : '00';
  return '${h % 12 == 0 ? 12 : h % 12}:$m\u00A0${h < 12 ? 'ص' : 'م'}';
}

const weekdayNames = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const weekdayShort = ['أحد', 'اثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة', 'سبت'];

/// Today in Baghdad, 0 = Sunday (the database's weekdays).
int baghdadWeekday([DateTime? now]) => (now ?? DateTime.now()).toUtc().add(const Duration(hours: 3)).weekday % 7;
