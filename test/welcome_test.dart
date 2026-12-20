import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/welcome/welcome_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The welcome, the first time the app opens: the site's scenes in turn,
/// permissions asked only on a tap, then sign up or sign in, once.
/// Lets the page turn play out frame by frame (the welcome's glow and sheen never settle).
Future<void> steps(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  Future<GoRouter> pump(WidgetTester tester) async {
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
        theme: buildTheme(Palette.darkPalette),
        builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    return router;
  }

  testWidgets('the scenes follow one another to the end, and signing up marks it seen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await Welcome.load();
    expect(Welcome.seen, isFalse);
    await pump(tester);
    expect(find.text('مباراتك'), findsOneWidget); // the title comes word by word

    for (final title in ['مباريات تبحث عن لاعبين.', 'ابنِ تشكيلتك، مركزًا بعد مركز.', 'اعثر على ملعبك.', 'حين تبقى الأضواء مشتعلة أطول.', 'خلّك على اطلاع.']) {
      await tester.tap(find.bySemanticsLabel('التالي'));
      await steps(tester);
      expect(find.text(title.split(' ').first), findsOneWidget);
    }
    // Permissions are explained and only asked for on a tap.
    expect(find.text('الإشعارات'), findsOneWidget);
    expect(find.text('الموقع'), findsOneWidget);
    expect(find.text('اسمح'), findsNWidgets(2));

    await tester.tap(find.bySemanticsLabel('التالي'));
    await steps(tester);
    expect(find.text('بانتظارك.'), findsOneWidget);
    await tester.tap(find.text('أنشئ حسابًا مجانيًا'));
    await tester.pumpAndSettle();
    expect(find.text('sign-up page'), findsOneWidget);
    expect(Welcome.seen, isTrue);
    expect((await SharedPreferences.getInstance()).getBool('welcome_seen'), isTrue);
  });

  testWidgets('skip goes to the permissions, then on to sign in', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await Welcome.load();
    await pump(tester);
    await tester.tap(find.text('تخطَّ'));
    await steps(tester);
    expect(find.text('خلّك'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('التالي'));
    await steps(tester);
    await tester.tap(find.text('عندي حساب؟ سجّل الدخول'));
    await tester.pumpAndSettle();
    expect(find.text('sign-in page'), findsOneWidget);
  });

  test('a phone that has seen it never sees it again', () async {
    SharedPreferences.setMockInitialValues({'welcome_seen': true});
    await Welcome.load();
    expect(Welcome.seen, isTrue);
  });
}
