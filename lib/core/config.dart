import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// The site the app belongs to. Its endpoints for the app live under
/// `/api/app/…`; a test build points elsewhere with
/// `--dart-define=SITE_URL=https://…`.
const String siteUrl = String.fromEnvironment('SITE_URL', defaultValue: 'https://al-malab.vercel.app');

/// Where the database is, asked of the site when the app opens
/// (`/api/app/config`, the same endpoint the React Native app uses), and kept
/// for the next opening without a connection. Only public values come back.
class RemoteConfig {
  const RemoteConfig({required this.supabaseUrl, required this.supabaseAnonKey});

  final String supabaseUrl;
  final String supabaseAnonKey;

  static const _key = 'malaab.config';

  /// The public key of the last config loaded (storage uploads send it).
  static String? publicKey;

  /// The last config known opens the app at once (no wait on the network at
  /// launch); the site is asked again behind it, for the next launch. Only
  /// the very first launch waits for the site.
  static Future<RemoteConfig?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = _parse(prefs.getString(_key));
    if (saved != null) {
      publicKey = saved.supabaseAnonKey;
      unawaited(_fetch(prefs));
      return saved;
    }
    return _fetch(prefs);
  }

  /// Whether an earlier start left one here (only the very first has none).
  static Future<bool> get known async => _parse((await SharedPreferences.getInstance()).getString(_key)) != null;

  static RemoteConfig? _parse(String? body) {
    if (body == null) return null;
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      final url = json['supabaseUrl'] as String?;
      final key = json['supabaseAnonKey'] as String?;
      if (url == null || url.isEmpty || key == null || key.isEmpty) return null;
      return RemoteConfig(supabaseUrl: url, supabaseAnonKey: key);
    } catch (_) {
      return null;
    }
  }

  static Future<RemoteConfig?> _fetch(SharedPreferences prefs) async {
    try {
      final res = await http.get(Uri.parse('$siteUrl/api/app/config'), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 12));
      final config = res.statusCode == 200 ? _parse(res.body) : null;
      if (config != null) {
        await prefs.setString(_key, res.body);
        publicKey ??= config.supabaseAnonKey;
      }
      return config;
    } catch (_) {
      // Offline.
      return null;
    }
  }
}
