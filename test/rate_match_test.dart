import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/match_detail.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/data/rating.dart';
import 'package:al_malab/data/repository.dart' show dbCode;
import 'package:al_malab/features/match/rate_match.dart';
import 'package:al_malab/features/match/rate_prompt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

final _now = DateTime.utc(2026, 12, 31, 20);
const _match = 'aaaaaaaa-0000-4000-8000-000000000001';

/// A match that ended an hour ago, as the database sends it.
Map<String, dynamic> _row({String status = 'open', Duration ended = const Duration(hours: 1), DateTime? now}) {
  final end = (now ?? _now).subtract(ended);
  return {
    'id': _match,
    'title': 'خماسي الجمعة',
    'status': status,
    'starts_at': end.subtract(const Duration(minutes: 90)).toIso8601String(),
    'ends_at': end.toIso8601String(),
    'total_players': 10,
    'reserved_spots': 0,
    'confirmed_count': 3,
    'match_type': 'open',
    'join_policy': 'open',
    'organizer_id': 'org',
    'venue_id': 'v1',
    'venue': {'id': 'v1', 'name': 'ملعب النخيل'},
    'organizer': {'id': 'org', 'display_name': 'سلام المنظم'},
  };
}

Map<String, dynamic> _player(String id, {String? attendance, String status = 'confirmed'}) => {
  'id': 'p-$id',
  'user_id': id,
  'status': status,
  'attendance': attendance,
  'profile': {'id': id, 'display_name': 'لاعب $id'},
};

MatchPage _page(Map<String, dynamic> match, List<Map<String, dynamic>> roster, {Set<String> rated = const {}, bool runsVenue = false}) => MatchPage(
  match: MatchDetail(match),
  isOrganizer: false,
  mySide: null,
  roster: roster.map(RosterRow.new).toList(),
  waitlist: const [],
  invitations: const [],
  events: const [],
  myParticipant: null,
  waitlistPosition: null,
  invitationId: null,
  conversationId: null,
  rated: rated,
  runsVenue: runsVenue,
);

/// What the app sent, and what the database answers.
final _sent = <(String, Map<String, dynamic>)>[];
Object? _toRate;
String? _refusal;

Future<http.Response> _answer(http.Request r) async {
  http.Response json(Object? v, [int code = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(v)), code, headers: {'content-type': 'application/json; charset=utf-8'}, request: r);
  final path = r.url.path.split('/rest/v1/').last;
  if (path.startsWith('rpc/')) {
    final fn = path.substring(4);
    if (fn == 'match_to_rate') return json(_toRate);
    if (fn.startsWith('submit_')) {
      _sent.add((fn, jsonDecode(r.body) as Map<String, dynamic>));
      if (_refusal != null) return json({'code': '23505', 'message': _refusal, 'details': null, 'hint': null}, 409);
      return json('00000000-0000-4000-8000-0000000000aa');
    }
    return json(null);
  }
  if (path == 'matches') return json([_row(now: DateTime.now())]);
  if (path == 'match_participants' && r.url.queryParameters['user_id'] == null) return json([_player('me'), _player('b')]);
  return json(const []);
}

Future<void> _show(WidgetTester tester, Widget child, {double scale = 1, Size size = const Size(320, 568)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp.router(
      theme: buildTheme(Palette.light),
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
            builder: (_, _) => Scaffold(body: child),
          ),
          GoRoute(path: '/player/:id', builder: (_, s) => Text('page of ${s.pathParameters['id']}')),
        ],
      ),
    ),
  );
  await tester.pump();
}

