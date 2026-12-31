/// A venue's owner, managers and staff: their venues, the dashboard's data,
/// and every action, as the site's server actions call them. The database
/// checks each one (role, verification, overlaps); the screens only hide
/// what a role can't use.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/site_api.dart';
import 'booking_rules.dart';
import 'models.dart';

SupabaseClient get _db => Supabase.instance.client;

const venueFacilities = [
  'parking',
  'changing_rooms',
  'showers',
  'lighting',
  'cafeteria',
  'drinking_water',
  'seating',
  'wifi',
  'prayer_room',
  'first_aid',
  'equipment_rental',
  'covered',
];
const venueSurfaces = ['artificial_turf', 'natural_grass', 'indoor', 'futsal_court', 'other'];
const venueFormats = ['5v5', '6v6', '7v7', '8v8', '9v9', '11v11'];

num _num(Object? v) => v is num ? v : num.tryParse('$v') ?? 0;
List<String> _strings(Object? v) => [for (final x in (v as List?) ?? const []) '$x'];

class ManagedRule {
  const ManagedRule({required this.weekdays, required this.start, required this.end, required this.price});

  factory ManagedRule.fromJson(Map<String, dynamic> j) => ManagedRule(
    weekdays: [for (final d in (j['weekdays'] as List?) ?? const []) _num(d).toInt()],
    start: (j['start_time'] as String? ?? '00:00').substring(0, 5),
    end: (j['end_time'] as String? ?? '00:00').substring(0, 5),
    price: _num(j['price_per_hour']),
  );

  final List<int> weekdays;
  final String start, end;
  final num price;
}

class ManagedField {
  const ManagedField({
    required this.id,
    required this.name,
    required this.surface,
    required this.formats,
    required this.covered,
    required this.lights,
    required this.price,
    required this.active,
    required this.rules,
  });

  factory ManagedField.fromJson(Map<String, dynamic> j) => ManagedField(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    surface: j['surface'] as String? ?? 'other',
    formats: _strings(j['formats']),
    covered: j['is_covered'] == true,
    lights: j['has_lights'] == true,
    price: _num(j['price_per_hour']),
    active: j['is_active'] != false,
    rules: [for (final r in (j['rules'] as List?) ?? const []) ManagedRule.fromJson(r as Map<String, dynamic>)],
  );

  final String id, name, surface;
  final List<String> formats;
  final bool covered, lights, active;
  final num price;
  final List<ManagedRule> rules;
}

