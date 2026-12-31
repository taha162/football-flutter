import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/features/auth/sign_in_screen.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:al_malab/ui/glass_tab_bar.dart';
import 'package:al_malab/ui/icons.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:al_malab/ui/match_card.dart';
import 'package:al_malab/ui/media_player.dart';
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
    expect(find.text('3,000\u00A0د.ع'), findsOneWidget);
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

  testWidgets('sign-in: the login field keeps the letters keyboard after a digit', (tester) async {
    await tester.pumpWidget(_wrap(const SignInScreen()));
    await tester.pumpAndSettle();
    TextField login() => tester.widget<TextField>(find.byType(TextField).first);
    expect(login().keyboardType, TextInputType.emailAddress);
    await tester.enterText(find.byType(TextField).first, '0770');
    await tester.pump();
    expect(login().keyboardType, TextInputType.emailAddress);
    await tester.enterText(find.byType(TextField).first, '07701234567@example.com');
    await tester.pump();
    expect(login().keyboardType, TextInputType.emailAddress);
  });

  testWidgets('on a tablet the page sits in a readable column in the middle', (tester) async {
    tester.view.physicalSize = const Size(1366, 1024) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    late Size seen;
    await tester.pumpWidget(
      _wrap(
        Readable(
          child: Builder(
            builder: (context) {
              seen = MediaQuery.sizeOf(context);
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    expect(seen.width, readableWidth);
    expect(tester.getTopLeft(find.byType(SizedBox).last).dx, (1366 - readableWidth) / 2);
  });

  testWidgets('the glass bar shows its title once the page scrolls under it', (tester) async {
    await tester.pumpWidget(
      _wrap(
        CustomScrollView(
          slivers: [
            const SliverGlassBar(title: 'المباريات'),
            SliverList.list(children: [for (var i = 0; i < 30; i++) SizedBox(height: 100, child: Text('row $i'))]),
          ],
        ),
      ),
    );
    double titleOpacity() => tester.widget<Opacity>(find.ancestor(of: find.text('المباريات'), matching: find.byType(Opacity)).first).opacity;
    expect(titleOpacity(), 0);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pump();
    expect(titleOpacity(), 1);
    expect(find.text('المباريات').hitTestable(), findsOneWidget);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(titleOpacity(), 0);
  });

  testWidgets('a picture opened full screen can be saved to the photos, or not where saving makes no sense', (tester) async {
    for (final saveable in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Palette.darkPalette),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openImage(context, 'https://example.invalid/p.jpg', saveable: saveable),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byIcon(PhBold.x), findsOneWidget);
      expect(find.byIcon(PhBold.downloadSimple), saveable ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
