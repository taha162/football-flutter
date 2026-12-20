import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';

/// What a site endpoint answered: its JSON, or an error code the texts know.
class SiteResult {
  const SiteResult(this.data, {this.error, this.fieldName, this.fieldError});

  final Map<String, dynamic> data;
  final String? error;
  final String? fieldName;
  final String? fieldError;

  bool get ok => error == null;
}

/// The site's endpoints for the app (`/api/app/…`): JSON in, JSON out; the
/// member's session as a bearer token when [withSession].
Future<SiteResult> siteApi(String path, Map<String, dynamic> body, {bool withSession = false}) async {
  final headers = {'Content-Type': 'application/json', 'Accept': 'application/json'};
  if (withSession) {
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    if (token != null) headers['Authorization'] = 'Bearer $token';
  }
  try {
    final res = await http.post(Uri.parse('$siteUrl$path'), headers: headers, body: jsonEncode(body)).timeout(const Duration(seconds: 20));
    final json = siteJson(res);
    if (json == null) return const SiteResult({}, error: 'server_error');
    final field = json['field'];
    return SiteResult(
      json,
      error: json['error'] as String? ?? (res.statusCode >= 500 ? 'generic' : null),
      fieldName: field is Map ? field['name'] as String? : null,
      fieldError: field is Map ? field['error'] as String? : null,
    );
  } catch (e) {
    return SiteResult({}, error: siteFailure(e));
  }
}

/// The JSON a site endpoint answered, or null when the answer isn't JSON: the
/// hosting platform's own error page (a function that crashed or ran out of
/// time), which is the site's fault, not the phone's connection.
Map<String, dynamic>? siteJson(http.Response res) {
  if (res.body.isEmpty) return <String, dynamic>{};
  try {
    final v = jsonDecode(res.body);
    return v is Map<String, dynamic> ? v : null;
  } catch (_) {
    return null;
  }
}

/// Why a call to the site failed, honestly: it took too long, or the phone
/// couldn't reach it at all. Only the second is the member's connection.
String siteFailure(Object error) => error is TimeoutException ? 'server_slow' : 'network';

/// A site call that failed, carrying the site's error code (thrown where a
/// screen handles site and database failures the same way).
class SiteError implements Exception {
  const SiteError(this.code);

  final String code;

  @override
  String toString() => code;
}
