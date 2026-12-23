import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/links.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/auth/account_flow.dart';
import 'package:al_malab/ui/form.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _id = '0b5c1e2a-1111-4222-8333-944455556666';

/// A screen on a small phone and an iPad, as iPhone and as Android, light and dark: nothing may overflow.
Future<void> _everywhere(WidgetTester tester, Widget Function() page) async {
  addTearDown(tester.view.reset);
  for (final size in const [Size(360, 740), Size(1024, 1366)]) {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
      for (final palette in [Palette.light, Palette.darkPalette]) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildTheme(palette).copyWith(platform: platform),
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: Readable(child: page()),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: '$size $platform ${palette.brightness}');
      }
    }
  }
  await tester.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  group('notification links', () {
    test('each opens the same place as on the site', () {
      expect(screenFor(notificationHref('match_reminder', {'match_id': _id})), '/match/$_id');
      expect(screenFor(notificationHref('new_message', {'conversation_id': _id})), '/chat/$_id');
      expect(screenFor(notificationHref('friend_request', {})), '/friends');
      expect(screenFor(notificationHref('booking_confirmed', {'venue_id': _id})), '/bookings');
      expect(screenFor(notificationHref('booking_requested', {'venue_id': _id})), '/manage/venue/$_id');
      expect(screenFor(notificationHref('booking_cancelled', {'venue_id': _id, 'by': 'customer'})), '/manage/venue/$_id');
      expect(screenFor(notificationHref('team_join_request', {'team_id': _id})), '/team-manage/$_id');
      expect(screenFor(notificationHref('team_invitation', {'team_id': _id})), '/team/$_id');
      expect(screenFor(notificationHref('email_changed', {})), '/settings');
      expect(screenFor('/ar/venues/$_id?x=1'), '/venue/$_id');
      expect(screenFor('/somewhere-else'), '/');
    });

    test('only built screens open; the rest are «soon»', () {
      expect(screenBuilt('/match/$_id'), isTrue);
      expect(screenBuilt('/settings'), isTrue);
      expect(screenBuilt('/notifications'), isTrue);
      expect(screenBuilt('/team/$_id'), isTrue);
      expect(screenBuilt('/bookings'), isTrue);
      expect(screenBuilt('/my-matches'), isTrue);
      expect(screenBuilt('/friends'), isTrue);
      expect(screenBuilt('/opponents'), isTrue);
      expect(screenBuilt('/admin'), isTrue);
      expect(screenBuilt('/admin/nothing'), isFalse);
      expect(screenBuilt('/manage'), isTrue);
      expect(screenBuilt('/tournament/$_id'), isTrue);
    });

    test('words from the site\'s texts, with the payload filled in', () {
      final text = notificationText('friend_request', {'from_name': 'علي'});
      expect(text, isNot(contains('notifications.')));
      expect(notificationText('something_new', {}), st('notifications.generic'));
    });
  });

  testWidgets('sign-up in steps: each waits for its fields; the method changes the keyboard', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(theme: buildTheme(Palette.light), home: const SignUpScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('الخطوة 1 من 4'), findsOneWidget);
    // The username keeps lower case and no leading @.
    await tester.enterText(find.byType(TextField).at(1), '@Ali_10');
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text, 'ali_10');
    // Without a name the step can't go on.
    await tester.tap(find.text('متابعة'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('الخطوة 1 من 4'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'علي');
    await tester.pump();
    await tester.tap(find.text('متابعة'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('الخطوة 2 من 4'), findsOneWidget);
    TextField login() => tester.widget<TextField>(find.byType(TextField).last);
    expect(login().keyboardType, TextInputType.phone);
    await tester.tap(find.text('البريد الإلكتروني').first);
    await tester.pump(const Duration(milliseconds: 600));
    expect(login().keyboardType, TextInputType.emailAddress);
  });

  testWidgets('the segmented control reports the chosen side', (tester) async {
    var value = 'a';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, set) => Segmented<String>(options: const [('a', 'أ'), ('b', 'ب')], value: value, onChanged: (v) => set(() => value = v)),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ب'));
    await tester.pumpAndSettle();
    expect(value, 'b');
  });

  testWidgets('sign-up, forgot, new password and the policy pages fit every screen', (tester) async {
    await _everywhere(tester, () => const SignUpScreen());
    await _everywhere(tester, () => const ForgotScreen());
    await _everywhere(tester, () => const NewPasswordScreen(session: (accessToken: 'a', refreshToken: 'r', secondStep: true)));
    await _everywhere(tester, () => const VerifyEmailScreen(target: (email: 'name@example.com', purpose: 'signup')));
    await _everywhere(tester, () => const VerifyEmailScreen(target: (email: 'name@example.com', purpose: 'recovery')));
    await _everywhere(tester, () => const LegalScreen(page: 'privacy'));
    expect(find.byType(SizedBox), findsOneWidget);
  });

  testWidgets('a password reset can ask for its code again, and says when it is too soon', (tester) async {
    final asked = <String>[];
    var tooSoon = false;
    final button = find.textContaining('إعادة إرسال الرمز');
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildTheme(Palette.light),
              home: const VerifyEmailScreen(target: (email: 'name@example.com', purpose: 'recovery')),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        // A code just went out: the button counts the minute down, and does nothing meanwhile.
        expect(find.text('إعادة إرسال الرمز بعد 1:00'), findsOneWidget);
        await tester.pump(const Duration(seconds: 15));
        expect(find.text('إعادة إرسال الرمز بعد 0:45'), findsOneWidget);
        await tester.tap(button);
        await tester.pump();
        expect(asked, isEmpty);
        for (var i = 0; i < 45; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.tap(find.text('إعادة إرسال الرمز'));
        await tester.pump();
        await tester.pump();
        expect(find.text(st('success.reset_sent')), findsOneWidget);
        // And counts again after the new one.
        expect(find.text('إعادة إرسال الرمز بعد 1:00'), findsOneWidget);
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        tooSoon = true;
        await tester.tap(find.text('إعادة إرسال الرمز'));
        await tester.pump();
        await tester.pump();
        expect(find.text(st('errors.resend_too_soon')), findsOneWidget);
      },
      () => MockClient((r) async {
        asked.add('${r.url.path} ${r.body}');
        return tooSoon ? http.Response('{"error":"rate_limited"}', 429) : http.Response('{"next":"email_code"}', 200);
      }),
    );
    expect(asked, List.filled(2, '/api/app/forgot {"email":"name@example.com"}'));
  });

  testWidgets('a policy page shows its sections; an unknown one says so', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: const LegalScreen(page: 'terms'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text(Texts.instance.node('legal.terms.title')! as String), findsWidgets);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: const LegalScreen(page: 'nope'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('الصفحة غير موجودة'), findsWidgets);
  });
}
