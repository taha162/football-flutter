import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/welcome/welcome_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lets the animations play out frame by frame (the welcome's float never settles).
Future<void> steps(WidgetTester tester, [int n = 25]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The welcome, the first time the app opens: the opening, then the slogan,
/// the player and the buttons; it is seen once.
void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  Future<void> pump(WidgetTester tester, {Palette palette = Palette.light}) async {
    tester.view.physicalSize = const Size(393 * 3, 852 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/welcome',
      routes: [
        GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
        GoRoute(
          path: '/sign-up',
          builder: (_, _) => const Scaffold(body: Text('sign-up page')),
        ),
        GoRoute(
          path: '/sign-in',
          builder: (_, _) => const Scaffold(body: Text('sign-in page')),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        theme: buildTheme(palette),
        builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
    );
  }

  testWidgets('the opening, the pages about the app, then the welcome with the slogan; «أنشئ حسابًا» marks it seen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await Welcome.load();
    expect(Welcome.seen, isFalse);
    await pump(tester);
    await steps(tester, 10);
    expect(find.text('أنشئ حسابًا'), findsNothing); // still the opening
    await steps(tester, 45);
    // What the app does, page by page; the last button opens out into «يلا نبدأ».
    expect(find.text('لگي مباراة قريبة عليك'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('التالي'));
    await steps(tester, 8);
    expect(find.text('احجز ملعبك بدقيقة'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('التالي'));
    await steps(tester, 8);
    expect(find.text('سوّي فريقك وتحدّى'), findsOneWidget);
    await tester.tap(find.text('يلا نبدأ'));
    await steps(tester, 15);
    expect(find.text(slogan.$1), findsOneWidget);
    expect(find.text(slogan.$2), findsOneWidget);
    expect(find.text('مباريات قريبة'), findsOneWidget);
    // The owner's side of the switch shows what the app does for a venue.
    await tester.tap(find.text('عندي ملعب'));
    await steps(tester, 8);
    expect(find.text('استقبل الحجوزات'), findsOneWidget);
    await tester.tap(find.text('أنشئ حسابًا'));
    await steps(tester, 5);
    expect(find.text('sign-up page'), findsOneWidget);
    expect(Welcome.seen, isTrue);
    expect((await SharedPreferences.getInstance()).getBool('welcome_seen'), isTrue);
  });

  testWidgets('a tap skips the opening, «تخطَّ» the pages; sign in from the welcome', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await Welcome.load();
    await pump(tester, palette: Palette.darkPalette);
    await steps(tester, 3);
    await tester.tapAt(const Offset(200, 400));
    await steps(tester, 15);
    // Skip the pages about the app.
    await tester.tap(find.text('تخطَّ'));
    await steps(tester, 15);
    await tester.tap(find.text('عندك حساب؟ سجّل الدخول', findRichText: true));
    await steps(tester, 5);
    expect(find.text('sign-in page'), findsOneWidget);
  });

  test('a phone that has seen it never sees it again', () async {
    SharedPreferences.setMockInitialValues({'welcome_seen': true});
    await Welcome.load();
    expect(Welcome.seen, isTrue);
  });
}