class ManagedVenue {
  ManagedVenue(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String? ?? '',
      description = j['description'] as String?,
      address = j['address'] as String?,
      latitude = j['latitude'] as num?,
      longitude = j['longitude'] as num?,
      phone = j['phone'] as String?,
      whatsapp = j['whatsapp'] as String?,
      facilities = _strings(j['facilities']),
      cityId = j['city_id'] as String? ?? '',
      areaId = j['area_id'] as String?,
      coverPath = j['cover_image_path'] as String?,
      bookingMode = j['booking_mode'] as String? ?? 'platform',
      verification = j['verification_status'] as String? ?? 'unverified',
      verificationNote = j['verification_note'] as String?,
      depositInstructions = j['deposit_instructions'] as String?,
      autoConfirm = j['auto_confirm_bookings'] == true,
      bufferMinutes = _num(j['buffer_minutes']).toInt(),
      minNoticeMinutes = _num(j['min_notice_minutes']).toInt(),
      maxAdvanceDays = _num(j['max_advance_days']).toInt(),
      cancellationDeadlineHours = _num(j['cancellation_deadline_hours']).toInt(),
      cancellationPolicy = j['cancellation_policy'] as String?,
      currency = (j['city'] as Map?)?['currency'] as String? ?? 'IQD',
      fields = [for (final f in (j['fields'] as List?) ?? const []) ManagedField.fromJson(f as Map<String, dynamic>)]..sort((a, b) => a.name.compareTo(b.name)),
      hours = [
        for (final h in (j['hours'] as List?) ?? const [])
          (
            weekday: _num((h as Map)['weekday']).toInt(),
            opens: (h['opens'] as String? ?? '08:00').substring(0, 5),
            closes: (h['closes'] as String? ?? '00:00').substring(0, 5),
          ),
      ],
      images = [for (final i in (j['images'] as List?) ?? const []) (id: (i as Map)['id'] as String, path: i['path'] as String? ?? '')];

  final String id, name, cityId, bookingMode, verification, currency;
  final String? description, address, phone, whatsapp, areaId, coverPath, verificationNote, depositInstructions, cancellationPolicy;
  final num? latitude, longitude;
  final List<String> facilities;
  final bool autoConfirm;
  final int bufferMinutes, minNoticeMinutes, maxAdvanceDays, cancellationDeadlineHours;
  final List<ManagedField> fields;
  final List<({int weekday, String opens, String closes})> hours;
  final List<({String id, String path})> images;
}

/// One booking as the venue's staff see it.
class StaffBooking {
  StaffBooking(Map<String, dynamic> j)
    : id = j['id'] as String,
      fieldId = j['field_id'] as String? ?? '',
      kind = j['kind'] as String? ?? 'customer',
      status = j['status'] as String? ?? '',
      startsAt = j['starts_at'] as String,
      endsAt = j['ends_at'] as String,
      expiresAt = j['expires_at'] as String?,
      price = _num(j['price_total']),
      currency = j['currency'] as String? ?? 'IQD',
      customerNote = j['customer_note'] as String?,
      customerName = j['customer_name'] as String?,
      decisionNote = j['decision_note'] as String?,
      matchId = j['match_id'] as String?,
      depositAmount = j['deposit_amount'] as num?,
      depositStatus = j['deposit_status'] as String?,
      depositReference = j['deposit_reference'] as String?,
      depositCheck = j['deposit_check'] as String?,
      depositCheckNotes = [for (final n in (j['deposit_check_notes'] as List?) ?? const []) n.toString()],
      field = (j['field'] as Map?)?['name'] as String?,
      requester = (j['requester'] as Map?)?['display_name'] as String?,
      requesterId = j['requested_by'] as String?,
      deletable = j.containsKey('venue_removed_at') && j['venue_removed_at'] == null;

  final String id, fieldId, kind, status, startsAt, endsAt, currency;
  final String? expiresAt, customerNote, customerName, decisionNote, matchId, depositStatus, depositReference, field, requester, requesterId;

  /// The site's reading of the receipt (migration 0064): 'flagged' ones are for the staff to check.
  final String? depositCheck;
  final List<String> depositCheckNotes;
  final num price;
  final num? depositAmount;

  /// The database can delete bookings (migration 0070), and this one is still in the venue's records.
  final bool deletable;

  bool removable([DateTime? now]) =>
      deletable && bookingRemovable(status: status, endsAt: endsAt, expiresAt: expiresAt, depositStatus: depositStatus, now: now);
}

/// The venues the member runs, with their role.
Future<List<({String role, VenueCard venue})>> myVenues(String userId) async {
  final rows = await _db
      .from('venue_staff')
      .select(
        'role, venue:venues(id, name, cover_image_path, booking_mode, verification_status, city:cities(name_ar), area:areas(name_ar), fields:venue_fields(price_per_hour, is_active))',
      )
      .eq('user_id', userId);
  return [
    for (final r in rows)
      if (r['venue'] is Map) (role: r['role'] as String? ?? 'staff', venue: VenueCard.fromJson(Map<String, dynamic>.from(r['venue'] as Map))),
  ];
}

typedef ManagedData = ({ManagedVenue? venue, String? role, num deposit});

Future<ManagedData> loadManagedVenue(String id, String userId) async {
  final r = await Future.wait<dynamic>([
    _db
        .from('venues')
        .select('*, city:cities(name_ar, currency), fields:venue_fields(*, rules:venue_pricing_rules(*)), hours:venue_opening_hours(*), images:venue_images(*)')
        .eq('id', id)
        .maybeSingle(),
    _db.from('venue_staff').select('role').eq('venue_id', id).eq('user_id', userId).maybeSingle(),
    _db.from('platform_settings').select('key, value').eq('is_public', true).inFilter('key', ['booking.deposit_amount']),
  ]);
  final settings = (r[2] as List).cast<Map<String, dynamic>>();
  final amount = num.tryParse('${settings.where((s) => s['key'] == 'booking.deposit_amount').firstOrNull?['value']}');
  return (
    venue: r[0] == null ? null : ManagedVenue(r[0] as Map<String, dynamic>),
    role: (r[1] as Map?)?['role'] as String?,
    deposit: amount != null && amount.isFinite ? amount : 5000,
  );
}

const _booking = '*, field:venue_fields(name), requester:profiles!bookings_requested_by_fkey(display_name)';

/// Whether a time falls on the given day (yyyy-mm-dd) in Baghdad (UTC+3).
bool onBaghdadDay(String iso, String date) {
  final d = DateTime.parse(iso).toUtc().add(const Duration(hours: 3));
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}' == date;
}

