import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/errors.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/data/venue_manage.dart';
import 'package:flutter_test/flutter_test.dart';

/// The site reads a deposit receipt before the booking holds its time (site
/// src/server/deposit-receipt.ts): the app says why one was refused, and the
/// venue's staff see why one was flagged.
void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  StaffBooking booking(Map<String, dynamic> extra) => StaffBooking({
    'id': 'b1',
    'status': 'requested',
    'starts_at': '2026-12-20T17:00:00Z',
    'ends_at': '2026-12-20T18:00:00Z',
    'deposit_status': 'reported',
    ...extra,
  });

  test('a flagged receipt carries its reasons to the staff', () {
    final b = booking({
      'deposit_check': 'flagged',
      'deposit_check_notes': ['amount_low', 'recipient_not_found'],
    });
    expect(b.depositCheck, 'flagged');
    expect(b.depositCheckNotes, ['amount_low', 'recipient_not_found']);
  });

  test('a booking from before receipts were read has no check', () {
    final b = booking({});
    expect(b.depositCheck, isNull);
    expect(b.depositCheckNotes, isEmpty);
  });

  test('every reason and refusal has its Arabic wording', () {
    for (final r in ['amount_low', 'recipient_not_found', 'date_old', 'date_future']) {
      expect(hasText('bookings.checkReasons.$r'), isTrue, reason: r);
    }
    for (final code in ['receipt_not_a_receipt', 'receipt_app_screen', 'receipt_rejected', 'receipt_reused', 'receipt_required', 'receipt_not_checked']) {
      final text = errorText(code);
      expect(text, isNot(st('errors.generic')), reason: code);
      expect(text, isNotEmpty);
    }
    expect(errorText('receipt_app_screen'), contains('صفحة الدفع'));
  });
}
