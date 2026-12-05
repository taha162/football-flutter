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

  static Future<RemoteConfig?> load() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final res = await http.get(Uri.parse('$siteUrl/api/app/config'), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final url = json['supabaseUrl'] as String?;
        final key = json['supabaseAnonKey'] as String?;
        if (url != null && url.isNotEmpty && key != null && key.isNotEmpty) {
          await prefs.setString(_key, res.body);
          publicKey = key;
          return RemoteConfig(supabaseUrl: url, supabaseAnonKey: key);
        }
      }
    } catch (_) {
      // Offline: the last one known.
    }
    final saved = prefs.getString(_key);
    if (saved == null) return null;
    final json = jsonDecode(saved) as Map<String, dynamic>;
    publicKey = json['supabaseAnonKey'] as String;
    return RemoteConfig(supabaseUrl: json['supabaseUrl'] as String, supabaseAnonKey: publicKey!);
  }
}