typedef VenueBookings = ({List<StaffBooking> pending, List<StaffBooking> refunds, List<StaffBooking> day, Map<String, String> conversations});

/// Requests waiting, deposits to give back, and a day's bookings.
Future<VenueBookings> loadVenueBookings(String venueId, String date) async {
  final now = DateTime.now().toUtc().toIso8601String();
  final from = DateTime.parse('${date}T00:00:00Z');
  final r = await Future.wait([
    _db.from('bookings').select(_booking).eq('venue_id', venueId).eq('status', 'requested').gt('expires_at', now).order('starts_at'),
    _db.from('bookings').select(_booking).eq('venue_id', venueId).eq('deposit_status', 'refund_due').order('starts_at'),
    _db
        .from('bookings')
        .select(_booking)
        .eq('venue_id', venueId)
        .or('status.in.(confirmed,completed,no_show),and(status.eq.requested,deposit_status.not.is.null,expires_at.gt."$now")')
        .gte('starts_at', from.subtract(const Duration(days: 1)).toIso8601String())
        .lt('starts_at', from.add(const Duration(days: 2)).toIso8601String())
        .order('starts_at'),
  ]);
  final pending = [for (final b in r[0]) StaffBooking(b)];
  final refunds = [for (final b in r[1]) StaffBooking(b)];
  final day = [
    for (final b in r[2])
      if (b['venue_removed_at'] == null && onBaghdadDay(b['starts_at'] as String, date)) StaffBooking(b),
  ];
  final ids = {...pending, ...day, ...refunds}.map((b) => b.id).toList();
  final convs = ids.isEmpty ? const <Map<String, dynamic>>[] : await _db.from('conversations').select('id, booking_id').inFilter('booking_id', ids);
  return (pending: pending, refunds: refunds, day: day, conversations: {for (final c in convs) c['booking_id'] as String: c['id'] as String});
}

typedef PastBookings = ({List<StaffBooking> rows, bool more, Map<String, String> conversations});

/// What is over, the latest first; deposits to give back have their own list.
Future<PastBookings> loadPastBookings(String venueId, int limit) async {
  final now = DateTime.now().toUtc().toIso8601String();
  final data = await _db
      .from('bookings')
      .select(_booking)
      .eq('venue_id', venueId)
      .or('ends_at.lte."$now",status.in.(rejected,cancelled,expired)')
      .or('deposit_status.is.null,deposit_status.neq.refund_due')
      .order('starts_at', ascending: false)
      .order('id', ascending: false)
      .limit(limit + 1);
  final rows = [
    for (final b in data.take(limit))
      // An admin still reads the ones the venue deleted.
      if (b['venue_removed_at'] == null) StaffBooking(b),
  ];
  final convs = rows.isEmpty
      ? const <Map<String, dynamic>>[]
      : await _db.from('conversations').select('id, booking_id').inFilter('booking_id', [for (final b in rows) b.id]);
  return (rows: rows, more: data.length > limit, conversations: {for (final c in convs) c['booking_id'] as String: c['id'] as String});
}

typedef VenueReport = ({int requests, int confirmed, int rejected, int cancelled, num hours, int noShowRate, num value});

