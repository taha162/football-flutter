import 'dart:convert';
import 'dart:io';

import 'package:al_malab/app.dart';
import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/auth/account_flow.dart';
import 'package:al_malab/features/auth/sign_in_screen.dart';
import 'package:al_malab/features/welcome/welcome_screen.dart';
import 'package:al_malab/ui/kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

const _id = '7c9e6679-7425-40de-944b-e07fc1f90ae7';
const _user =
    '{"id":"$_id","aud":"authenticated","role":"authenticated","email":"name@example.com","app_metadata":{},"user_metadata":{},"created_at":"2026-01-01T00:00:00Z"}';

/// A session's access token, good for an hour.
String _token() {
  String part(Object v) => base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
  final exp = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
  return '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'sub': _id, 'exp': exp, 'role': 'authenticated', 'aal': 'aal1'})}.c2ln';
}

/// The site, as it answers the app: what was asked of it is kept in [asked].
class _Site {
  final asked = <(String, Map<String, dynamic>)>[];
  bool secondStep = false;

  /// The answer to deleting the account.
  Future<Map<String, dynamic>> Function()? deleting;

  /// The WhatsApp code has not arrived yet.
  bool waiting = false;

  http.Client client() => MockClient((r) async {
    if (!r.url.path.startsWith('/api/app/')) return http.Response('{}', 200);
    final body = jsonDecode(r.body) as Map<String, dynamic>;
    asked.add((r.url.path, body));
    final session = {'accessToken': _token(), 'refreshToken': 'refresh-token-1234'};
    final answer = switch (r.url.path) {
      '/api/app/forgot' when body['phone'] != null => {
        'next': 'whatsapp',
        'ticket': 't${asked.length}',
        'code': 'ABCD-${asked.length}',
        'link': 'https://wa.me/1',
      },
      '/api/app/forgot' => {'next': 'email_code'},
      '/api/app/email-code' => {'next': 'new_password', 'secondStep': secondStep, ...session},
      '/api/app/whatsapp' when waiting => {'state': 'pending'},
      '/api/app/whatsapp' => {'state': 'done', 'next': 'new_password', 'secondStep': secondStep, ...session},
      '/api/app/delete-account' => await (deleting?.call() ?? Future.value({'error': 'generic'})),
      '/api/app/password' => {'ok': true, if (body['reset'] != true) 'session': session},
      _ => <String, dynamic>{},
    };
    return http.Response(jsonEncode(answer), 200, headers: {'content-type': 'application/json'});
  });

