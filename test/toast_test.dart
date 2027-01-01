import 'package:al_malab/core/theme.dart';
import 'package:al_malab/ui/toast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a message that comes as the one before it leaves takes its place', (t) async {
    late BuildContext page;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.darkPalette),
        home: Builder(
          builder: (context) {
            page = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    showToast(page, 'الأولى', duration: const Duration(seconds: 1));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    // Its time is over and it is on its way out, by a hair.
    await t.pump(const Duration(milliseconds: 501));
    await t.pump(const Duration(milliseconds: 239));
    // The next one comes in the very frame that ends it.
    t.binding.addPostFrameCallback((_) {});
    showToast(page, 'الثانية', duration: const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 20));
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
    expect(find.text('الأولى'), findsNothing);
    expect(find.text('الثانية'), findsOneWidget);
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect(find.text('الثانية'), findsNothing);
  });
}
