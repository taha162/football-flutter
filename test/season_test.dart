import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Clip, PictureRecorder;

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/admin/season_section.dart';
import 'package:al_malab/features/season/season.dart';
import 'package:al_malab/features/season/season_layer.dart';
import 'package:al_malab/features/season/season_stage.dart';
import 'package:al_malab/features/season/season_turn.dart';
import 'package:al_malab/ui/glass_tab_bar.dart';
import 'package:al_malab/ui/icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An occasion's look over the app, as the admins set it (…0067).
void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));
  tearDown(() => Seasons.use(const []));

  DateTime at(String iso) => DateTime.parse(iso);
  Map<String, Object?> row(String id, String starts, String ends, {String occasion = 'new_year', Object? effects = const ['fireworks'], bool active = true}) =>
      {'id': id, 'occasion': occasion, 'effects': effects, 'transition': true, 'starts_at': starts, 'ends_at': ends, 'active': active};
  Season season(String id, String starts, String ends, {String occasion = 'new_year', bool active = true}) => readSeasons({
    'items': [row(id, starts, ends, occasion: occasion, active: active)],
  }).single;

  // The same cases as the site's (tests/unit/season.test.ts).
  group('which one shows', () {
    final now = at('2026-12-31T19:00:00Z');
    final christmas = season('christmas', '2026-12-23T21:00:00Z', '2027-01-06T21:00:00Z', occasion: 'christmas');
    final eve = season('eve', '2026-12-30T21:00:00Z', '2027-01-01T21:00:00Z');
    final eveOff = season('eve', '2026-12-30T21:00:00Z', '2027-01-01T21:00:00Z', active: false);

    test("read from the setting, and whatever isn't whole is left out", () {
      final whole = row('eve', '2026-12-30T21:00:00Z', '2027-01-01T21:00:00Z', effects: ['lights', 'fireworks', 'dragons']);
      final read = readSeasons({
        'items': [
          whole,
          {...whole, 'occasion': 'eid'},
          {...whole, 'starts_at': 'soon'},
          {...whole, 'ends_at': null},
          null,
          7,
        ],
      });
      expect(read.single.effects, [SeasonEffect.fireworks, SeasonEffect.lights]);
      expect((read.single.occasion, read.single.starts, read.single.ends), (Occasion.newYear, eve.starts, eve.ends));
      for (final nothing in [
        null,
        const [],
        'x',
        const {},
        const {'items': 'x'},
      ]) {
        expect(readSeasons(nothing), isEmpty);
      }
      final odd = readSeasons({
        'items': [
          {...whole, 'transition': 'yes', 'active': 'yes', 'effects': 'all'},
        ],
      }).single;
      expect((odd.transition, odd.active), (false, false));
      expect(odd.effects, isEmpty);
    });

    test('the last to have started, only on its days, and only while it is on', () {
      expect(seasonAt([christmas, eve], now)?.id, 'eve');
      expect(seasonAt([christmas, eveOff], now)?.id, 'christmas');
      expect(seasonAt([eve], eve.starts.subtract(const Duration(milliseconds: 1))), isNull);
      expect(seasonAt([eve], eve.starts)?.id, 'eve');
      expect(seasonAt([eve], eve.ends), isNull);
    });

    test('when to look again', () {
      expect(nextSeasonChange([christmas, eve], now), eve.ends);
      expect(nextSeasonChange([christmas, eve], at('2026-12-24T00:00:00Z')), eve.starts);
      expect(nextSeasonChange([eveOff], now), isNull);
      expect(nextSeasonChange([eve], at('2027-02-01T00:00:00Z')), isNull);
    });

    test('where each stands', () {
      final shown = seasonAt([christmas, eve], now);
      expect(seasonState(eve, shown, now), SeasonState.on);
      expect(seasonState(christmas, shown, now), SeasonState.waiting);
      expect(seasonState(season('next', '2027-12-30T21:00:00Z', '2028-01-01T21:00:00Z'), shown, now), SeasonState.coming);
      expect(seasonState(eveOff, shown, now), SeasonState.off);
      expect(seasonState(eveOff, shown, at('2027-02-01T00:00:00Z')), SeasonState.ended);
    });

    test("this time's days until they are over, then next year's", () {
      (String, String) days(Occasion o, String iso) {
        final d = seasonDays(o, at(iso));
        return (d.from.toString().split(' ').first, d.to.toString().split(' ').first);
      }

      expect(days(Occasion.newYear, '2026-12-31T19:00:00Z'), ('2026-12-31', '2027-01-01'));
      // Still New Year's Day in Baghdad, then not.
      expect(days(Occasion.newYear, '2027-01-01T20:00:00Z'), ('2026-12-31', '2027-01-01'));
      expect(days(Occasion.newYear, '2027-01-01T21:00:00Z'), ('2027-12-31', '2028-01-01'));
      expect(days(Occasion.christmas, '2026-12-31T19:00:00Z'), ('2027-12-24', '2027-12-26'));
      expect(days(Occasion.christmas, '2026-11-01T00:00:00Z'), ('2026-12-24', '2026-12-26'));
    });

    test('the new year starts at midnight in Baghdad', () {
      expect(nextNewYear(now), at('2026-12-31T21:00:00Z'));
      expect(nextNewYear(at('2026-12-31T21:00:00Z')), at('2027-12-31T21:00:00Z'));
    });

    test('from the phone alone, without a connection', () async {
      final today = DateTime.now().toUtc();
      SharedPreferences.setMockInitialValues({
        'season.setting': jsonEncode({
          'items': [row('now', today.subtract(const Duration(days: 1)).toIso8601String(), today.add(const Duration(days: 1)).toIso8601String())],
        }),
      });
      await Seasons.load();
      expect(Seasons.now.value?.id, 'now');
      SharedPreferences.setMockInitialValues({'season.setting': 'broken'});
      await Seasons.load();
      expect(Seasons.now.value?.id, 'now');
    });
  });

  Season today(Occasion occasion, {List<SeasonEffect> effects = SeasonEffect.values, bool transition = true}) => Season(
    id: 'today',
    occasion: occasion,
    effects: effects,
    transition: transition,
    starts: DateTime.now().subtract(const Duration(days: 1)),
    ends: DateTime.now().add(const Duration(days: 1)),
    active: true,
  );

  group('the show', () {
    /// Every frame drawn too, on a dark page or a light one.
    Future<void> play(WidgetTester tester, SeasonStage stage, double seconds, {bool dark = true, int every = 10}) async {
      for (var i = 0; i < seconds * 60; i++) {
        await tester.pump(const Duration(microseconds: 16667));
        if (i % every == 0) stage.paint(Canvas(PictureRecorder()), dark: dark);
      }
    }

    testWidgets("New Year's rockets, a football among them, and confetti, then nothing runs", (tester) async {
      final stage = SeasonStage(
        vsync: tester,
        look: const SeasonLook(occasion: Occasion.newYear, effects: [SeasonEffect.fireworks, SeasonEffect.confetti]),
        random: math.Random(1),
      )..size = const Size(390, 844);
      addTearDown(stage.dispose);
      expect(stage.running, isFalse);
      stage.arrive();
      await play(tester, stage, 2);
      expect(stage.air.sparks, greaterThan(40));
      await play(tester, stage, 1, dark: false);
      expect(stage.air.papers, 68);
      await play(tester, stage, 12);
      expect(stage.air, (flakes: 0, sparks: 0, papers: 0, rockets: 0));
      expect(stage.running, isFalse);
    });

    testWidgets('snow settles on the tab bar, and the wind takes it', (tester) async {
      const bar = Rect.fromLTWH(21, 740, 348, 62);
      final stage = SeasonStage(
        vsync: tester,
        look: const SeasonLook(occasion: Occasion.christmas, effects: [SeasonEffect.snow]),
        shelf: () => bar,
        random: math.Random(1),
      )..size = const Size(390, 844);
      addTearDown(stage.dispose);
      var drawn = 0;
      stage.snowOnBar.addListener(() => drawn++);
      stage.arrive();
      // It was snowing already: flakes are in the air at once.
      expect(stage.air.flakes, greaterThan(30));
      await play(tester, stage, 6);
      expect(drawn, greaterThan(60));
      final calm = stage.air.flakes;
      var progress = 0.0;
      stage.turn(Offset.zero, () => progress);
      expect(stage.air.flakes, greaterThan(calm + 5));
      while (progress < 1) {
        progress += 1 / 28;
        await play(tester, stage, 1 / 60, every: 1);
      }
      await play(tester, stage, 60);
      expect((stage.air.flakes, stage.running), (0, false));
    });

    testWidgets('a quiet page: nothing new, what is in the air lands', (tester) async {
      final stage = SeasonStage(
        vsync: tester,
        look: const SeasonLook(occasion: Occasion.newYear, effects: SeasonEffect.values),
        random: math.Random(1),
      )..size = const Size(390, 844);
      addTearDown(stage.dispose);
      stage.arrive();
      await play(tester, stage, 1);
      stage.linger(0);
      await play(tester, stage, 5);
      expect((stage.air.rockets, stage.air.sparks, stage.air.papers), (0, 0, 0));
      await play(tester, stage, 30);
      expect((stage.running, SeasonBulbs.light.value), (false, (1.0, 1.0)));
    });

    testWidgets('a phone that falls behind gets less of it', (tester) async {
      final stage = SeasonStage(
        vsync: tester,
        look: const SeasonLook(occasion: Occasion.christmas, effects: [SeasonEffect.snow]),
      )..size = const Size(390, 844);
      stage.arrive();
      for (var i = 0; i < 46; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(stage.quality, .55);
      for (var i = 0; i < 200; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(stage.quality, greaterThan(.15));
      expect(stage.quality, lessThan(.35));
      stage.dispose();
    });
  });

  // The app's frame, with small pages in it.
  final root = GlobalKey<NavigatorState>();
  GoRouter router() => GoRouter(
    navigatorKey: root,
    observers: [SeasonPages()],
    routes: [
      StatefulShellRoute(
        builder: (_, _, shell) => Scaffold(
          extendBody: true,
          body: shell,
          bottomNavigationBar: SeasonShelf(
            child: GlassTabBar(
              items: const [
                TabItem(label: 'أ', icon: PhRegular.house, activeIcon: PhFill.house),
                TabItem(label: 'ب', icon: PhRegular.court, activeIcon: PhFill.court),
              ],
              index: shell.currentIndex,
              onSelect: shell.goBranch,
            ),
          ),
        ),
        navigatorContainerBuilder: (_, shell, pages) => SeasonTabs(index: shell.currentIndex, children: pages),
        branches: [
          for (final (path, name) in [('/', 'الأولى'), ('/venues', 'الثانية')])
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: path,
                  builder: (_, _) => SeasonTop(
                    child: ListView(
                      children: [
                        Text(name),
                        TextField(key: ValueKey(name)),
                        const SizedBox(height: 2000),
                      ],
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
      for (final path in ['/match/:id', '/settings', '/chat/:id'])
        GoRoute(
          path: path,
          builder: (_, s) => Scaffold(body: Text('صفحة $path')),
        ),
      GoRoute(
        path: '/search',
        pageBuilder: (_, s) => CustomTransitionPage(
          name: s.path,
          child: const Text('البحث'),
          transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        ),
      ),
    ],
  );

  Future<GoRouter> open(WidgetTester tester, {Season? on, bool still = false, TargetPlatform platform = TargetPlatform.iOS}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Seasons.use([?on]);
    final r = router();
    addTearDown(r.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(Palette.darkPalette).copyWith(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: Material(
            child: Stack(fit: StackFit.expand, children: [child!, const SeasonLayer()]),
          ),
        ),
        routerConfig: r,
      ),
    );
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 100));
    return r;
  }

  /// What is being brought in by the season now.
  Iterable<SeasonTurn> turning(WidgetTester tester) => tester.widgetList<SeasonReveal>(find.byType(SeasonReveal)).map((r) => r.turn).nonNulls;

  /// Taken down, with its clocks.
  Future<void> close(WidgetTester tester) async {
    Seasons.use(const []);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  }

  group('over the app', () {
    testWidgets('an ordinary day: no layer, no lights, the phone\'s own page change', (tester) async {
      final r = await open(tester);
      expect(find.byType(SeasonCanvas), findsNothing);
      expect(find.byType(SeasonLights), findsNothing);
      r.push('/match/1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(turning(tester), isEmpty);
      // Sliding in from the side.
      expect(tester.getTopLeft(find.text('صفحة /match/:id')).dx, lessThan(-20));
      await tester.pumpAndSettle();
      await close(tester);
    });

    testWidgets('New Year: the next page opens from the touch, and going back is the phone\'s own', (tester) async {
      final r = await open(tester, on: today(Occasion.newYear));
      expect(find.byType(SeasonCanvas), findsOneWidget);
      expect(find.byType(SeasonLights), findsWidgets);
      expect(SeasonLayer.stage.value!.running, isTrue);
      await tester.tapAt(const Offset(200, 500));
      r.push('/match/1');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final turn = turning(tester).single;
      expect((turn.wind, turn.at), (false, const Offset(200, 500)));
      // In its place from the start, under a clip that grows.
      expect(tester.getTopLeft(find.text('صفحة /match/:id')).dx, 0);
      expect(turn.moment, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 600));
      expect(turning(tester), isEmpty);
      expect(turn.moment, 1);
      for (final clip in tester.widgetList<ClipPath>(find.descendant(of: find.byType(SeasonReveal), matching: find.byType(ClipPath)))) {
        if (clip.clipper == null) expect(clip.clipBehavior, Clip.none);
      }
      r.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(turning(tester), isEmpty);
      expect(tester.getTopLeft(find.text('صفحة /match/:id')).dx, lessThan(-20));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('الأولى'), findsOneWidget);
      await close(tester);
    });

    testWidgets('called back halfway: the page before it is there, whole', (tester) async {
      final r = await open(tester, on: today(Occasion.christmas), platform: TargetPlatform.android);
      r.push('/match/1');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(turning(tester).single.wind, isTrue);
      r.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(turning(tester), isEmpty);
      expect(SeasonTurns.running.value, isNull);
      expect(find.text('صفحة /match/:id'), findsNothing);
      expect(tester.getTopLeft(find.text('الأولى')).dy, lessThan(80));
      await close(tester);
    });

    testWidgets('tabs come in that way too, each kept as it was left', (tester) async {
      await open(tester, on: today(Occasion.newYear));
      await tester.enterText(find.byKey(const ValueKey('الأولى')), 'باقي');
      await tester.tap(find.text('ب').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(turning(tester).single.route, isNull);
      // Both are there while one covers the other; only the new one can be touched.
      expect(find.text('الأولى'), findsOneWidget);
      expect(find.text('الأولى').hitTestable(), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
      expect(turning(tester), isEmpty);
      expect(find.text('الأولى'), findsNothing);
      await tester.tap(find.text('أ').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('باقي'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a conversation has the screen to itself; the search keeps its own change', (tester) async {
      final r = await open(tester, on: today(Occasion.christmas));
      expect(SeasonLayer.stage.value!.air.flakes, greaterThan(20));
      r.push('/chat/1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(turning(tester), isEmpty);
      expect(SeasonLayer.stage.value!.air.flakes, 0);
      expect(tester.widget<SeasonCanvas>(find.byType(SeasonCanvas)).away, isTrue);
      await tester.pump(const Duration(seconds: 1));
      r.pop();
      await tester.pump(const Duration(seconds: 1));
      r.push('/search');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(turning(tester), isEmpty);
      expect(SeasonTurns.running.value, isNull);
      expect(SeasonPages.place.value, SeasonPlace.quiet);
      await tester.pump(const Duration(seconds: 1));
      await close(tester);
    });

    testWidgets('under a sheet the show waits, then goes on', (tester) async {
      await open(tester, on: today(Occasion.newYear, effects: const [SeasonEffect.fireworks]));
      final stage = SeasonLayer.stage.value!;
      showDialog<void>(context: root.currentContext!, builder: (_) => const Text('سؤال'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<SeasonCanvas>(find.byType(SeasonCanvas)).away, isTrue);
      final before = stage.air;
      await tester.pump(const Duration(seconds: 20));
      expect(stage.air, before);
      root.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<SeasonCanvas>(find.byType(SeasonCanvas)).away, isFalse);
      var most = 0;
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        most = math.max(most, stage.air.sparks);
      }
      expect(most, greaterThan(30));
      await close(tester);
    });

    testWidgets('reduced motion: the lights alone, still, and plain page changes', (tester) async {
      final r = await open(tester, on: today(Occasion.christmas), still: true);
      expect(find.byType(SeasonCanvas), findsNothing);
      expect(find.byType(SeasonLights), findsWidgets);
      expect(SeasonBulbs.light.value, (1.0, 1.0));
      r.push('/match/1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(turning(tester), isEmpty);
      await tester.pumpAndSettle();
      await close(tester);
    });

    testWidgets('it ends while the app is open: everything is put away', (tester) async {
      await open(tester, on: today(Occasion.christmas));
      expect(find.byType(SeasonCanvas), findsOneWidget);
      Seasons.use(const []);
      await tester.pump();
      await tester.pump();
      expect(find.byType(SeasonCanvas), findsNothing);
      expect(find.byType(SeasonLights), findsNothing);
      expect(SeasonLayer.stage.value, isNull);
      await close(tester);
    });

    testWidgets('the snow lies on the very pill of the tab bar', (tester) async {
      await open(tester, on: today(Occasion.christmas));
      final pill = SeasonShelf.onScreen()!;
      expect((pill.left, pill.width, pill.height), (21, 348, 62));
      expect(pill.contains(tester.getCenter(find.text('أ').first)), isTrue);
      expect(pill.bottom, lessThan(844));
      await close(tester);
    });
  });

  group('the admins', () {
    testWidgets('the form: the occasion coming first with its days, and each brings its own', (tester) async {
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(Palette.darkPalette),
          home: const SeasonEditor(),
        ),
      );
      Finder day(DateTime d) => find.textContaining('${d.year}/${d.month}/${d.day}');
      final now = DateTime.now();
      final first = Occasion.values.reduce((a, b) => seasonDays(b, now).from.isBefore(seasonDays(a, now).from) ? b : a);
      expect(day(seasonDays(first, now).from), findsOneWidget);
      await tester.tap(find.text('الكرسمس'));
      await tester.pump();
      expect(day(seasonDays(Occasion.christmas, now).from), findsOneWidget);
      expect(find.text('الهوا يجيب الصفحة وياه الثلج.'), findsOneWidget);
      await tester.tap(find.text('رأس السنة'));
      await tester.pump();
      expect(day(seasonDays(Occasion.newYear, now).to), findsOneWidget);
      // Played over the page, then gone by itself.
      await tester.tap(find.text('شوفها هسه'));
      await tester.pump();
      expect(find.byType(SeasonCanvas), findsOneWidget);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byType(SeasonCanvas), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    test('the words of each state', () {
      expect({for (final s in SeasonState.values) seasonStanding(s)}.length, SeasonState.values.length);
      expect(occasionName(Occasion.newYear), 'رأس السنة');
    });
  });
}
