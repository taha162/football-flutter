import 'dart:io';

import 'package:al_malab/core/match_board.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/features/match/lock_screen_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

MatchCard _match(String id, DateTime starts, {String status = 'full', int minutes = 90}) => MatchCard.fromJson({
  'id': id,
  'title': 'مباراة',
  'status': status,
  'starts_at': starts.toIso8601String(),
  'ends_at': starts.add(Duration(minutes: minutes)).toIso8601String(),
  'total_players': 10,
});

void main() {
  final now = DateTime.utc(2027, 1, 5, 17);

  test('the next match goes up by itself in its last two hours, and while it is played', () {
    final soon = _match('soon', now.add(const Duration(minutes: 110)));
    final playing = _match('playing', now.subtract(const Duration(minutes: 30)), status: 'in_progress');
    final done = _match('done', now.subtract(const Duration(minutes: 80)), status: 'completed');
    final later = _match('later', now.add(const Duration(hours: 5)));
    expect(MatchBoards.due([done, soon, later], now: now)?.id, 'soon');
    expect(MatchBoards.due([playing, soon], now: now)?.id, 'playing');
    expect(MatchBoards.due([later], now: now), isNull);
    expect(MatchBoards.due(const [], now: now), isNull);
  });

  test('by hand it is offered from four hours before until the end', () {
    bool at(Duration before, [String status = 'open']) => MatchBoards.offered(
      startsAt: now.add(before).toIso8601String(),
      endsAt: now.add(before + const Duration(minutes: 90)).toIso8601String(),
      status: status,
      now: now,
    );
    expect(at(const Duration(hours: 3, minutes: 59)), isTrue);
    expect(at(const Duration(hours: 5)), isFalse);
    expect(at(const Duration(minutes: -60)), isTrue);
    expect(at(const Duration(minutes: -91)), isFalse);
    expect(at(const Duration(hours: 1), 'cancelled'), isFalse);
  });

  /// The app, its widget extension and the site's pushes must agree on every
  /// name: a wrong one makes Apple's system drop the push without a word.
  test('the lock screen\'s names are the site\'s', () {
    final swift = File('ios/NextMatchWidget/MatchBoard.swift').readAsStringSync();
    final state = swift.substring(swift.indexOf('struct ContentState'), swift.indexOf('var starts: Date'));
    expect(RegExp(r'var (\w+): ').allMatches(state).map((m) => m[1]), [
      'title',
      'place',
      'home',
      'away',
      'startsAt',
      'endsAt',
      'players',
      'total',
      'homeScore',
      'awayScore',
      'phase',
    ]);
    expect(swift, contains('struct MatchBoardAttributes: ActivityAttributes'));
    for (final name in ['matchId', 'key', 'report']) {
      expect(swift, contains('var $name: String'));
    }
    expect(File('ios/Runner/Info.plist').readAsStringSync(), contains('NSSupportsLiveActivities'));
    // Each file is built where it is needed: the board's data in the app and in the widget extension.
    final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect('MatchBoard.swift in Sources */,'.allMatches(project), hasLength(2));
    expect('MatchBoardWidget.swift in Sources */,'.allMatches(project), hasLength(1));
    expect('MatchBoards.swift in Sources */,'.allMatches(project), hasLength(1));
  });

  testWidgets('the button says whether it is up, and takes it down', (tester) async {
    final taps = <bool>[];
    Widget app(bool isUp) => MaterialApp(
      theme: buildTheme(Palette.light),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: LockScreenRow(isUp: isUp, busy: false, onTap: taps.add),
        ),
      ),
    );
    await tester.pumpWidget(app(false));
    await tester.tap(find.text('تابعها على شاشة القفل'));
    await tester.pumpWidget(app(true));
    await tester.tap(find.text('المباراة على شاشة القفل'));
    expect(taps, [false, true]);
  });
}
