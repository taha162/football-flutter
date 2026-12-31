import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:al_malab/core/links.dart';
import 'package:al_malab/core/site_api.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/data/deposit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A new booking paid on the deposit page: the site reads the receipt first
/// and makes the booking itself, so a wrong picture leaves no booking behind
/// (the venue was told of one, then of its cancelling, each time).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <({String path, String body})>[];
  var answer = http.Response('{"ok":true}', 200);
  const slot = (fieldId: 'f1', start: '2026-12-31 22:00', minutes: 60, matchId: null);
  final picture = XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'receipt.png');

  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test', httpClient: MockClient((_) async => http.Response('null', 200)));
  });
  setUp(asked.clear);

  Future<T> onSite<T>(Future<T> Function() run) => http.runWithClient(
    run,
    () => MockClient((r) async {
      asked.add((path: r.url.path, body: latin1.decode(r.bodyBytes)));
      return answer;
    }),
  );

  test('the receipt goes with the time to book, in one request', () async {
    answer = http.Response('{"ok":true,"booking_id":"b1"}', 200, headers: {'content-type': 'application/json'});
    await onSite(() => bookWithReceipt(slot, picture, reference: ' 123 '));
    expect(asked.map((a) => a.path), ['/api/app/deposit']);
    for (final (name, value) in [('field_id', 'f1'), ('start', '2026-12-31 22:00'), ('duration', '60'), ('reference', '123')]) {
      expect(asked.single.body, contains('name="$name"\r\n\r\n$value\r\n'));
    }
    expect(asked.single.body, isNot(contains('booking_id')));
    expect(asked.single.body, isNot(contains('match_id')));
  });

  test('a picture that is not a receipt: said why, and no booking is asked for or cancelled', () async {
    answer = http.Response('{"error":"receipt_rejected","reasons":["not_a_receipt"]}', 422, headers: {'content-type': 'application/json'});
    await expectLater(onSite(() => bookWithReceipt(slot, picture)), throwsA(isA<SiteError>().having((e) => e.code, 'code', 'receipt_not_a_receipt')));
    expect(asked.map((a) => a.path), ['/api/app/deposit']);
  });

  test('a booking already made sends its receipt as before', () async {
    answer = http.Response('{"ok":true}', 200, headers: {'content-type': 'application/json'});
    await onSite(() => submitDeposit('b1', picture));
    expect(asked.single.path, '/api/app/deposit');
    expect(asked.single.body, contains('name="booking_id"\r\n\r\nb1\r\n'));
  });

  test("a notice in the list names the day itself, as the one on the phone does", () {
    final text = notificationText('booking_awaiting_deposit', {'user_name': 'علي', 'venue_name': 'الاندلس', 'starts_at': '2026-12-31T19:00:00Z'});
    expect(text, 'حجز علي في الاندلس يوم الخميس 31/12/2026، 10:00\u00A0م. الوقت محجوز له حتى يرسل العربون.');
  });
}
