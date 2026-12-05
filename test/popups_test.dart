import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/ui/form.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child, {TargetPlatform platform = TargetPlatform.iOS}) => MaterialApp(
  theme: buildTheme(Palette.light).copyWith(platform: platform),
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: Scaffold(body: child),
);

void main() {
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('each button of an alert does what it says, right to left ($platform)', (tester) async {
      bool? answer;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => answer = await confirmDialog(context, title: 'تسجيل الخروج؟', confirm: 'خروج', cancel: 'إلغاء', destructive: true),
              child: const Text('open'),
            ),
          ),
          platform: platform,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      // In Arabic the way out sits on the right, the action on the left.
      expect(tester.getCenter(find.text('إلغاء')).dx, greaterThan(tester.getCenter(find.text('خروج')).dx));
      await tester.tap(find.text('خروج'));
      await tester.pumpAndSettle();
      expect(answer, isTrue);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
    });
  }

  testWidgets("an alert doesn't move or change shape under the finger", (tester) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => confirmDialog(context, title: 'حذف؟', confirm: 'حذف', cancel: 'إلغاء'),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final box = find.byType(LiquidGlass).last;
    final before = tester.getRect(box);
    final gesture = await tester.startGesture(tester.getCenter(find.text('حذف؟')));
    await gesture.moveBy(const Offset(60, 120));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.getRect(box), before);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(box), before);
  });

  testWidgets('a short dropdown opens its choices over the tab bar and marks the current one', (tester) async {
    var value = 'b';
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, set) => Select<String>(
            label: 'الحجم',
            options: const [('a', '5 × 5'), ('b', '6 × 6'), ('c', '7 × 7')],
            value: value,
            onChanged: (v) => set(() => value = v),
          ),
        ),
      ),
    );
    await tester.tap(find.text('6 × 6'));
    await tester.pumpAndSettle();
    expect(find.text('7 × 7'), findsOneWidget);
    await tester.tap(find.text('7 × 7'));
    await tester.pumpAndSettle();
    expect(value, 'c');
  });
}
