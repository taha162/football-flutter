import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/glass.dart';

/// This version, as the member sees it ("1.0.0", from pubspec.yaml; CI sets
/// it). Empty on a build made by hand.
const appVersion = String.fromEnvironment('APP_VERSION');

/// This build's number, made from the version ([buildOfVersion]): what the
/// admins' notice compares. Older builds carried the minute they were made
/// (about 29.9 million); a version's number is always above them, so those
/// phones are told of a new version too. 0 on a build made by hand: never asked.
const appBuild = int.fromEnvironment('APP_BUILD');

/// "1.2.3" → 40010203 (each part 0 to 99), or null when it isn't a version.
int? buildOfVersion(String version) {
  final m = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{1,2})$').firstMatch(version.trim());
  if (m == null) return null;
  return 40000000 + int.parse(m[1]!) * 10000 + int.parse(m[2]!) * 100 + int.parse(m[3]!);
}

/// 40010203 → "1.2.3"; null for an older build's number.
String? versionOfBuild(int build) {
  if (build < 40000000 || build > 40999999) return null;
  final code = build - 40000000;
  return '${code ~/ 10000}.${code ~/ 100 % 100}.${code % 100}';
}

const _snoozeKey = 'update.snoozed';

/// The admins' notice that a new version is out (the site's `app.update`
/// setting, …0058): shown when the app opens to anyone whose build is older,
/// with "update" (to the link for this phone) and "remind me later" (not
/// again until tomorrow).
Future<void> checkAppUpdate(BuildContext Function() contextOf, {DateTime? now}) async {
  if (kIsWeb || appBuild == 0 || _asking) return;
  _asking = true;
  try {
    final row = await Supabase.instance.client.from('platform_settings').select('value').eq('key', 'app.update').maybeSingle();
    final v = row?['value'];
    if (v is! Map || v['active'] != true) return;
    final build = (v['build'] as num?)?.toInt() ?? 0;
    if (build <= appBuild) return;
    final url = (defaultTargetPlatform == TargetPlatform.iOS ? v['ios_url'] : v['android_url']) as String? ?? '';
    final link = Uri.tryParse(url);
    if (link == null || link.scheme != 'https') return;
    final prefs = await SharedPreferences.getInstance();
    final today = (now ?? DateTime.now()).toIso8601String().substring(0, 10);
    if (prefs.getString(_snoozeKey) == '$today|$build') return;
    final context = contextOf();
    if (!context.mounted) return;
    final chosen = await showGlassAlert(
      context,
      title: (v['title'] as String?)?.trim().isNotEmpty == true ? v['title'] as String : 'نسخة جديدة من التطبيق',
      message: (v['body'] as String?)?.trim(),
      actions: const [GlassAction('ذكّرني لاحقًا'), GlassAction('تحديث')],
    );
    if (chosen == 1) {
      await launchUrl(link, mode: LaunchMode.externalApplication);
    } else {
      await prefs.setString(_snoozeKey, '$today|$build');
    }
  } catch (_) {
    // Offline, or the setting isn't there yet: nothing to say.
  } finally {
    _asking = false;
  }
}

/// One notice at a time (at the opening, or live when the admins publish one).
bool _asking = false;
