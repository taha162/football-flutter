import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/links.dart';
import '../core/theme.dart';

/// A page this first Flutter version doesn't have yet: said plainly, rather
/// than a button that does nothing.
void showSoon(BuildContext context, [String what = 'هذه الصفحة']) {
  final c = context.colors;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 110),
        backgroundColor: c.ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        content: Text(
          '$what في المرحلة القادمة من نسخة فلاتر.',
          style: TextStyle(fontFamily: Fonts.text, color: c.bg, fontWeight: FontWeight.w600),
        ),
      ),
    );
}

/// Opens a screen of the app, or says «قريباً» when this version doesn't
/// have it yet (never a route that leads nowhere).
Future<Object?> openScreen(BuildContext context, String route, {Object? extra}) async {
  if (screenBuilt(route)) return GoRouter.of(context).push(route, extra: extra);
  showSoon(context);
  return null;
}
