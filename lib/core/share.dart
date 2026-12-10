import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'config.dart';

/// Shares a page of the site (a venue, a match, a tournament) through the
/// phone's own share sheet; anyone with the app opens it in the app.
Future<void> shareLink(BuildContext context, {required String path, required String title}) async {
  final url = '$siteUrl/ar$path';
  final box = context.findRenderObject() as RenderBox?;
  try {
    await SharePlus.instance.share(
      ShareParams(text: '$title\n$url', subject: title, sharePositionOrigin: box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size),
    );
  } catch (_) {}
}
