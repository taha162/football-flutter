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
    final json = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
    final field = json['field'];
    return SiteResult(
      json,
      error: json['error'] as String? ?? (res.statusCode >= 500 ? 'generic' : null),
      fieldName: field is Map ? field['name'] as String? : null,
      fieldError: field is Map ? field['error'] as String? : null,
    );
  } catch (_) {
    return const SiteResult({}, error: 'network');
  }
}

/// A site call that failed, carrying the site's error code (thrown where a
/// screen handles site and database failures the same way).
class SiteError implements Exception {
  const SiteError(this.code);

  final String code;

  @override
  String toString() => code;
}

/// A site endpoint said no: its error code, for errorText.
class SiteFailure implements Exception {
  const SiteFailure(this.code);
  final String code;
}