/// The last 30 days in numbers, from the bookings' rows.
VenueReport summarizeBookings(List<Map<String, dynamic>> rows) {
  int count(String s) => rows.where((r) => r['status'] == s).length;
  final played = rows.where((r) => ['confirmed', 'completed', 'no_show'].contains(r['status']) && r['kind'] != 'block').toList();
  final minutes = played.fold<num>(0, (s, r) => s + DateTime.parse(r['ends_at'] as String).difference(DateTime.parse(r['starts_at'] as String)).inMinutes);
  return (
    requests: rows.where((r) => r['kind'] == 'customer').length,
    confirmed: count('confirmed') + count('completed'),
    rejected: count('rejected') + count('expired'),
    cancelled: count('cancelled'),
    hours: (minutes / 60 * 10).round() / 10,
    noShowRate: played.isEmpty ? 0 : (count('no_show') / played.length * 100).round(),
    value: played.where((r) => r['status'] != 'no_show').fold<num>(0, (s, r) => s + _num(r['price_total'])),
  );
}

Future<VenueReport> venueReport(String venueId) async {
  final since = DateTime.now().toUtc().subtract(const Duration(days: 30)).toIso8601String();
  final rows = await _db.from('bookings').select('status, kind, price_total, starts_at, ends_at').eq('venue_id', venueId).gte('starts_at', since);
  return summarizeBookings(rows);
}

Future<List<({String userId, String role, String name, String? avatar})>> venueStaff(String venueId) async {
  final rows = await _db
      .from('venue_staff')
      .select('user_id, role, profile:profiles!venue_staff_user_id_fkey(display_name, avatar_path)')
      .eq('venue_id', venueId);
  return [
    for (final r in rows)
      (
        userId: r['user_id'] as String,
        role: r['role'] as String? ?? 'staff',
        name: (r['profile'] as Map?)?['display_name'] as String? ?? '?',
        avatar: (r['profile'] as Map?)?['avatar_path'] as String?,
      ),
  ];
}

/// Members by name, to add to the staff (the site's search: a name fragment, wildcards removed).
Future<List<({String id, String name})>> searchMembers(String q, Set<String> exclude) async {
  final clean = q.trim().replaceAll(RegExp(r'[%_\\]'), '');
  if (clean.length < 2) return const [];
  final rows = await _db.from('profiles').select('id, display_name').ilike('display_name', '%$clean%').limit(8);
  return [
    for (final r in rows)
      if (!exclude.contains(r['id'])) (id: r['id'] as String, name: r['display_name'] as String? ?? ''),
  ];
}

/// A venue's details, as the form gives them.
class VenueInput {
  const VenueInput({
    required this.name,
    required this.cityId,
    this.areaId,
    this.description,
    this.address,
    this.latitude,
    this.longitude,
    this.phone,
    this.whatsapp,
    this.facilities = const [],
  });

  final String name, cityId;
  final String? areaId, description, address, phone, whatsapp;
  final double? latitude, longitude;
  final List<String> facilities;

  Map<String, dynamic> get params => {
    'p_name': name,
    'p_city_id': cityId,
    'p_area_id': areaId,
    'p_description': description,
    'p_address': address,
    'p_latitude': latitude,
    'p_longitude': longitude,
    'p_phone': phone,
    'p_whatsapp': whatsapp,
    'p_facilities': facilities,
  };
}

class BookingSettings {
  const BookingSettings({
    required this.autoConfirm,
    required this.bufferMinutes,
    required this.minNoticeMinutes,
    required this.maxAdvanceDays,
    required this.cancellationDeadlineHours,
    this.cancellationPolicy,
  });

  final bool autoConfirm;
  final int bufferMinutes, minNoticeMinutes, maxAdvanceDays, cancellationDeadlineHours;
  final String? cancellationPolicy;
}

/// The site answers with an error code; turned into a thrown error so the
/// screens handle both kinds of failure the same way.
Future<void> _site(Map<String, dynamic> body) async {
  final res = await siteApi('/api/app/booking', body, withSession: true);
  if (res.error != null) throw SiteError(res.error!);
}

