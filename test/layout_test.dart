import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/data/tournaments.dart';
import 'package:al_malab/data/tournament_logic.dart';
import 'package:al_malab/features/tournaments/tournaments.dart';
import 'package:al_malab/ui/bits.dart';
import 'package:al_malab/ui/form.dart';
import 'package:al_malab/ui/glass_tab_bar.dart';
import 'package:al_malab/ui/icons.dart';
import 'package:al_malab/ui/kit.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:al_malab/ui/match_card.dart';
import 'package:al_malab/ui/person.dart';
import 'package:al_malab/ui/score.dart';
import 'package:al_malab/ui/scoreboard.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// From a folded phone to a large iPad, with the text's usual size and the
/// largest the app follows.
const _phones = [
  (Size(280, 653), 1.35),
  (Size(320, 568), 1.0),
  (Size(320, 568), 1.35),
  (Size(360, 740), 1.0),
  (Size(390, 844), 1.0),
  (Size(390, 844), 1.35),
  (Size(430, 932), 1.0),
  (Size(844, 390), 1.0),
  (Size(1024, 1366), 1.0),
  (Size(1366, 1024), 1.35),
];

Future<void> _show(WidgetTester tester, Widget child, {Size size = const Size(390, 844), double scale = 1, double? width}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp.router(
      theme: buildTheme(Palette.darkPalette),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: page!,
      ),
      routerConfig: GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: width == null
                  ? child
                  : Align(
                      alignment: Alignment.topCenter,
                      child: SizedBox(width: width, child: child),
                    ),
            ),
          ),
          GoRoute(path: '/player/:id', builder: (_, s) => Text('page of ${s.pathParameters['id']}')),
        ],
      ),
    ),
  );
  await tester.pump();
}

/// The texts on the screen that end in dots.
List<String> _cut(WidgetTester tester) => [
  for (final p in tester.renderObjectList<RenderParagraph>(find.byType(RichText)))
    if (p.didExceedMaxLines) p.text.toPlainText(),
];

MatchCard _match({String status = 'open', required DateTime starts, String title = 'خماسي الجمعة'}) => MatchCard(
  id: 'm1',
  title: title,
  status: status,
  startsAt: starts.toUtc().toIso8601String(),
  endsAt: starts.add(const Duration(minutes: 90)).toUtc().toIso8601String(),
  format: '5v5',
  totalPlayers: 10,
  reservedSpots: 0,
  confirmedCount: 7,
  city: 'الموصل',
  pricePerPlayer: 5000,
  currency: 'IQD',
);

