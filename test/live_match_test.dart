import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/live_match.dart';
import 'package:al_malab/features/match/live_board.dart';
import 'package:al_malab/ui/score.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// A stand-in for the database (0073): counts goals by their id, as it does.
class _Db {
  final goals = <String, LiveGoal>{};
  final heard = <String>[];
  bool down = false;
  String? refuse;

  LiveMatch _now() => goals.values.fold(const LiveMatch(home: 0, away: 0), (l, g) => l.withGoal(g));

  void _answer() {
    if (down) throw const SocketException('no network');
    if (refuse != null) throw PostgrestException(message: refuse!, code: 'P0001');
  }

  Future<LiveMatch?> goal(String match, LiveGoal g) async {
    heard.add('goal ${g.side}${g.scorer == null ? '' : ' ${g.scorer}'}');
    _answer();
    goals[g.id] = LiveGoal(id: g.id, side: g.side, scorerId: g.scorerId ?? goals[g.id]?.scorerId, scorer: g.scorer ?? goals[g.id]?.scorer, minute: 7);
    return _now();
  }

  Future<LiveMatch?> undo(String match, String id) async {
    heard.add('undo');
    _answer();
    goals.remove(id);
    return _now();
  }
}

LiveKeeper _keeper(_Db db) =>
    LiveKeeper('m', const LiveMatch(home: 0, away: 0), sendGoal: db.goal, sendUndo: db.undo, retryAfter: const Duration(milliseconds: 20));

Widget _app(Widget child) => MaterialApp(
  theme: buildTheme(Palette.light),
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  test('only a real score is read; nothing is made up while nobody keeps it', () {
    expect(LiveMatch.fromJson(null), isNull);
    expect(LiveMatch.fromJson({'home': null, 'away': 0}), isNull);
    final l = LiveMatch.fromJson({
      'home': 1,
      'away': 0,
      'goals': [
        {'id': 'a', 'side': 'home', 'scorer_id': 'u', 'scorer': 'سجاد', 'minute': 12},
      ],
    })!;
    expect((l.home, l.away, l.goals.single.scorer, l.goals.single.minute), (1, 0, 'سجاد', 12));
  });

  test('the score can be kept from half an hour before kick-off until three hours after the end', () {
    ({bool near, bool inPlay, bool canStart}) at(String now, [String status = 'full']) =>
        livePhase(startsAt: '2027-01-05T17:00:00Z', endsAt: '2027-01-05T18:30:00Z', status: status, now: DateTime.parse(now));
    expect(at('2027-01-05T16:29:00Z').near, isFalse);
    expect(at('2027-01-05T16:30:00Z').canStart, isTrue);
    expect(at('2027-01-05T21:31:00Z').canStart, isFalse);
    expect(at('2027-01-05T18:00:00Z', 'completed').inPlay, isFalse);
  });

  test('a goal shows at once, then who scored it, then the database\'s minute', () async {
    final db = _Db();
    final k = _keeper(db);
    final g = k.add('home');
    expect(k.live!.home, 1);
    expect(k.live!.goals.single.minute, 0);
    k.name(g, 'u1', 'سجاد');
    expect(k.live!.goals.single.scorer, 'سجاد');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(k.settled, isTrue);
    expect(k.live!.home, 1);
    expect(k.live!.goals.single.minute, 7);
    expect(db.heard, ['goal home', 'goal home سجاد']);
    k.dispose();
  });

  test('without a network goals wait, in order, and go by themselves when it is back', () async {
    final db = _Db()..down = true;
    final k = _keeper(db);
    final first = k.add('home');
    k.add('away');
    k.undo(first.id);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(k.offline, isTrue);
    expect((k.live!.home, k.live!.away), (0, 1));
    expect(k.settled, isFalse);
    db.down = false;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(k.settled, isTrue);
    expect(k.offline, isFalse);
    expect(db.goals.values.map((g) => g.side), ['away']);
    expect((k.live!.home, k.live!.away), (0, 1));
    k.dispose();
  });

  test('a refusal takes the goal back and says why; it is not sent for ever', () async {
    final db = _Db()..refuse = 'live_match_over';
    final k = _keeper(db)..add('home');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(k.error, 'live_match_over');
    expect(k.live!.home, 0);
    expect(db.heard, hasLength(1));
    k.dispose();
  });

  test('each goal has an id of its own, as the database wants it', () {
    final ids = {for (var i = 0; i < 200; i++) newGoalId()};
    expect(ids, hasLength(200));
    expect(ids.every(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch), isTrue);
  });

  test('the clock runs from kick-off and stops at full time', () {
    final s = DateTime.utc(2027, 1, 5, 17), e = DateTime.utc(2027, 1, 5, 18, 30);
    expect(MatchClock.read(s, e, s.subtract(const Duration(minutes: 5))), '00:00');
    expect(MatchClock.read(s, e, s.add(const Duration(minutes: 34, seconds: 7))), '34:07');
    expect(MatchClock.read(s, e, e.add(const Duration(minutes: 9))), '90:00');
  });

  for (final keeps in [true, false]) {
    testWidgets(keeps ? 'the organizer has a goal button for each side' : 'everyone else watches: the score and the goals, no buttons', (tester) async {
      final now = DateTime.utc(2027, 1, 5, 17, 34);
      final added = <String>[];
      final taken = <String>[];
      await tester.pumpWidget(
        _app(
          LiveBoardView(
            live: const LiveMatch(
              home: 2,
              away: 1,
              goals: [
                LiveGoal(id: '1', side: 'home', scorerId: 'u1', scorer: 'سجاد كريم', minute: 4),
                LiveGoal(id: '2', side: 'away', minute: 18),
                LiveGoal(id: '3', side: 'home'),
              ],
            ),
            home: 'الفريق الأول',
            away: 'الفريق الثاني',
            startsAt: now.subtract(const Duration(minutes: 34)),
            endsAt: now.add(const Duration(minutes: 56)),
            now: () => now,
            onGoal: keeps ? added.add : null,
            onUndo: keeps ? (g) => taken.add(g.id) : null,
            onFinish: keeps ? () {} : null,
          ),
        ),
      );
      final figures = find.byType(ScoreFigure);
      expect(tester.widget<ScoreFigure>(figures.first).goals, 2);
      // The first team is on the right, its goals under it.
      expect(tester.getCenter(figures.first).dx, greaterThan(tester.getCenter(figures.last).dx));
      expect(find.text('34:00'), findsOneWidget);
      expect(find.text(st('live.goal')), keeps ? findsWidgets : findsNothing);
      if (keeps) {
        await tester.tap(find.bySemanticsLabel(st('live.addFor', {'team': 'الفريق الثاني'})));
        await tester.tap(find.bySemanticsLabel(st('live.undo', {'name': 'سجاد كريم'})));
        expect(added, ['away']);
        expect(taken, ['1']);
      } else {
        expect(find.text(st('live.finish')), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