abstract final class VenueActions {
  static Future<String> create(VenueInput v) async => '${await _db.rpc('create_venue', params: v.params)}';

  static Future<void> update(String id, VenueInput v, BookingSettings s) => _db.rpc(
    'update_venue',
    params: {
      'p_venue_id': id,
      ...v.params,
      // Bookings happen in the site and the app only.
      'p_booking_mode': 'platform',
      'p_auto_confirm': s.autoConfirm,
      'p_buffer_minutes': s.bufferMinutes,
      'p_min_notice_minutes': s.minNoticeMinutes,
      'p_max_advance_days': s.maxAdvanceDays,
      'p_cancellation_deadline_hours': s.cancellationDeadlineHours,
      'p_cancellation_policy': s.cancellationPolicy,
    },
  );

  static Future<void> requestVerification(String id) => _db.rpc('request_venue_verification', params: {'p_venue_id': id});

  static Future<void> upsertField(
    String venue, {
    String? id,
    required String name,
    required String surface,
    required List<String> formats,
    required bool covered,
    required bool lights,
    required num price,
    bool active = true,
  }) => _db.rpc(
    'upsert_venue_field',
    params: {
      'p_venue_id': venue,
      'p_field_id': id,
      'p_name': name,
      'p_surface': surface,
      'p_formats': formats,
      'p_is_covered': covered,
      'p_has_lights': lights,
      'p_price_per_hour': price,
      'p_is_active': id == null ? true : active,
    },
  );

  static Future<void> pricing(String field, List<ManagedRule> rules) => _db.rpc(
    'set_field_pricing_rules',
    params: {
      'p_field_id': field,
      'p_rules': [
        for (final r in rules) {'weekdays': r.weekdays, 'start_time': r.start, 'end_time': r.end, 'price_per_hour': r.price},
      ],
    },
  );

  static Future<void> hours(String venue, List<({int weekday, String opens, String closes})> hours) => _db.rpc(
    'set_venue_opening_hours',
    params: {
      'p_venue_id': venue,
      'p_hours': [
        for (final h in hours) {'weekday': h.weekday, 'opens': h.opens, 'closes': h.closes},
      ],
    },
  );

  static Future<void> deposit(String venue, String text) => _db.rpc('set_venue_deposit_instructions', params: {'p_venue_id': venue, 'p_instructions': text});

  static Future<void> addStaff(String venue, String user, String role) =>
      _db.rpc('add_venue_staff', params: {'p_venue_id': venue, 'p_user_id': user, 'p_role': role});

  static Future<void> removeStaff(String venue, String user) => _db.rpc('remove_venue_staff', params: {'p_venue_id': venue, 'p_user_id': user});

  // These two send WhatsApp messages: through the site, which sends them at once.
  static Future<void> decide(String booking, bool approve, [String? note]) =>
      _site({'op': 'decide', 'booking_id': booking, 'approve': approve, if (note != null && note.isNotEmpty) 'note': note});

  static Future<void> cancel(String booking, [String? reason]) =>
      _site({'op': 'cancel', 'booking_id': booking, if (reason != null && reason.isNotEmpty) 'reason': reason});

  static Future<void> refunded(String booking) => _db.rpc('mark_deposit_refunded', params: {'p_booking_id': booking});

  /// Takes bookings that are over out of the venue's records: one, or all of them.
  static Future<void> removeBookings(String venue, [String? booking]) => _db.rpc(
    'venue_remove_bookings',
    params: {
      'p_venue_id': venue,
      'p_ids': booking == null ? null : [booking],
    },
  );

  static Future<void> outcome(String booking, String status) => _db.rpc('mark_booking_outcome', params: {'p_booking_id': booking, 'p_status': status});

  static Future<void> manual(String field, {required String start, required int duration, required String kind, String? customerName, num? price}) => _db.rpc(
    'create_manual_booking',
    params: {
      'p_field_id': field,
      'p_start_local': start,
      'p_duration_minutes': duration,
      'p_kind': kind,
      'p_customer_name': customerName,
      'p_note': null,
      'p_price_total': price,
    },
  );
}
