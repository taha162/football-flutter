import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/tournament_logic.dart';
import 'package:al_malab/data/tournaments.dart';
import 'package:al_malab/features/tournaments/tournament_manage.dart';
import 'package:al_malab/features/tournaments/tournaments.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Tournament _t(String structure, {String status = 'registration_closed', int groups = 2, int advance = 2}) => Tournament({
  'id': 'tt',
  'name': 'كأس الكرادة',
  'status': status,
  'tournament_format': structure,
  'group_count': groups,
  'advance_per_group': advance,
  'registration_deadline': '2026-12-20T20:00:00Z',
  'starts_on': '2026-12-25',
  'ends_on': '2027-01-05',
  'points_win': 3,
  'points_draw': 1,
  'points_loss': 0,
});

List<Registration> _regs(int n, {Map<String, String> groups = const {}}) => [
  for (var i = 1; i <= n; i++)
    Registration({
      'id': 'r$i',
      'team_id': 't$i',
      'status': i == n + 1 ? 'pending' : 'approved',
      'group_label': groups['t$i'],
      'created_at': '2026-12-0${i % 9 + 1}T10:0$i:00Z',
      'team': {'id': 't$i', 'name': 'فريق $i'},
    }),
];

Fixture _f(
  String id,
  String stage,
  String? group,
  String home,
  String away,
  int? h,
  int? a, {
  String status = 'completed',
  String result = 'confirmed',
  int round = 1,
}) => Fixture({
  'id': id,
  'stage': stage,
  'round': round,
  'match_number': 1,
  'group_label': group,
  'home_team_id': home,
  'away_team_id': away,
  'status': status,
  'home_score': h,
  'away_score': a,
  'result_status': result,
});

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  test('fixtures to generate follow the structure, seeded in registration order', () {
    // Registration order: created_at, not the list's order.
    final regs = _regs(4).reversed.toList();
    final rr = fixturesToGenerate(_t('round_robin'), regs, const [])!;
    expect(rr.groups, isNull);
    expect(rr.fixtures.length, 6);
    expect(rr.fixtures.every((f) => f.groupLabel == 'A'), isTrue);

    final ko = fixturesToGenerate(_t('single_elimination'), _regs(3), const [])!;
    expect(ko.fixtures.where((f) => f.round == 1).length, 2);
    expect(ko.fixtures.first.home, 't1');

    final g = fixturesToGenerate(_t('groups_knockout'), _regs(4), const [])!;
    expect(g.groups, {'t1': 'A', 't2': 'B', 't3': 'B', 't4': 'A'});
    expect(g.fixtures.length, 2);

    expect(fixturesToGenerate(_t('round_robin'), _regs(1), const []), isNull);
    // Groups need two teams each.
    expect(fixturesToGenerate(_t('groups_knockout', groups: 3), _regs(4), const []), isNull);
  });

  test('the knockout comes from the group standings: winners first, then runners-up', () {
    final regs = _regs(4, groups: {'t1': 'A', 't4': 'A', 't2': 'B', 't3': 'B'});
    final played = [_f('a', 'group', 'A', 't1', 't4', 0, 2), _f('b', 'group', 'B', 't2', 't3', 1, 1)];
    final k = fixturesToGenerate(_t('groups_knockout', status: 'in_progress'), regs, played)!;
    // A1 = t4 (won), B1 = t2 (draw, registered first), then A2 = t1, B2 = t3.
    expect(k.fixtures.where((f) => f.round == 1).map((f) => (f.home, f.away)).toList(), [('t4', 't3'), ('t2', 't1')]);
  });

  test('what the organizer can do next', () {
    expect(nextStep(_t('round_robin'), const []).canGenerate, isTrue);
    expect(nextStep(_t('round_robin', status: 'registration_open'), const []).canGenerate, isFalse);
    final groupsLeft = [_f('a', 'group', 'A', 't1', 't2', null, null, status: 'scheduled', result: 'none')];
    expect(nextStep(_t('groups_knockout', status: 'in_progress'), groupsLeft).canGenerate, isFalse);
    final groupsDone = [_f('a', 'group', 'A', 't1', 't2', 1, 0)];
    final s = nextStep(_t('groups_knockout', status: 'in_progress'), groupsDone);
    expect((s.canGenerate, s.knockoutNext), (true, true));
    expect(
      nextStep(_t('groups_knockout', status: 'in_progress'), [
        ...groupsDone,
        _f('k', 'knockout', null, 't1', 't2', null, null, status: 'scheduled'),
      ]).canGenerate,
      isFalse,
    );
  });

  test('settings as upsert_tournament takes them', () {
    final v = TournamentValues(cityId: 'c', deadlineDay: '2026-12-20', startsOn: '2026-12-25', endsOn: '2026-12-24')..name = ' كأس ';
    expect(v.valid, isFalse);
    v
      ..name = 'كأس الشتاء'
      ..endsOn = '2027-01-05'
      ..groupCount = 4
      ..rules = '  ';
    expect(v.valid, isTrue);
    final a = v.args(null);
    expect(a['p_registration_deadline_local'], '2026-12-20 23:00');
    // Groups only count for groups-and-knockout.
    expect(a['p_group_count'], 1);
    expect(a.containsKey('p_rules'), isFalse);
    v.structure = 'groups_knockout';
    expect(v.args('x')['p_group_count'], 4);
    expect(v.args('x')['p_tournament_id'], 'x');
  });

  test('a date shown on its own day in Baghdad', () => expect(dateOnly('2026-12-25'), '2026-12-25T12:00:00Z'));

  testWidgets('standings and fixtures, the list and a new tournament fit a small phone and an iPad', (tester) async {
    addTearDown(tester.view.reset);
    final fixtures = [
      _f('a', 'group', 'A', 't1', 't4', 2, 1),
      _f('b', 'group', 'A', 't4', 't1', null, null, status: 'scheduled', result: 'submitted'),
      _f('c', 'knockout', null, 't1', 't2', 3, 3, round: 1),
    ];
    final names = {'t1': 'نسور الكرادة الأبطال', 't2': 'أسود المنصور', 't4': 'شباب الأعظمية'};
    for (final page in <Widget Function()>[
      () => Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            StandingsTable(teamIds: const ['t1', 't4'], fixtures: fixtures, names: names, rules: const PointsRules(), order: const ['t1', 't4'], highlight: 1),
            FixtureList(
              fixtures: fixtures,
              names: names,
              organizer: true,
              managedTeamIds: const [],
              inProgress: true,
              actions: (result: (f, h, a, hp, ap) {}, confirm: (f) {}, dispute: (f, r) {}, schedule: (f, w, n) {}),
            ),
          ],
        ),
      ),
      () => const TournamentsScreen(),
      () => const NewTournamentScreen(),
    ]) {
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
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull, reason: '$size $platform');
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
