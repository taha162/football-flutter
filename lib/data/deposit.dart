import 'dart:async';
import 'dart:math';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/image_clean.dart';
import '../core/site_api.dart';
import '../core/upload.dart';

SupabaseClient get _db => Supabase.instance.client;

/// How a venue takes its deposit: a card to transfer to (with the holder's
/// name), and/or a Zain Cash wallet with its QR picture. Set by the venue's
/// owners and managers (set_venue_deposit_methods); shown to whoever books.
class DepositMethods {
  const DepositMethods({this.card, this.holder, this.zainCash, this.qrPath});

  factory DepositMethods.fromJson(Map<String, dynamic> j) => DepositMethods(
    card: j['deposit_card_number'] as String?,
    holder: j['deposit_card_holder'] as String?,
    zainCash: j['deposit_zaincash_number'] as String?,
    qrPath: j['deposit_qr_path'] as String?,
  );

  final String? card, holder, zainCash, qrPath;

  bool get hasCard => (card ?? '').isNotEmpty;
  bool get hasZainCash => (zainCash ?? '').isNotEmpty || (qrPath ?? '').isNotEmpty;
  bool get any => hasCard || hasZainCash;
}

/// A venue's deposit methods, or null where the database doesn't have them
/// yet (the screens then show the written instructions, as before).
Future<DepositMethods?> loadDepositMethods(String venueId) async {
  try {
    final r = await _db
        .from('venues')
        .select('deposit_card_number, deposit_card_holder, deposit_zaincash_number, deposit_qr_path')
        .eq('id', venueId)
        .maybeSingle();
    return r == null ? null : DepositMethods.fromJson(r);
  } catch (_) {
    return null;
  }
}

Future<void> saveDepositMethods(String venueId, {String? card, String? holder, String? zainCash, String? qrPath}) => _db.rpc(
  'set_venue_deposit_methods',
  params: {'p_venue_id': venueId, 'p_card_number': card, 'p_card_holder': holder, 'p_zaincash_number': zainCash, 'p_qr_path': qrPath},
);

/// A random UUID (the stored file's name).
String newFileId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

({String ext, String type}) _kind(XFile file) {
  final name = file.name.toLowerCase();
  if (name.endsWith('.png')) return (ext: 'png', type: 'image/png');
  if (name.endsWith('.webp')) return (ext: 'webp', type: 'image/webp');
  return (ext: 'jpg', type: 'image/jpeg');
}

/// Stores [file] in [bucket] under [folder] with a new name; returns its path.
Future<String> _store(String bucket, String folder, XFile file) async {
  final k = _kind(file);
  final path = '$folder/${newFileId()}.${k.ext}';
  await _db.storage
      .from(bucket)
      .uploadBinary(
        path,
        // A receipt photographed on the phone: stored without where it was taken.
        k.ext == 'jpg' ? cleanJpeg(await file.readAsBytes()) : await file.readAsBytes(),
        fileOptions: FileOptions(contentType: k.type, cacheControl: '31536000'),
      );
  return path;
}

/// The venue's Zain Cash QR picture (owners and managers only).
Future<String> uploadDepositQr(String venueId, XFile file) => _store('venue-deposit-qr', venueId, file);

/// The member's screenshot of the transfer, read on the site's server before
/// the booking holds its time (/api/app/deposit): not a receipt, or one sent
/// for another booking, and nothing is kept. Fails with a [SiteError] whose
/// code names why (receipt_not_a_receipt, receipt_app_screen, receipt_reused…).
Future<void> submitDeposit(String bookingId, XFile receipt, {String? reference}) => _sendReceipt({'booking_id': bookingId}, receipt, reference);

/// A time to book: what the site needs to make the booking.
typedef BookingSlot = ({String fieldId, String start, int minutes, String? matchId});

/// The same, for a booking not made yet: the site reads the receipt first and
/// books only when it is one, so a wrong picture books nothing and tells the
/// venue nothing.
Future<void> bookWithReceipt(BookingSlot slot, XFile receipt, {String? reference}) =>
    _sendReceipt({'field_id': slot.fieldId, 'start': slot.start, 'duration': '${slot.minutes}', 'match_id': ?slot.matchId}, receipt, reference);

Future<void> _sendReceipt(Map<String, String> booking, XFile receipt, String? reference) async {
  final typed = reference?.trim() ?? '';
  final res = await siteUpload('/api/app/deposit', field: 'receipt', file: receipt, fields: {...booking, if (typed.isNotEmpty) 'reference': typed});
  if (res.ok) return;
  final reasons = res.data['reasons'];
  // A picture that isn't a receipt: say which kind it was.
  if (res.error == 'receipt_rejected' && reasons is List && reasons.isNotEmpty) throw SiteError('receipt_${reasons.first}');
  throw SiteError(res.error ?? 'generic');
}

/// The old way, kept for venues without methods: a reference typed in.
Future<void> reportDeposit(String bookingId, String reference) =>
    _db.rpc('report_booking_deposit', params: {'p_booking_id': bookingId, 'p_reference': reference.trim()});

/// The same, for a booking not made yet: made, then reported. Withdrawn if
/// the reference isn't taken.
Future<void> bookWithReference(BookingSlot slot, String reference) async {
  final res = await siteApi('/api/app/booking', {
    'op': 'request',
    'field_id': slot.fieldId,
    'start': slot.start,
    'duration': slot.minutes,
    'match_id': ?slot.matchId,
  }, withSession: true);
  final id = (res.data['data'] as Map?)?['booking_id'] as String?;
  if (!res.ok || id == null) throw SiteError(res.error ?? 'generic');
  try {
    await reportDeposit(id, reference);
  } catch (_) {
    unawaited(siteApi('/api/app/booking', {'op': 'cancel', 'booking_id': id}, withSession: true));
    rethrow;
  }
}

/// A short-lived link to a receipt (only its sender and the venue's staff may open it).
Future<String?> receiptUrl(String path) async {
  try {
    return await _db.storage.from('deposit-receipts').createSignedUrl(path, 3600);
  } catch (_) {
    return null;
  }
}

/// The receipt of a booking, for its venue's staff: a short-lived link, or
/// null when the member sent only a reference (or the database doesn't
/// keep receipts yet).
Future<String?> bookingReceiptUrl(String bookingId) async {
  try {
    final r = await _db.from('bookings').select('deposit_receipt_path').eq('id', bookingId).maybeSingle();
    final path = r?['deposit_receipt_path'] as String?;
    return path == null ? null : await receiptUrl(path);
  } catch (_) {
    return null;
  }
}
