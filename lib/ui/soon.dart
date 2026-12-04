import 'package:material_ui/material_ui.dart';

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