  Map<String, dynamic> last(String path) => asked.lastWhere((a) => a.$1 == path).$2;
}

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({'welcome_seen': true});
    await Welcome.load();
    await Supabase.initialize(
      url: 'http://localhost:1',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient(
        (r) async => http.Response(
          switch (r.url.path) {
            '/auth/v1/user' => _user,
            '/rest/v1/profiles' => '[{"id":"$_id","display_name":"Ali","status":"active","onboarded_at":"2026-01-01T00:00:00Z"}]',
            '/rest/v1/rpc/my_account_deletion_preview' => '{"admin":false,"owns_venues":[]}',
            _ => '[]',
          },
          200,
          headers: {'content-type': 'application/json'},
          request: r,
        ),
      ),
    );
  });

  Future<GoRouter> open(WidgetTester tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: buildTheme(Palette.light),
          routerConfig: router,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
        ),
      ),
    );
    await _settle(tester);
    return router;
  }

  bool signedIn() => Supabase.instance.client.auth.currentSession != null;

  Future<void> askForCode(WidgetTester tester, {required bool email}) async {
    await tester.tap(find.text('نسيت كلمة المرور؟'));
    await _settle(tester);
    if (email) {
      await tester.tap(find.text('البريد الإلكتروني'));
      await _settle(tester);
    }
    await tester.enterText(find.byType(TextField).last, email ? 'name@example.com' : '07701234567');
    await tester.pump();
    await tester.tap(find.text('متابعة'));
    await _settle(tester);
  }

  Future<void> choosePassword(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).at(0), 'New-pass-456');
    await tester.enterText(find.byType(TextField).at(1), 'New-pass-456');
    await tester.pump();
    await tester.tap(find.widgetWithText(PrimaryButton, 'حفظ كلمة المرور'));
    await _settle(tester);
  }

  testWidgets('a forgotten password: the e-mailed code opens the new password, never the app; then signing in', (tester) async {
    final site = _Site();
    await http.runWithClient(() async {
      await open(tester);
      await askForCode(tester, email: true);
      await tester.enterText(find.byType(TextField).last, '123456');
      await tester.pump();
      await tester.tap(find.widgetWithText(PrimaryButton, 'تأكيد'));
      await _settle(tester);
      expect(find.byType(NewPasswordScreen), findsOneWidget);
      // Nothing was kept on the phone: closed here and opened again, it asks to sign in.
      expect(signedIn(), isFalse);

      await choosePassword(tester);
      expect(site.last('/api/app/password'), containsPair('reset', true));
      expect(site.last('/api/app/password')['refreshToken'], 'refresh-token-1234');
      expect(signedIn(), isFalse);
      expect(find.byType(SignInScreen), findsOneWidget);
      expect(find.text(st('auth.passwordChangedSignIn')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }, site.client);
  });

  testWidgets('a forgotten password by WhatsApp: the same', (tester) async {
    final site = _Site();
    await http.runWithClient(() async {
      await open(tester);
      await askForCode(tester, email: false);
      await tester.pump(const Duration(seconds: 2));
      await _settle(tester);
      expect(find.byType(NewPasswordScreen), findsOneWidget);
      expect(signedIn(), isFalse);
      await choosePassword(tester);
      expect(find.byType(SignInScreen), findsOneWidget);
      expect(signedIn(), isFalse);
      await tester.pumpWidget(const SizedBox());
    }, site.client);
  });

  testWidgets('by WhatsApp, a new code can be asked for after a minute; with an authenticator app its code is needed too', (tester) async {
    final site = _Site()
      ..secondStep = true
      ..waiting = true;
    await http.runWithClient(() async {
      await open(tester);
      await askForCode(tester, email: false);
      expect(find.text('ABCD-1'), findsOneWidget);
      for (var i = 0; i < 61; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.ensureVisible(find.text(st('auth.waNewCode')));
      await tester.tap(find.text(st('auth.waNewCode')));
      await _settle(tester);
      expect(find.text('ABCD-1'), findsNothing);
      expect(find.text(st('success.wa_new_code')), findsOneWidget);
      expect(site.last('/api/app/forgot'), {'phone': '07701234567'});
      site.waiting = false;
      await tester.pump(const Duration(seconds: 2));
      await _settle(tester);
      expect(find.byType(NewPasswordScreen), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(2), '123456');
      await choosePassword(tester);
      expect(site.last('/api/app/password')['app_code'], '123456');
      expect(find.byType(SignInScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }, site.client);
  });

  testWidgets('changed from settings: the code to their own e-mail, and the phone stays signed in', (tester) async {
    final site = _Site();
    final auth = Supabase.instance.client.auth;
    await http.runWithClient(() async {
      await auth.setSession('first-refresh', accessToken: _token());
      final router = await open(tester);
      router.push('/change-password');
      await _settle(tester);
      expect(find.textContaining('name@example.com'), findsOneWidget);
      await tester.tap(find.text(st('settings.passwordSendEmail')));
      await _settle(tester);
      expect(site.last('/api/app/forgot'), {'email': 'name@example.com'});
      await tester.enterText(find.byType(TextField).last, '123456');
      await tester.pump();
      await tester.tap(find.widgetWithText(PrimaryButton, 'تأكيد'));
      await _settle(tester);
      expect(auth.currentSession!.refreshToken, 'first-refresh');
      await choosePassword(tester);
      expect(site.last('/api/app/password'), containsPair('reset', false));
      expect(auth.currentSession!.refreshToken, 'refresh-token-1234');
      expect(find.text(st('settings.passwordChanged')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => auth.signOut(scope: SignOutScope.local));
      // The live connection's own waits run out.
      await tester.pump(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 2));
    }, site.client);
  });

  // The database's "account deleted" signal comes before the site's answer, or doesn't come at all.
  for (final signal in [true, false]) {
    testWidgets('deleting their own account ${signal ? 'with' : 'without'} the signal first: the page says they left, not that the admins removed them', (
      tester,
    ) async {
      final site = _Site();
      final auth = Supabase.instance.client.auth;
      await http.runWithClient(() async {
        await auth.setSession('first-refresh', accessToken: _token());
        final router = await open(tester);
        final state = ProviderScope.containerOf(tester.element(find.byType(Navigator).first)).read(authProvider);
        site.deleting = () async {
          if (signal) await state.endAccount('deleted');
          return {'ok': true};
        };
        router.push('/delete-account');
        await _settle(tester);
        await tester.enterText(find.byType(TextField).at(1), 'My-pass-123');
        await tester.enterText(find.byType(TextField).at(2), 'حذف');
        await tester.pump();
        await tester.ensureVisible(find.text('حذف حسابي نهائياً'));
        await _settle(tester);
        await tester.tap(find.text('حذف حسابي نهائياً'));
        await _settle(tester);
        await tester.tap(find.text('حذف').last);
        await _settle(tester);
        // Signing out finishes outside the test's own clock.
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await _settle(tester);
        expect(find.byType(SignInScreen), findsOneWidget);
        expect(find.text(st('auth.accountDeleted')), findsOneWidget);
        expect(find.text(st('auth.accountDeletedByAdmin')), findsNothing);
        accountEndedBy.value = null;
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => auth.signOut(scope: SignOutScope.local));
        await tester.pump(const Duration(minutes: 2));
        await tester.pump(const Duration(minutes: 2));
      }, site.client);
    });
  }

  testWidgets('the new password can\'t be opened without a code', (tester) async {
    await http.runWithClient(() async {
      final router = await open(tester);
      router.go('/new-password');
      await _settle(tester);
      expect(find.byType(NewPasswordScreen), findsNothing);
      expect(find.byType(SignInScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }, _Site().client);
  });
}

/// The answers, then the page's way in (a spinner somewhere never settles).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}
