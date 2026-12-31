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

/// Hands a picture made in the app to the phone's share sheet (Instagram puts
/// it in a story from there). Null when shown, else why not.
Future<String?> sharePicture(BuildContext context, String path) async {
  final box = context.findRenderObject() as RenderBox?;
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path, mimeType: 'image/png')],
        sharePositionOrigin: box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
    return null;
  } catch (_) {
    return 'save_failed';
  }
}
