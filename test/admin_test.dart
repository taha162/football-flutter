import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/links.dart';
import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/admin.dart';
import 'package:al_malab/features/admin/admin_screen.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

Widget _app(Widget child, List<String> roles, {TargetPlatform platform = TargetPlatform.android, bool dark = false}) {
  final auth = AuthState()..profile = Profile(id: 'me', displayName: 'مدير', roles: roles);
  return ProviderScope(
    overrides: [authProvider.overrideWith((ref) => auth)],
    child: MaterialApp(
      theme: buildTheme(dark ? Palette.darkPalette : Palette.light).copyWith(platform: platform),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    ),
  );
}

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  test('moderators see the moderation sections; admins everything; members nothing', () {
    expect(sectionsFor(const ['admin']), adminSections);
    expect(sectionsFor(const ['moderator']), ['overview', 'reports', 'venues', 'content', 'bookings']);
    expect(sectionsFor(const []), isEmpty);
  });

  test('the admin pages open from notifications and the profile', () {
    expect(screenFor(notificationHref('security_alert', const {})), '/admin/audit');
    expect(screenBuilt('/admin'), isTrue);
    expect(screenBuilt('/admin/reports'), isTrue);
    expect(screenBuilt('/admin/anything'), isFalse);
  });

  test('a report leads to what was reported, and to whose account', () {
    AdminReport report(String type, String id, [Map<String, dynamic>? snapshot]) => AdminReport({
      'id': 'r',
      'target_type': type,
      'target_id': id,
      'category': 'spam',
      'status': 'open',
      'snapshot': snapshot,
      'created_at': '2026-12-01T10:00:00Z',
    });
    final message = report('message', '42', {'sender_id': 'u1'});
    expect(message.isMessage, isTrue);
    expect(message.userTarget, 'u1');
    expect(message.route, '/player/u1');
    expect(message.hideable, isFalse);
    final match = report('match', 'm1');
    expect(match.route, '/match/m1');
    expect(match.hideable, isTrue);
    expect(match.userTarget, isNull);
    expect(report('user', 'u2').userTarget, 'u2');
    expect(report('message', 'not-a-number').isMessage, isFalse);
  });

  test("a member's contact hides the stand-in address of phone sign-ups", () {
    AdminUser user(String? email, String? phone) =>
        AdminUser({'id': 'u', 'display_name': 'x', 'email': email, 'phone': phone, 'created_at': '2026-12-01T10:00:00Z'});
    expect(user('9647700000000@phone.malaab.invalid', '9647700000000').contact, '+9647700000000');
    expect(user('a@b.iq', null).contact, 'a@b.iq');
  });

  test('search terms lose their wildcards; counts are grouped', () {
    expect(cleanTerm('  50%_off\\  '), '50off');
    expect(cleanTerm('x' * 100).length, 80);
    expect(groupDigits(1234567), '1,234,567');
  });

  testWidgets('a member without a role is turned away', (tester) async {
    await tester.pumpWidget(_app(const AdminScreen(), const []));
    await tester.pump();
    expect(find.text(st('errors.forbidden')), findsOneWidget);
  });

  testWidgets('every section fits a small phone and an iPad', (tester) async {
    addTearDown(tester.view.reset);
    for (final size in const [Size(360, 740), Size(1024, 1366)]) {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      for (final (platform, dark) in const [(TargetPlatform.iOS, false), (TargetPlatform.android, true)]) {
        for (final section in adminSections) {
          await tester.pumpWidget(
            _app(
              Readable(
                child: AdminScreen(key: ValueKey('$size$platform$section'), section: section),
              ),
              const ['admin'],
              platform: platform,
              dark: dark,
            ),
          );
          await tester.pump(const Duration(milliseconds: 600));
          await tester.drag(
            find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first,
            const Offset(0, -2000),
            warnIfMissed: false,
          );
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull, reason: '$size $platform $section');
        }
      }
    }
    // A moderator: no members, promotions, audit or settings.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(const AdminScreen(section: 'users'), const ['moderator']));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text(st('admin.nav.audit')), findsNothing);
    expect(find.text(st('admin.nav.promotions')), findsNothing);
    expect(find.text(st('admin.nav.reports')), findsOneWidget);
    expect(find.text(st('admin.nav.overview')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a report and a venue to verify, with their actions, on a small phone', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(360, 740) * 3;
    tester.view.devicePixelRatio = 3;
    final calls = <String>[];
    Future<void> act(String op, Map<String, dynamic> input) async => calls.add(op);
    final report = AdminReport({
      'id': 'r1',
      'target_type': 'message',
      'target_id': '42',
      'category': 'harassment',
      'details': 'رسائل مسيئة متكررة في محادثة المباراة',
      'status': 'open',
      'snapshot': {'sender_id': 'u1', 'body': 'نص الرسالة المبلّغ عنها'},
      'created_at': '2026-12-01T10:00:00Z',
      'reporter': {'display_name': 'علي حسين'},
    });
    final venue = AdminVenue({
      'id': 'v1',
      'name': 'ملعب الشعب الدولي للكرة الخماسية',
      'address': 'بغداد، شارع فلسطين قرب ساحة بيروت',
      'phone': '07700000000',
      'created_at': '2026-11-20T10:00:00Z',
      'verification_status': 'pending',
      'is_hidden': false,
      'city': {'name_ar': 'بغداد'},
      'owner': [
        {
          'role': 'owner',
          'profile': {'display_name': 'حسن كريم'},
        },
      ],
    });
    for (final (platform, dark) in const [(TargetPlatform.iOS, false), (TargetPlatform.android, true)]) {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                ReportCard(report: report, act: act),
                const SizedBox(height: 14),
                AdminVenueCard(venue: venue, act: act),
              ],
            ),
          ),
          const ['moderator'],
          platform: platform,
          dark: dark,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$platform');
    }
    expect(find.text(st('admin.removeMessage')), findsOneWidget);
    expect(find.text(st('admin.suspendUser')), findsOneWidget);
    expect(owner(venue), 'حسن كريم');
    final update = find.text(st('admin.update')).first;
    await tester.ensureVisible(update);
    await tester.tap(update);
    await tester.pump();
    expect(calls, ['update_report']);
  });
}

String? owner(AdminVenue v) => v.owner;
