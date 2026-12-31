import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Clip, PictureRecorder;

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/format.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/admin/season_section.dart';
import 'package:al_malab/features/season/season.dart';
import 'package:al_malab/features/season/season_layer.dart';
import 'package:al_malab/features/season/season_relief.dart';
import 'package:al_malab/features/season/season_snow.dart';
import 'package:al_malab/features/season/season_stage.dart';
import 'package:al_malab/features/season/season_turn.dart';
import 'package:al_malab/ui/glass_tab_bar.dart';
import 'package:al_malab/ui/icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// New Year's look over the app, as the admins set it (…0067, …0071).
void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));
  tearDown(() => Seasons.use(const []));

  DateTime at(String iso) => DateTime.parse(iso);
  Map<String, Object?> row(String id, String starts, String ends, {String occasion = 'new_year', Object? effects = const ['fireworks'], bool active = true}) =>
      {'id': id, 'occasion': occasion, 'effects': effects, 'transition': true, 'starts_at': starts, 'ends_at': ends, 'active': active};
  Season season(String id, String starts, String ends, {bool active = true}) => readSeasons({
    'items': [row(id, starts, ends, active: active)],
  }).single;

  // The same cases as the site's (tests/unit/season.test.ts).
  group('which one shows', () {
    final now = at('2026-12-31T19:00:00Z');
    final long = season('long', '2026-12-23T21:00:00Z', '2027-01-06T21:00:00Z');
    final eve = season('eve', '2026-12-30T21:00:00Z', '2027-01-01T21:00:00Z');
    final eveOff = season('eve', '2026-12-30T21:00:00Z', '2027-01-01T21:00:00Z', active: false);

    test("read from the setting, and whatever isn't whole is left out", () {
      final whole = row('eve', '2026-12-30T21:00:00Z', '2027-01-01T21:00:00Z', effects: ['lights', 'fireworks', 'dragons']);
      final read = readSeasons({
        'items': [
          whole,
          {...whole, 'occasion': 'eid'},
          // What is left of the Christmas there was.
          {...whole, 'occasion': 'christmas'},
          {...whole, 'starts_at': 'soon'},
          {...whole, 'ends_at': null},
          null,
          7,
        ],
      });
      expect(read.single.effects, [SeasonEffect.fireworks, SeasonEffect.lights]);
      expect((read.single.starts, read.single.ends), (eve.starts, eve.ends));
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
      expect(seasonAt([long, eve], now)?.id, 'eve');
      expect(seasonAt([long, eveOff], now)?.id, 'long');
      expect(seasonAt([eve], eve.starts.subtract(const Duration(milliseconds: 1))), isNull);
      expect(seasonAt([eve], eve.starts)?.id, 'eve');
      expect(seasonAt([eve], eve.ends), isNull);
    });

    test('when to look again', () {
      expect(nextSeasonChange([long, eve], now), eve.ends);
      expect(nextSeasonChange([long, eve], at('2026-12-24T00:00:00Z')), eve.starts);
      expect(nextSeasonChange([eveOff], now), isNull);
      expect(nextSeasonChange([eve], at('2027-02-01T00:00:00Z')), isNull);
    });

    test('where each stands', () {
      final shown = seasonAt([long, eve], now);
      expect(seasonState(eve, shown, now), SeasonState.on);
      expect(seasonState(long, shown, now), SeasonState.waiting);
      expect(seasonState(season('next', '2027-12-30T21:00:00Z', '2028-01-01T21:00:00Z'), shown, now), SeasonState.coming);
      expect(seasonState(eveOff, shown, now), SeasonState.off);
      expect(seasonState(eveOff, shown, at('2027-02-01T00:00:00Z')), SeasonState.ended);
    });

    test("this time's days until they are over, then next year's", () {
      (String, String) days(String iso) {
        final d = seasonDays(at(iso));
        return (d.from.toString().split(' ').first, d.to.toString().split(' ').first);
      }

      expect(days('2026-12-31T19:00:00Z'), ('2026-12-31', '2027-01-01'));
      expect(days('2026-11-01T00:00:00Z'), ('2026-12-31', '2027-01-01'));
      // Still New Year's Day in Baghdad, then not.
      expect(days('2027-01-01T20:00:00Z'), ('2026-12-31', '2027-01-01'));
      expect(days('2027-01-01T21:00:00Z'), ('2027-12-31', '2028-01-01'));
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

  Season today({List<SeasonEffect> effects = SeasonEffect.values, bool transition = true}) => Season(
    id: 'today',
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

    SeasonStage stage(WidgetTester tester, List<SeasonEffect> effects) {
      final s = SeasonStage(
        vsync: tester,
        look: SeasonLook(effects: effects),
        random: math.Random(1),
      )..size = const Size(390, 844);
      addTearDown(s.dispose);
      return s;
    }

    testWidgets('opening the app: snow over all of the screen, for as long as somebody is there', (tester) async {
      final s = stage(tester, SeasonEffect.values);
      expect(s.running, isFalse);
      s.arrive();
      // It was snowing already: at the top, in the middle and at the foot alike.
      expect(s.air.flakes, inInclusiveRange(80, 95));
      List<int> thirds() => [for (var i = 0; i < 3; i++) s.places.where((p) => p.dy >= i * 844 / 3 && p.dy < (i + 1) * 844 / 3).length];
      expect(thirds(), everyElement(greaterThan(12)));
      for (var i = 0; i < 60; i++) {
        await play(tester, s, 1, dark: i.isEven, every: 30);
        expect(s.air.flakes, inInclusiveRange(60, 95));
      }
      expect(thirds(), everyElement(greaterThan(8)));
      expect((s.air.sparks, s.air.papers), (0, 0));
      // A touch: it goes on. Left alone, it is let rest.
      s.stir();
      await play(tester, s, 60, every: 60);
      expect(s.air.flakes, greaterThan(50));
      await play(tester, s, 40, every: 60);
      expect((s.air, s.running), ((flakes: 0, sparks: 0, papers: 0, rockets: 0), false));
      s.stir();
      expect(s.running, isTrue);
      await play(tester, s, 10, every: 60);
      expect(s.air.flakes, greaterThan(30));
      s.quiet();
      await play(tester, s, 6);
      expect((s.air, s.running), ((flakes: 0, sparks: 0, papers: 0, rockets: 0), false));
    });

    testWidgets('midnight: a few small fireworks, a football among them, and a little confetti', (tester) async {
      final s = stage(tester, const [SeasonEffect.fireworks, SeasonEffect.confetti]);
      s.arrive();
      expect(s.running, isFalse);
      s.midnight();
      var sparks = 0, papers = 0;
      for (var i = 0; i < 40; i++) {
        await play(tester, s, .25, dark: i.isEven);
        sparks = math.max(sparks, s.air.sparks);
        papers = math.max(papers, s.air.papers);
      }
      expect(sparks, inInclusiveRange(40, 260));
      expect(papers, 30);
      await play(tester, s, 6);
      expect((s.air, s.running), ((flakes: 0, sparks: 0, papers: 0, rockets: 0), false));
    });

    testWidgets('a quiet page: nothing new, what is in the air is gone soon', (tester) async {
      final s = stage(tester, SeasonEffect.values)
        ..arrive()
        ..midnight();
      await play(tester, s, 1);
      s.quiet();
      await play(tester, s, 6);
      expect((s.air, s.running), ((flakes: 0, sparks: 0, papers: 0, rockets: 0), false));
    });

    testWidgets('a phone that falls behind gets less of it', (tester) async {
      final s = SeasonStage(
        vsync: tester,
        look: const SeasonLook(effects: [SeasonEffect.snow]),
      )..size = const Size(390, 844);
      s.arrive();
      for (var i = 0; i < 46; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(s.quality, .55);
      for (var i = 0; i < 200; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(s.quality, inExclusiveRange(.15, .35));
      s.dispose();
    });
  });

  // Three bars and a dot, standing in for the letters.
  final name = SnowName(
    size: const Size(90, 42),
    pieces: [
      for (final at in [
        for (final x in const [0.0, 40.0, 80.0])
          for (var i = 0; i < 80; i++) Offset(x + i % 4 * 2, (i ~/ 4) * 2),
        const Offset(60, 42),
      ])
        (from: Rect.zero, at: at, mass: 1.0, beside: const <int>[]),
    ],
  );

  group('the snow on the bar', () {
    const middle = 348 / 2;
    SeasonSnow snowOf(WidgetTester tester, {List<SnowFeel>? felt}) {
      final snow = SeasonSnow(vsync: tester, random: math.Random(3), onFeel: felt?.add)
        ..fit(const Size(348, 62))
        ..write(name)
        ..arrive();
      return snow;
    }

    Future<void> run(WidgetTester tester, SeasonSnow snow, double seconds) async {
      for (var i = 0; i < seconds * 60; i++) {
        await tester.pump(const Duration(microseconds: 16667));
        if (i % 10 == 0) snow.paint(Canvas(PictureRecorder()), dark: i.isEven, ground: const Color(0xFF0A0E0B));
      }
    }

    Duration ms(int v) => Duration(milliseconds: v);

    testWidgets('it falls into the name, moves on, then rests', (tester) async {
      final snow = snowOf(tester);
      expect(snow.count.home, 0);
      await run(tester, snow, 9);
      expect(snow.count, (home: 241, held: 0, astray: 0));
      expect(snow.running, isTrue);
      await run(tester, snow, 80);
      expect(snow.running, isFalse);
      snow.dispose();
    });

    testWidgets('its own touches only: the name and what lies on the bar, never the tabs', (tester) async {
      final snow = snowOf(tester);
      expect(snow.covers(const Offset(middle, 5)), isFalse);
      expect(snow.covers(const Offset(middle, -5)), isTrue);
      expect(snow.covers(const Offset(middle, -30)), isTrue);
      expect(snow.covers(const Offset(60, -30)), isFalse);
      snow.word = false;
      expect(snow.covers(const Offset(middle, -30)), isFalse);
      expect(snow.covers(const Offset(60, -5)), isTrue);
      await run(tester, snow, 3);
      snow.dispose();
    });

    testWidgets('a tap bursts it, and it writes itself again', (tester) async {
      final felt = <SnowFeel>[], snow = snowOf(tester, felt: felt);
      await run(tester, snow, 7);
      snow
        ..press(const Offset(middle, -20), ms(0))
        ..release();
      expect(felt, [SnowFeel.burst]);
      expect(snow.count.astray, greaterThan(30));
      await run(tester, snow, 7);
      expect(snow.count, (home: 241, held: 0, astray: 0));
      snow.dispose();
    });

    testWidgets('a slow finger rolls a ball, thrown when let go', (tester) async {
      final felt = <SnowFeel>[], snow = snowOf(tester, felt: felt);
      await run(tester, snow, 7);
      snow.press(const Offset(middle + 45, -20), ms(0), lift: 26);
      await run(tester, snow, .2);
      for (var i = 0; i < 45; i++) {
        snow.move(Offset(middle + 45 - i * 2, -20), ms(200 + i * 16));
        await run(tester, snow, 1 / 60);
      }
      final held = snow.count.held;
      expect(held, inInclusiveRange(150, 230));
      for (var i = 0; i < 5; i++) {
        snow.move(Offset(middle - 45 + i * 6, -20 - i * 9), ms(930 + i * 16));
      }
      snow.release();
      expect(snow.count.held, held);
      await run(tester, snow, 2);
      expect(snow.count.held, 0);
      expect(felt, [SnowFeel.grip, SnowFeel.land]);
      await run(tester, snow, 8);
      expect(snow.count, (home: 241, held: 0, astray: 0));
      snow.dispose();
    });

    testWidgets('a quick swipe scatters it', (tester) async {
      final snow = snowOf(tester);
      await run(tester, snow, 7);
      snow.press(const Offset(middle - 60, -20), ms(0));
      for (var i = 1; i < 9; i++) {
        snow.move(Offset(middle - 60 + i * 16, -20), ms(i * 16));
        await run(tester, snow, 1 / 60);
      }
      snow.release();
      expect(snow.count.held, 0);
      expect(snow.count.astray, greaterThan(60));
      await run(tester, snow, 8);
      expect(snow.count.home, 241);
      snow.dispose();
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
          body: SeasonReach(child: shell),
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
    SeasonShelf.name = name;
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
      final r = await open(tester, on: today());
      expect(find.byType(SeasonCanvas), findsOneWidget);
      expect(find.byType(SeasonLights), findsWidgets);
      expect(SeasonLayer.stage.value!.running, isTrue);
      expect(SeasonShelf.snow.value, isNotNull);
      await tester.tapAt(const Offset(200, 500));
      r.push('/match/1');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final turn = turning(tester).single;
      expect(turn.at, const Offset(200, 500));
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
      final r = await open(tester, on: today(), platform: TargetPlatform.android);
      r.push('/match/1');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(turning(tester), hasLength(1));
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
      await open(tester, on: today());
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
      final r = await open(tester, on: today());
      expect(SeasonLayer.stage.value!.air.flakes, greaterThan(8));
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
      await open(tester, on: today());
      final stage = SeasonLayer.stage.value!;
      showDialog<void>(context: root.currentContext!, builder: (_) => const Text('سؤال'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<SeasonCanvas>(find.byType(SeasonCanvas)).away, isTrue);
      final before = stage.air;
      await tester.pump(const Duration(seconds: 30));
      expect(stage.air, before);
      root.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<SeasonCanvas>(find.byType(SeasonCanvas)).away, isFalse);
      expect(stage.running, isTrue);
      await close(tester);
    });

    testWidgets('the name on the home page, a drift on the others, and a touch on it is its own', (tester) async {
      await open(tester, on: today());
      final snow = SeasonShelf.snow.value!, bar = SeasonShelf.onScreen()!;
      expect(snow.word, isTrue);
      for (var i = 0; i < 500; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(snow.count.home, 241);
      // High over the bar, where the page itself is: the snow bursts all the same.
      await tester.tapAt(Offset(bar.center.dx, bar.top - 34));
      expect(snow.count.astray, greaterThan(20));
      await tester.tap(find.text('ب').first);
      await tester.pump();
      expect(SeasonPages.tab, 1);
      expect(snow.word, isFalse);
      await close(tester);
      expect(SeasonShelf.snow.value, isNull);
      expect(GlassTabBar.above, 0);
    });

    testWidgets('reduced motion: the lights alone, still, and plain page changes', (tester) async {
      final r = await open(tester, on: today(), still: true);
      expect(find.byType(SeasonCanvas), findsNothing);
      expect(find.byType(SeasonLights), findsWidgets);
      expect(SeasonShelf.snow.value, isNull);
      r.push('/match/1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(turning(tester), isEmpty);
      await tester.pumpAndSettle();
      await close(tester);
    });

    testWidgets('it ends while the app is open: everything is put away', (tester) async {
      await open(tester, on: today());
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
      await open(tester, on: today());
      final pill = SeasonShelf.onScreen()!;
      expect((pill.left, pill.width, pill.height), (21, 348, 62));
      expect(pill.contains(tester.getCenter(find.text('أ').first)), isTrue);
      expect(pill.bottom, lessThan(844));
      await close(tester);
    });
  });

  group('the admins', () {
    testWidgets('the form: New Year with its days', (tester) async {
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
      Finder day(DateTime d) => find.textContaining(dayMonthYear(d));
      final now = DateTime.now();
      expect(day(seasonDays(now).from), findsOneWidget);
      expect(day(seasonDays(now).to), findsOneWidget);
      expect(find.text('الكرسمس'), findsNothing);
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
    });
  });
}
