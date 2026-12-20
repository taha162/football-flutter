import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/errors.dart';
import 'package:al_malab/core/site_api.dart';
import 'package:al_malab/core/texts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// When the site fails, the member is told what really happened: a server that
/// crashed or ran out of time is not "no internet".
void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  test('the platform\'s own error page is a server error, not the connection', () {
    // What Vercel answers when a function runs out of time.
    final page = http.Response('An error occurred with your deployment\n\nFUNCTION_INVOCATION_TIMEOUT', 504);
    expect(siteJson(page), isNull);
    expect(siteJson(http.Response('{"error":"receipt_rejected"}', 422)), {'error': 'receipt_rejected'});
    expect(siteJson(http.Response('', 204)), isEmpty);
  });

  test('a slow answer and a lost connection are told apart', () {
    expect(siteFailure(TimeoutException('slow')), 'server_slow');
    expect(siteFailure(const SocketException('no route')), 'network');
    expect(errorText('server_error'), isNot(contains('الإنترنت')));
    expect(errorText('server_slow'), isNot(contains('الإنترنت')));
    expect(errorText('network'), contains('الإنترنت'));
  });
}