void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  group('the building blocks', () {
    testWidgets('Whole: a line that does not fit is drawn smaller, never cut', (tester) async {
      const name = 'الموقع على الخريطة';
      for (final width in [300.0, 90.0]) {
        await _show(tester, const Whole(T(name, maxLines: 1)), width: width);
        expect(_cut(tester), isEmpty);
        expect(tester.getRect(find.text(name)).width, lessThanOrEqualTo(width + 0.1));
      }
    });

    testWidgets('FilledRows: as many buttons in a row as fit, every row filled', (tester) async {
      Widget button(int n) => SizedBox(key: ValueKey(n), width: 120, height: 44);
      Rect at(int n) => tester.getRect(find.byKey(ValueKey(n)));
      final rows = FilledRows(children: [button(1), button(2), button(3)]);

      await _show(tester, rows, width: 380);
      expect([at(1).top, at(2).top, at(3).top], everyElement(0));
      // Read from the right, as wide as one another.
      expect(at(1).left, greaterThan(at(2).left));
      expect(at(1).width, closeTo((380 - 20) / 3, 0.1));

      await _show(tester, rows, width: 260);
      expect(at(1).top, at(2).top);
      expect(at(3).top, greaterThan(at(1).bottom));
      expect(at(3).width, closeTo(260, 0.1));

      await _show(tester, rows, width: 130);
      expect(at(2).top, greaterThan(at(1).bottom));
      expect(at(2).width, closeTo(130, 0.1));
    });

    testWidgets('Ends: at the two sides, or one under the other', (tester) async {
      const row = Ends(
        start: SizedBox(key: ValueKey('a'), width: 100, height: 20),
        end: SizedBox(key: ValueKey('b'), width: 100, height: 20),
      );
      Rect at(String k) => tester.getRect(find.byKey(ValueKey(k)));
      await _show(tester, row, width: 300);
      final side = at('a').right;
      expect(at('b').top, at('a').top);
      expect(side - at('b').left, closeTo(300, 0.1));
      await _show(tester, row, width: 180);
      expect(at('b').top, greaterThan(at('a').bottom));
    });

    testWidgets('WithButtons: beside the name, or under it where they would squeeze it', (tester) async {
      Rect at(String s) => tester.getRect(find.text(s));
      Widget row({bool buttons = true}) => WithButtons(
        buttons: [
          if (buttons) ...[
            SmallButton(icon: PhBold.check, label: 'قبول', tone: ButtonTone.accent, onTap: () {}),
            SmallButton(icon: PhBold.x, label: 'رفض', onTap: () {}),
          ],
        ],
        child: const Row(children: [Expanded(child: T('علي حسين'))]),
      );
      await _show(tester, row(), width: 390);
      expect(at('علي حسين').left, greaterThan(at('قبول').right));
      expect(at('قبول').left, greaterThan(at('رفض').right));
      expect(at('قبول').center.dy, closeTo(at('علي حسين').center.dy, 1));

      await _show(tester, row(), width: 260);
      expect(at('قبول').top, greaterThan(at('علي حسين').bottom));
      // As wide as one another, each name in the middle of its button.
      final yes = tester.getRect(find.byType(SmallButton).first), no = tester.getRect(find.byType(SmallButton).last);
      expect(yes.width, closeTo(no.width, 1));
      expect(yes.right - no.left, closeTo(260, 1));
      expect(yes.center.dx, inInclusiveRange(at('قبول').left, at('قبول').right + 24));

      // Larger text needs the second line sooner.
      await _show(tester, row(), width: 390, scale: 1.35);
      expect(at('قبول').top, greaterThan(at('علي حسين').bottom));

      await _show(tester, row(buttons: false), width: 260);
      expect(tester.getSize(find.byType(WithButtons)).height, tester.getSize(find.byType(Row)).height);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SideBySide: turning the phone keeps what is being written', (tester) async {
      final text = TextEditingController();
      addTearDown(text.dispose);
      final width = ValueNotifier<double>(320);
      addTearDown(width.dispose);
      Rect at(String k) => tester.getRect(find.byKey(ValueKey(k)));
      await _show(
        tester,
        ValueListenableBuilder(
          valueListenable: width,
          builder: (_, w, _) => Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: w,
              child: SideBySide(
                children: [
                  TextField(key: const ValueKey('one'), controller: text),
                  const TextField(key: ValueKey('two')),
                ],
              ),
            ),
          ),
        ),
      );
      expect(at('one').top, at('two').top);
      await tester.tap(find.byKey(const ValueKey('one')));
      await tester.enterText(find.byKey(const ValueKey('one')), 'خماسي');
      width.value = 200;
      await tester.pump();
      expect(at('two').top, greaterThan(at('one').bottom));
      expect(text.text, 'خماسي');
      expect(tester.state<EditableTextState>(find.byType(EditableText).first).widget.focusNode.hasFocus, isTrue);
    });

    testWidgets('Segmented: all its names whole, in one size', (tester) async {
      for (final (size, scale) in _phones) {
        await _show(
          tester,
          Padding(
            padding: const EdgeInsets.all(20),
            child: Segmented<int>(options: const [(0, 'الحالية'), (1, 'السابقة'), (2, 'بطولاتي')], value: 0, onChanged: (_) {}),
          ),
          size: size,
          scale: scale,
        );
        final sizes = tester.widgetList<T>(find.byType(T)).map((t) => t.size).toSet();
        expect(sizes, hasLength(1), reason: '$size $scale');
        expect(_cut(tester), isEmpty, reason: '$size $scale');
        expect(tester.takeException(), isNull, reason: '$size $scale');
      }
    });

    testWidgets("Hint: a field's placeholder is never cut", (tester) async {
      for (final (size, scale) in _phones) {
        await _show(
          tester,
          Padding(
            padding: const EdgeInsets.all(20),
            child: TextField(
              decoration: InputDecoration(hint: Hint(st('discovery.searchPlaceholder')), prefixIcon: const Icon(PhRegular.magnifyingGlass)),
            ),
          ),
          size: size,
          scale: scale,
        );
        expect(_cut(tester), isEmpty, reason: '$size $scale');
        final box = tester.getRect(find.byType(TextField)), hint = tester.getRect(find.text(st('discovery.searchPlaceholder')));
        expect(hint.left, greaterThanOrEqualTo(box.left), reason: '$size $scale');
        expect(hint.right, lessThanOrEqualTo(box.right), reason: '$size $scale');
      }
    });

    testWidgets('Fact: the value beside its name, or under it where it is tight', (tester) async {
      const fact = Fact(label: 'التواريخ', value: 'الأحد 10/01/2027');
      Rect at(String s) => tester.getRect(find.text(s));
      await _show(tester, fact, width: 340);
      expect(at('الأحد 10/01/2027').top, at('التواريخ').top);
      await _show(tester, fact, width: 220);
      expect(at('الأحد 10/01/2027').top, greaterThanOrEqualTo(at('التواريخ').bottom));
    });

    testWidgets('a sheet keeps its last line in sight, however long the list', (tester) async {
      for (final (size, scale) in _phones) {
        await _show(
          tester,
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showSheet<void>(
                  context,
                  title: 'كيف كانت المباراة؟',
                  builder: (_) => Column(children: [for (var i = 0; i < 40; i++) SizedBox(height: 60, child: T('لاعب $i'))]),
                  footer: (_) => const Padding(padding: EdgeInsets.all(12), child: T('لاحقاً')),
                ),
                child: const Text('open'),
              ),
            ),
          ),
          size: size,
          scale: scale,
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final last = tester.getRect(find.text('لاحقاً'));
        expect(last.bottom, lessThanOrEqualTo(size.height), reason: '$size $scale');
        expect(find.text('لاحقاً').hitTestable(), findsOneWidget, reason: '$size $scale');
        expect(tester.takeException(), isNull, reason: '$size $scale');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  testWidgets('nothing here yet: in the middle of the page on every screen', (tester) async {
    for (final (size, scale) in _phones) {
      await _show(
        tester,
        const EmptyState(icon: PhFill.soccerBall, title: 'المباراة غير موجودة', body: 'ربما حُذفت أو كان الرابط قديماً.'),
        size: size,
        scale: scale,
      );
      final title = tester.getRect(find.text('المباراة غير موجودة'));
      expect(title.center.dx, closeTo(size.width / 2, 1), reason: '$size $scale');
      expect(title.left, greaterThanOrEqualTo(16), reason: '$size $scale');
      expect(title.right, lessThanOrEqualTo(size.width - 16), reason: '$size $scale');
      expect(tester.takeException(), isNull, reason: '$size $scale');
      if (size.height > 600) {
        final icon = tester.getRect(find.byIcon(PhFill.soccerBall)), body = tester.getRect(find.textContaining('ربما'));
        expect((icon.top + body.bottom) / 2, closeTo(size.height / 2, 30), reason: '$size $scale');
      }
    }
  });

  testWidgets("a result reads as the teams' names do: the first team's goals on the right", (tester) async {
    final handle = tester.ensureSemantics();
    await _show(tester, const Center(child: Score(home: 12, away: 9, size: 40, color: Colors.white)));
    expect(tester.getCenter(find.text('12')).dx, greaterThan(tester.getCenter(find.text('9')).dx));
    expect(find.bySemanticsLabel('12، 9'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a person opens their page; who deleted their account has none', (tester) async {
    await _show(
      tester,
      const Column(
        children: [
          PersonTap(id: 'u1', name: 'علي', child: Text('علي')),
          PersonTap(id: 'u2', name: ' ', child: Text('حساب محذوف')),
          PersonTap(id: null, name: 'ضيف', child: Text('ضيف')),
        ],
      ),
    );
    await tester.tap(find.text('حساب محذوف'));
    await tester.tap(find.text('ضيف'));
    await tester.pumpAndSettle();
    expect(find.textContaining('page of'), findsNothing);
    await tester.tap(find.text('علي'));
    await tester.pumpAndSettle();
    expect(find.text('page of u1'), findsOneWidget);
  });

  test('where a match stands, by the clock too', () {
    final now = DateTime.utc(2026, 12, 31, 20);
    String phase(String status, Duration from) {
      final starts = now.add(from);
      return matchPhase(status, starts.toIso8601String(), starts.add(const Duration(minutes: 90)).toIso8601String(), now);
    }

    expect(phase('open', const Duration(hours: 1)), 'open');
    expect(phase('open', const Duration(minutes: -30)), 'in_progress');
    expect(phase('full', const Duration(minutes: -30)), 'in_progress');
    expect(phase('open', const Duration(hours: -3)), 'completed');
    expect(phase('completed', const Duration(minutes: -30)), 'completed');
    expect(phase('cancelled', const Duration(minutes: -30)), 'cancelled');
    expect(phase('draft', const Duration(hours: -3)), 'draft');
  });

  testWidgets('match cards and the board: nothing out of its place, whatever the phone', (tester) async {
    final soon = DateTime.now().add(const Duration(days: 1));
    const long = 'مباراة الخميس بين شباب حي الزهور وشباب الجانب الأيمن';
    for (final (size, scale) in _phones) {
      await _show(
        tester,
        SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Scoreboard(
                match: _match(starts: soon, title: long),
                faces: const [
                  Face(id: 'a', name: 'علي'),
                  Face(id: 'b', name: 'حسن'),
                ],
                kicker: 'مباراتك القادمة',
                onTap: () {},
              ),
              MatchTicketCard(
                match: _match(starts: soon, title: long),
                faces: const [Face(id: 'a', name: 'علي')],
                onTap: () {},
              ),
              SizedBox(
                width: 240,
                child: MatchTicketSmall(
                  match: _match(starts: soon, title: long),
                  faces: const [Face(id: 'a', name: 'علي')],
                  onTap: () {},
                ),
              ),
            ],
          ),
        ),
        size: size,
        scale: scale,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: '$size $scale');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a cup: names whole beside their figures, or above them on a narrow phone', (tester) async {
    Fixture f(String id, String home, String away, int? h, int? a) => Fixture({
      'id': id,
      'stage': 'group',
      'round': 1,
      'position': 1,
      'group_label': 'A',
      'home_team_id': home,
      'away_team_id': away,
      'status': h == null ? 'scheduled' : 'completed',
      'home_score': h,
      'away_score': a,
      'result_status': h == null ? 'none' : 'confirmed',
    });
    // The test's letters are squares, far wider than a phone's: short words.
    const names = {'t1': 'نجوم الزهور', 't2': 'أسود الحي'};
    final fixtures = [f('a', 't1', 't2', 3, 1)];
    for (final (size, scale) in _phones) {
      await _show(
        tester,
        ListView(
          padding: const EdgeInsets.all(20),
          children: [
            StandingsTable(teamIds: const ['t1', 't2'], fixtures: fixtures, names: names, rules: const PointsRules(), order: const ['t1', 't2']),
            FixtureList(
              fixtures: fixtures,
              names: names,
              organizer: false,
              managedTeamIds: const [],
              inProgress: true,
              actions: (result: (f, h, a, hp, ap) {}, confirm: (f) {}, dispute: (f, r) {}, schedule: (f, w, n) {}),
            ),
          ],
        ),
        size: size,
        scale: scale,
      );
      expect(tester.takeException(), isNull, reason: '$size $scale');
      expect(_cut(tester), isEmpty, reason: '$size $scale');
      final score = tester.getRect(find.byType(Score));
      final home = tester.getRect(find.descendant(of: find.byType(FixtureList), matching: find.text('نجوم الزهور')));
      final away = tester.getRect(find.descendant(of: find.byType(FixtureList), matching: find.text('أسود الحي')));
      if (size.width < 300) {
        // One above the other, the first team first.
        expect(home.bottom, lessThanOrEqualTo(score.top), reason: '$size $scale');
        expect(away.top, greaterThanOrEqualTo(score.bottom), reason: '$size $scale');
      } else if (scale == 1 && size.width >= 390) {
        expect(home.left, greaterThan(score.right), reason: '$size $scale');
        expect(away.right, lessThan(score.left), reason: '$size $scale');
      }
    }
  });

  testWidgets('the tab bar: phone-sized in the middle of a tablet, its names in one size', (tester) async {
    for (final (size, scale) in _phones) {
      await _show(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: GlassTabBar(
            items: const [
              TabItem(label: 'الرئيسية', icon: PhRegular.house, activeIcon: PhFill.house),
              TabItem(label: 'المباريات', icon: PhRegular.soccerBall, activeIcon: PhFill.soccerBall),
              TabItem(label: 'الملاعب', icon: PhRegular.court, activeIcon: PhFill.court),
              TabItem(label: 'الرسائل', icon: PhRegular.chatsCircle, activeIcon: PhFill.chatsCircle, badge: 3),
              TabItem(label: 'حسابي', icon: PhRegular.userCircle, activeIcon: PhFill.userCircle),
            ],
            index: 0,
            onSelect: (_) {},
          ),
        ),
        size: size,
        scale: scale,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: '$size $scale');
      final first = tester.getCenter(find.text('الرئيسية').first).dx, last = tester.getCenter(find.text('حسابي').first).dx;
      // From the right, never wider than a large phone, and in the middle.
      expect(first, greaterThan(last), reason: '$size $scale');
      expect(first - last, lessThan(480), reason: '$size $scale');
      expect((first + last) / 2, closeTo(size.width / 2, 2), reason: '$size $scale');
    }
    await tester.pumpWidget(const SizedBox());
  });
}
