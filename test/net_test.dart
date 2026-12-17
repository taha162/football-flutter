import 'dart:async';
import 'dart:math';

import 'package:al_malab/core/net.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  SteadyClient client(MockClientHandler handler, {Duration read = const Duration(seconds: 15)}) =>
      SteadyClient(inner: MockClient(handler), readLimit: read, backoff: const Duration(milliseconds: 1), random: Random(1));

  test('a read the gateway refused is asked again, then succeeds', () async {
    var calls = 0;
    final c = client((req) async {
      calls++;
      return calls < 3 ? http.Response('busy', 503) : http.Response('[]', 200);
    });
    final res = await c.get(Uri.parse('https://db.example/rest/v1/venues'));
    expect(res.statusCode, 200);
    expect(calls, 3);
  });

  test('a read gives up after two retries and says what happened', () async {
    var calls = 0;
    final c = client((req) async {
      calls++;
      return http.Response('busy', 503);
    });
    final res = await c.get(Uri.parse('https://db.example/rest/v1/venues'));
    expect(res.statusCode, 503);
    expect(calls, 3);
  });

  test('a read that hangs times out, is tried again, then fails', () async {
    var calls = 0;
    final c = client((req) {
      calls++;
      return Completer<http.Response>().future;
    }, read: const Duration(milliseconds: 20));
    await expectLater(c.get(Uri.parse('https://db.example/rest/v1/venues')), throwsA(isA<TimeoutException>()));
    expect(calls, 3);
  });

  test('a write is never repeated', () async {
    var calls = 0;
    final c = client((req) async {
      calls++;
      return http.Response('busy', 503);
    });
    final res = await c.post(Uri.parse('https://db.example/rest/v1/rpc/book'), body: '{}');
    expect(res.statusCode, 503);
    expect(calls, 1);
  });

  test('the wait doubles each time, with a random spread of up to half', () {
    final c = SteadyClient(inner: MockClient((_) async => http.Response('', 200)), random: Random(7));
    for (final (attempt, base) in [(1, 400), (2, 800), (3, 1600)]) {
      final ms = c.delayFor(attempt).inMilliseconds;
      expect(ms, inInclusiveRange(base, base + base ~/ 2));
    }
  });
}
