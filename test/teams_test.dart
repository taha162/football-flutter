import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/teams.dart';
import 'package:al_malab/features/people/people.dart';
import 'package:al_malab/features/teams/teams.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

TeamMatch _m(String home, String away, int h, int a, {String status = 'confirmed'}) => TeamMatch({
  'id': '$home$away$h$a',
  'title': 'x',
  'starts_at': '2026-12-01T18:00:00Z',
  'home_team_id': home,
  'away_team_id': away,
  'result': [
    {'home_score': h, 'away_score': a, 'status': status},
  ],
});

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  test('a team\'s record counts only results the other side confirmed', () {
    final r = teamRecord('t', [
      _m('t', 'o', 3, 1),
      _m('o', 't', 2, 2),
      _m('o', 't', 4, 0),
      _m('t', 'o', 5, 0, status: 'reported'),
      TeamMatch({'id': 'pickup', 'title': 'x', 'starts_at': '2026-12-01T18:00:00Z', 'team_id': 't'}),
    ]);
    expect((r.won, r.drawn, r.lost, r.played), (1, 1, 1, 3));
  });

  test('team details: the formation\'s shape, the arguments sent', () {
    final v = TeamValues(cityId: 'c')..name = '  نسور الكرادة ';
    for (final ok in ['', '2-2-1', '4-4-2', '3-5-2', '1-2-3-1', '10-1']) {
      v.formation = ok;
      expect(v.formationValid, isTrue, reason: ok);
    }
    for (final bad in ['221', '2-2-', 'a-b', '2--2', '123-1', '1-1-1-1-1-1']) {
      v.formation = bad;
      expect(v.formationValid, isFalse, reason: bad);
    }
    v
      ..formation = ' 2-2-1 '
      ..description = '   '
      ..format = '5v5';
    final a = v.args();
    expect(a['p_name'], 'نسور الكرادة');
    expect(a['p_preferred_formation'], '2-2-1');
    expect(a.containsKey('p_description'), isFalse);
    expect(a.containsKey('p_area_id'), isFalse);
    expect(a['p_preferred_format'], '5v5');
  });

  test('an advert is open until it expires or is closed', () {
    final now = DateTime.utc(2026, 12, 5);
    Recruitment ad(String status, String expires) => Recruitment({'id': 'r', 'title': 't', 'status': status, 'expires_at': expires});
    expect(ad('open', '2026-12-10T00:00:00Z').open(now), isTrue);
    expect(ad('open', '2026-12-01T00:00:00Z').open(now), isFalse);
    expect(ad('closed', '2026-12-10T00:00:00Z').open(now), isFalse);
  });

  testWidgets('friends, the teams list and a new team fit a small phone and an iPad', (tester) async {
    addTearDown(tester.view.reset);
    for (final page in <Widget Function()>[() => const FriendsScreen(), () => const TeamsScreen(), () => const NewTeamScreen()]) {
      for (final size in const [Size(360, 740), Size(1024, 1366)]) {
        tester.view.physicalSize = size * 3;
        tester.view.devicePixelRatio = 3;
        for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                theme: buildTheme(Palette.darkPalette).copyWith(platform: platform),
                locale: const Locale('ar'),
                supportedLocales: const [Locale('ar')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: Readable(child: page()),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 600));
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull, reason: '$size $platform');
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a crest with the team\'s initials when it has no logo', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: const Scaffold(body: TeamLogo(path: null, name: 'نسور الكرادة')),
      ),
    );
    expect(find.text('نا'), findsOneWidget);
  });

  testWidgets('a teams list that fails to load says so and offers a retry, never "no teams"', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildTheme(Palette.light),
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Readable(child: TeamsScreen()),
        ),
      ),
    );
    for (var i = 0; i < 20 && find.text('أعد المحاولة').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    expect(find.text('أعد المحاولة'), findsOneWidget);
    expect(find.text(st('teams.empty')), findsNothing);
  });
}
