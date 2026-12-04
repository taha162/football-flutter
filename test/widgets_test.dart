import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/features/auth/sign_in_screen.dart';
import 'package:al_malab/ui/glass_tab_bar.dart';
import 'package:al_malab/ui/match_card.dart';
import 'package:al_malab/ui/scoreboard.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) => ProviderScope(
  child: MaterialApp(
    theme: buildTheme(brightness == Brightness.light ? Palette.light : Palette.darkPalette),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Scaffold(body: child),
  ),
);

final _match = MatchCard.fromJson({
  'id': 'm1',
  'title': 'مباراة الخميس',
  'status': 'open',
  'starts_at': DateTime.now().toUtc().add(const Duration(days: 2, hours: 3)).toIso8601String(),
  'format': '6v6',
  'total_players': 12,
  'reserved_spots': 0,
  'confirmed_count': 10,
  'price_per_player': 3000,
  'venue': {'id': 'v', 'name': 'ملعب النخيل'},
});

void main() {
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  testWidgets('sign-in: one field, the button waits for both', (tester) async {
    await tester.pumpWidget(_wrap(const SignInScreen()));
    await tester.pumpAndSettle();
    expect(find.text('رقم واتساب أو البريد الإلكتروني'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).first, 'ali@example.com');
    await tester.pump();
    final button = find.text('تسجيل الدخول');
    expect(button, findsOneWidget);
    // Still disabled without a password: pressing does nothing (no sign-in attempt).
    await tester.tap(button);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a match ticket: places left in amber near the end, the price', (tester) async {
    await tester.pumpWidget(
      _wrap(
        SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: MatchTicketCard(match: _match),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('مباراة الخميس'), findsOneWidget);
    expect(find.text('آخر مكانين!'), findsOneWidget);
    expect(find.text('3,000 د.ع'), findsOneWidget);
  });

  testWidgets('the scoreboard counts down in days, in both themes', (tester) async {
    for (final b in Brightness.values) {
      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(
            child: Scoreboard(match: _match, faces: const [], kicker: 'مباراتك القادمة'),
          ),
          brightness: b,
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('مباراتك القادمة'), findsOneWidget);
      expect(find.text('يومان'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    // Let the board's timers go.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the tab bar marks the chosen tab and reports taps', (tester) async {
    var chosen = 0;
    await tester.pumpWidget(
      _wrap(
        Align(
          alignment: Alignment.bottomCenter,
          child: StatefulBuilder(
            builder: (context, set) => GlassTabBar(
              items: const [
                TabItem(label: 'الرئيسية', icon: Icons.home_outlined, activeIcon: Icons.home),
                TabItem(label: 'الرسائل', icon: Icons.chat_outlined, activeIcon: Icons.chat, badge: 3),
              ],
              index: chosen,
              onSelect: (i) => set(() => chosen = i),
            ),
          ),
        ),
      ),
    );
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.text('الرسائل'));
    await tester.pumpAndSettle();
    expect(chosen, 1);
  });
}