/// The nth star of a rating, found by what it rates.
Finder _star(String rating, int n) => find.descendant(of: find.bySemanticsLabel(rating), matching: find.bySemanticsLabel('$n من 5')).first;

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test', httpClient: MockClient(_answer));
  });
  setUp(() {
    _sent.clear();
    _refusal = null;
    _toRate = null;
  });

  group('who rates whom', () {
    test('a match is over when marked so, or once its time has passed; a cancelled one or a draft never is', () {
      final end = _now.toIso8601String();
      expect(isOver('completed', end, _now.subtract(const Duration(days: 1))), isTrue);
      for (final s in ['open', 'full', 'confirmed', 'in_progress']) {
        expect(isOver(s, end, _now), isTrue);
        expect(isOver(s, end, _now.subtract(const Duration(minutes: 1))), isFalse);
      }
      expect(isOver('cancelled', end, _now.add(const Duration(days: 1))), isFalse);
      expect(isOver('draft', end, _now.add(const Duration(days: 1))), isFalse);
    });

    test('whoever was in it: the venue, the organizer (on organising too), and those who came', () {
      final r = ratingOf(
        _page(_row(), [_player('me'), _player('b'), _player('c', attendance: 'no_show')]),
        me: 'me',
        now: _now,
      )!;
      expect(r.subjects.map((s) => s.id), ['v1', 'org', 'b']);
      expect(r.subjects.map((s) => s.parts.length), [0, 4, 3]);
      expect(r.left(), 3);
      expect(
        ratingOf(
          _page(_row(), [_player('me'), _player('b')], rated: {'v1', 'org'}),
          me: 'me',
          now: _now,
        )!.left(),
        1,
      );
    });

    test('not a stranger, nor one who did not come, nor before its end or after the days for it', () {
      final roster = [_player('me'), _player('b')];
      expect(ratingOf(_page(_row(), roster), me: 'other', now: _now), isNull);
      expect(
        ratingOf(
          _page(_row(), [_player('me', attendance: 'no_show'), _player('b')]),
          me: 'me',
          now: _now,
        ),
        isNull,
      );
      expect(
        ratingOf(
          _page(_row(ended: const Duration(minutes: -5)), roster),
          me: 'me',
          now: _now,
        ),
        isNull,
      );
      expect(
        ratingOf(
          _page(_row(ended: const Duration(days: 15)), roster),
          me: 'me',
          now: _now,
        ),
        isNull,
      );
      expect(
        ratingOf(
          _page(_row(status: 'cancelled'), roster),
          me: 'me',
          now: _now,
        ),
        isNull,
      );
    });

    test('the organizer rates the players; whoever runs the venue does not rate it', () {
      final r = ratingOf(_page(_row(), [_player('b')], runsVenue: true), me: 'org', now: _now)!;
      expect(r.subjects.map((s) => s.id), ['b']);
      expect(ratingOf(_page(_row(), const [], runsVenue: true), me: 'org', now: _now), isNull);
    });

    test("the database's own reason is told, not a general refusal", () {
      String code(String message, String c) => dbCode(PostgrestException(message: message, code: c));
      expect(code('review_not_eligible', '42501'), 'review_not_eligible');
      expect(code('permission denied for table reviews', '42501'), 'forbidden');
      expect(code('new row violates row-level security policy for table "reviews"', '42501'), 'forbidden');
      expect(code('Could not find the function public.match_to_rate', 'PGRST202'), 'feature_not_ready');
    });
  });

  testWidgets('one tap rates the whole of a player, a part can be changed, and what was sent stays ticked', (tester) async {
    final handle = tester.ensureSemantics();
    var done = 0;
    final rating = ratingOf(_page(_row(), [_player('me'), _player('b')]), me: 'me', now: _now)!;
    // The smallest phone with large text: nothing runs out of its row.
    await _show(
      tester,
      SingleChildScrollView(
        child: RateMatch(rating: rating, onAllDone: () => done++),
      ),
      scale: 1.35,
    );
    expect(find.text(st('review.submit')), findsNothing);

    await tester.tap(_star('قيّم سلام المنظم', 5));
    await tester.pumpAndSettle();
    expect(find.text(st('review.organization')), findsOneWidget);
    await tester.tap(_star(st('review.punctuality'), 3));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(st('review.submit')));
    await tester.tap(find.text(st('review.submit')));
    await tester.pumpAndSettle();
    expect(
      _sent.single,
      (
        'submit_player_review',
        {'p_match_id': _match, 'p_subject_user_id': 'org', 'p_reliability': 5, 'p_punctuality': 3, 'p_sportsmanship': 5, 'p_organization': 5},
      ).toMatcher(),
    );
    expect(find.text(st('review.rated')), findsOneWidget);
    expect(done, 0);

    // A finger drawn across the stars (they fill from the right).
    final first = tester.getCenter(_star('قيّم ملعب النخيل', 1));
    final fourth = tester.getCenter(_star('قيّم ملعب النخيل', 4));
    expect(first.dx, greaterThan(fourth.dx));
    final finger = await tester.startGesture(first);
    await finger.moveTo(Offset((first.dx + fourth.dx) / 2, first.dy));
    await finger.moveTo(fourth);
    await finger.up();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(st('review.submit')));
    await tester.tap(find.text(st('review.submit')));
    await tester.pumpAndSettle();
    expect(_sent.last, ('submit_venue_review', {'p_venue_id': 'v1', 'p_rating': 4, 'p_match_id': _match}).toMatcher());

    // Rated already on another phone: done all the same, and that was the last.
    _refusal = 'already_reviewed';
    await tester.ensureVisible(_star('قيّم لاعب b', 2));
    await tester.tap(_star('قيّم لاعب b', 2));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(st('review.submit')));
    await tester.tap(find.text(st('review.submit')));
    await tester.pumpAndSettle();
    expect(find.text(st('review.rated')), findsNWidgets(3));
    expect(find.text(st('review.thanks')), findsOneWidget);
    expect(done, 1);
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  testWidgets('on the page: four at first, those left to rate before the rest, and the rest on a tap', (tester) async {
    final page = _page(_row(), [_player('me'), for (final p in 'abcdef'.split('')) _player(p)], rated: {'v1', 'a'});
    final rating = ratingOf(page, me: 'me', now: _now)!;
    expect(rating.subjects, hasLength(8));
    await _show(
      tester,
      SingleChildScrollView(child: RateMatch(rating: rating, first: 4)),
      size: const Size(390, 844),
    );
    List<String> names() => [
      for (final s in rating.subjects)
        if (find.text(s.name).evaluate().isNotEmpty) s.name,
    ]..sort((a, b) => tester.getTopLeft(find.text(a)).dy.compareTo(tester.getTopLeft(find.text(b)).dy));
    expect(names(), ['سلام المنظم', 'لاعب b', 'لاعب c', 'لاعب d']);
    await tester.tap(find.text(st('review.showRest', {'count': 4})));
    await tester.pumpAndSettle();
    expect(names(), ['سلام المنظم', 'لاعب b', 'لاعب c', 'لاعب d', 'لاعب e', 'لاعب f', 'ملعب النخيل', 'لاعب a']);
    expect(find.text(st('review.rated')), findsNWidgets(2));
    expect(find.text(st('review.showRest', {'count': 4})), findsNothing);

    // One more than four: shown at once, a button would take its place.
    final five = ratingOf(_page(_row(), [_player('me'), for (final p in 'abc'.split('')) _player(p)]), me: 'me', now: _now)!;
    expect(five.subjects, hasLength(5));
    await _show(
      tester,
      SingleChildScrollView(
        child: RateMatch(key: UniqueKey(), rating: five, first: 4),
      ),
      size: const Size(390, 844),
    );
    expect(find.text('لاعب c'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a name opens its page', (tester) async {
    final rating = ratingOf(_page(_row(), [_player('me'), _player('b')]), me: 'me', now: _now)!;
    await _show(tester, SingleChildScrollView(child: RateMatch(rating: rating)));
    await tester.tap(find.text('لاعب b'));
    await tester.pumpAndSettle();
    expect(find.text('page of b'), findsOneWidget);
  });

  testWidgets('after a match a sheet asks once, and never over something open', (tester) async {
    late BuildContext here;
    await _show(
      tester,
      Builder(
        builder: (context) {
          here = context;
          return const SizedBox.expand();
        },
      ),
      size: const Size(390, 844),
    );
    // Something else is open: not now (and it isn't counted as asked).
    _toRate = _match;
    await askToRate('me', () => null);
    await tester.pumpAndSettle();
    expect(find.text(st('review.promptTitle')), findsNothing);

    Future<void> ask(Duration later) async {
      await tester.runAsync(() async {
        final asked = askToRate('me', () => here, now: DateTime.now().add(later));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        if (find.text(st('review.later')).evaluate().isNotEmpty) {
          expect(find.text(st('review.promptTitle')), findsOneWidget);
          expect(find.text('سلام المنظم'), findsOneWidget);
          await tester.tap(find.text(st('review.later')));
          await tester.pumpAndSettle();
          shown++;
        }
        await asked;
      });
    }

    await ask(Duration.zero);
    expect(shown, 1);
    // The same match again, later: never twice on this phone.
    await ask(const Duration(minutes: 10));
    expect(shown, 1);
    expect(find.text(st('review.promptTitle')), findsNothing);
  });
}

int shown = 0;

extension on (String, Map<String, dynamic>) {
  /// Records with a map inside aren't equal by their contents.
  Matcher toMatcher() => predicate<(String, Map<String, dynamic>)>((r) => r.$1 == $1 && jsonEncode(_sorted(r.$2)) == jsonEncode(_sorted($2)), '$this');
}

Map<String, dynamic> _sorted(Map<String, dynamic> m) => {for (final k in m.keys.toList()..sort()) k: m[k]};
