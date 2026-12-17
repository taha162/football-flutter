import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/glass.dart';

/// This build's number (CI sets it: minutes since 1970 at the commit, the
/// same on Android and iPhone). 0 on a build made by hand: never asked.
const appBuild = int.fromEnvironment('APP_BUILD');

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
