import 'dart:convert';
import 'dart:io';

import 'package:al_malab/data/tournament_logic.dart';
import 'package:flutter_test/flutter_test.dart';

/// The site's own outputs for the same inputs: test/fixtures/tournament_expected.json
/// was made by running test/fixtures/tournament_expected.gen.ts against the
/// site's tournament.ts (node --experimental-strip-types). The fixtures saved
/// by save_tournament_fixtures must be exactly the site's.
void main() {
  final expected = jsonDecode(File('test/fixtures/tournament_expected.json').readAsStringSync()) as Map<String, dynamic>;
  List<String> ids(int n) => [for (var i = 1; i <= n; i++) 't${i.toString().padLeft(2, '0')}'];
  List<Map<String, dynamic>> json(List<FixtureSpec> f) => [for (final x in f) x.toJson()];

  test('round robin: the same schedule as the site', () {
    for (final n in [2, 3, 4, 5, 6, 7, 8]) {
      expect(json(roundRobin(ids(n), 'A')), expected['rr$n'], reason: '$n teams');
    }
  });

  test('single elimination: the same bracket and byes as the site', () {
    for (final n in [2, 3, 5, 6, 8, 11, 16]) {
      expect(json(singleElimination(ids(n))), expected['se$n'], reason: '$n teams');
    }
    expect(bracketSeedOrder(16), expected['seed16']);
  });

  test('groups: the same snake draft and group fixtures as the site', () {
    for (final (n, g) in [(4, 2), (8, 2), (9, 3), (12, 4), (10, 3)]) {
      expect(assignGroups(ids(n), g), expected['ag${n}_$g'], reason: '$n teams, $g groups');
      expect(json(groupStage(assignGroups(ids(n), g))), expected['gs${n}_$g'], reason: '$n teams, $g groups');
    }
  });

  test('standings and the knockout from groups: the same order and seeds as the site', () {
    final matches = [
      const ResultInput(home: 't01', away: 't02', homeScore: 2, awayScore: 1, status: 'completed', resultStatus: 'confirmed'),
      const ResultInput(home: 't03', away: 't04', homeScore: 1, awayScore: 1, status: 'completed', resultStatus: 'confirmed'),
      const ResultInput(home: 't01', away: 't03', homeScore: 0, awayScore: 1, status: 'completed', resultStatus: 'confirmed'),
      const ResultInput(home: 't02', away: 't04', homeScore: 3, awayScore: 0, status: 'completed', resultStatus: 'confirmed'),
      // Not confirmed: doesn't count.
      const ResultInput(home: 't04', away: 't01', homeScore: 2, awayScore: 2, status: 'completed', resultStatus: 'submitted'),
      const ResultInput(home: 't02', away: 't03', homeScore: 1, awayScore: 0, status: 'completed'),
    ];
    final standings = computeStandings(ids(4), matches, order: ['t04', 't03', 't02', 't01']);
    expect([for (final r in standings) r.toJson()], expected['standings']);
    final ko = knockoutFromGroups({
      'A': computeStandings(ids(4), matches),
      'B': computeStandings(['t05', 't06', 't07'], const []),
    }, 2);
    expect(json(ko), expected['ko']);
    expect([
      for (final r in [1, 2, 3, 4]) roundName(r, 4),
    ], expected['rounds']);
  });

  test('wrong inputs are refused, as on the site', () {
    expect(() => roundRobin(['a']), throwsArgumentError);
    expect(() => singleElimination(['a', 'a']), throwsArgumentError);
    expect(() => assignGroups(ids(3), 2), throwsArgumentError);
    expect(() => bracketSeedOrder(6), throwsArgumentError);
  });
}
