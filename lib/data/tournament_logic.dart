/// Deterministic tournament structures: round-robin schedules, single
/// elimination brackets (with byes), group assignment and standings.
///
/// A line-by-line port of the site's src/lib/domain/tournament.ts (the React
/// Native app's src/lib/shared/tournament.ts): the fixtures it makes are
/// saved by `public.save_tournament_fixtures`, which validates them, so they
/// must be exactly the site's. test/tournament_logic_test.dart compares the
/// two on the same inputs.
library;

import 'dart:math' as math;

class FixtureSpec {
  const FixtureSpec({
    required this.key,
    required this.stage,
    required this.round,
    required this.matchNumber,
    required this.groupLabel,
    required this.home,
    required this.away,
    required this.nextKey,
    required this.nextSlot,
  });

  final String key, stage;
  final int round, matchNumber;
  final String? groupLabel, home, away, nextKey, nextSlot;

  /// As save_tournament_fixtures takes it.
  Map<String, dynamic> toJson() => {
    'key': key,
    'stage': stage,
    'round': round,
    'match_number': matchNumber,
    'group_label': groupLabel,
    'home_team_id': home,
    'away_team_id': away,
    'next_key': nextKey,
    'next_slot': nextSlot,
  };
}

const _groupLabels = 'ABCDEFGHIJKLMNOP';

void _assertUnique(List<String> ids) {
  if (ids.toSet().length != ids.length) throw ArgumentError('team ids must be unique');
}

/// Round-robin schedule using the circle method. Every pair meets exactly
/// once; with an odd number of teams one team rests each round.
List<FixtureSpec> roundRobin(List<String> teamIds, [String? groupLabel, int matchNumberStart = 1]) {
  _assertUnique(teamIds);
  if (teamIds.length < 2) throw ArgumentError('round robin needs at least 2 teams');
  final slots = <String?>[...teamIds];
  if (slots.length.isOdd) slots.add(null);
  final n = slots.length;
  final fixtures = <FixtureSpec>[];
  var matchNumber = matchNumberStart;
  final rotating = slots.sublist(1);
  for (var round = 1; round <= n - 1; round++) {
    final order = [slots[0], ...rotating];
    for (var i = 0; i < n ~/ 2; i++) {
      var home = order[i];
      var away = order[n - 1 - i];
      if (home == null || away == null) continue;
      // Alternate home/away so the fixed team is not always at home.
      if ((i == 0 && round.isEven) || (i > 0 && i.isOdd)) (home, away) = (away, home);
      fixtures.add(
        FixtureSpec(
          key: '${groupLabel ?? 'L'}-r$round-m$matchNumber',
          stage: 'group',
          round: round,
          matchNumber: matchNumber++,
          groupLabel: groupLabel,
          home: home,
          away: away,
          nextKey: null,
          nextSlot: null,
        ),
      );
    }
    rotating.insert(0, rotating.removeLast());
  }
  return fixtures;
}

/// Standard bracket seed order, e.g. size 8 -> [1, 8, 4, 5, 2, 7, 3, 6].
List<int> bracketSeedOrder(int size) {
  if (size < 2 || (size & (size - 1)) != 0) throw ArgumentError('bracket size must be a power of two >= 2');
  var order = [1, 2];
  while (order.length < size) {
    final next = order.length * 2 + 1;
    order = [
      for (final s in order) ...[s, next - s],
    ];
  }
  return order;
}

int nextPowerOfTwo(int n) {
  var size = 2;
  while (size < n) {
    size *= 2;
  }
  return size;
}

/// Single-elimination bracket. `seeded[0]` is the top seed. Byes go to the
/// highest seeds; a first-round fixture with one team is a bye and the
/// database advances that team automatically.
List<FixtureSpec> singleElimination(List<String> seeded) {
  _assertUnique(seeded);
  if (seeded.length < 2) throw ArgumentError('knockout needs at least 2 teams');
  final size = nextPowerOfTwo(seeded.length);
  final order = bracketSeedOrder(size);
  final rounds = (math.log(size) / math.ln2).round();
  final fixtures = <FixtureSpec>[];
  var matchNumber = 1;
  String key(int round, int index) => 'KO-r$round-i$index';
  String? seedAt(int seed) => seed - 1 < seeded.length ? seeded[seed - 1] : null;
  for (var round = 1; round <= rounds; round++) {
    final matchesInRound = size ~/ math.pow(2, round);
    for (var i = 0; i < matchesInRound; i++) {
      final isLast = round == rounds;
      fixtures.add(
        FixtureSpec(
          key: key(round, i),
          stage: 'knockout',
          round: round,
          matchNumber: matchNumber++,
          groupLabel: null,
          home: round == 1 ? seedAt(order[2 * i]) : null,
          away: round == 1 ? seedAt(order[2 * i + 1]) : null,
          nextKey: isLast ? null : key(round + 1, i ~/ 2),
          nextSlot: isLast ? null : (i.isEven ? 'home' : 'away'),
        ),
      );
    }
  }
  return fixtures;
}

/// Snake-draft assignment of seeded teams into groups: A B C C B A A B C ...
Map<String, String> assignGroups(List<String> seeded, int groupCount) {
  _assertUnique(seeded);
  if (groupCount < 1 || groupCount > _groupLabels.length) throw ArgumentError('invalid group count');
  if (seeded.length < groupCount * 2) throw ArgumentError('each group needs at least 2 teams');
  final result = <String, String>{};
  for (var index = 0; index < seeded.length; index++) {
    final lap = index ~/ groupCount;
    final pos = index % groupCount;
    final groupIndex = lap.isEven ? pos : groupCount - 1 - pos;
    result[seeded[index]] = _groupLabels[groupIndex];
  }
  return result;
}

/// Group-stage fixtures for every group, with globally unique match numbers.
/// (The map keeps insertion order, as a JavaScript object does.)
List<FixtureSpec> groupStage(Map<String, String> groups) {
  final byGroup = <String, List<String>>{};
  for (final e in groups.entries) {
    (byGroup[e.value] ??= []).add(e.key);
  }
  final fixtures = <FixtureSpec>[];
  for (final label in byGroup.keys.toList()..sort()) {
    fixtures.addAll(roundRobin(byGroup[label]!, label, fixtures.length + 1));
  }
  return fixtures;
}

/// Knockout bracket from group standings. Qualifiers are seeded group winners
/// first (A1, B1, ...), then runners-up (A2, B2, ...).
List<FixtureSpec> knockoutFromGroups(Map<String, List<StandingRow>> standingsByGroup, int advancePerGroup) {
  final labels = standingsByGroup.keys.toList()..sort();
  final seeds = <String>[];
  for (var place = 0; place < advancePerGroup; place++) {
    for (final label in labels) {
      final rows = standingsByGroup[label]!;
      if (place < rows.length) seeds.add(rows[place].teamId);
    }
  }
  return singleElimination(seeds);
}

// ---------------------------------------------------------------------------
// Standings
// ---------------------------------------------------------------------------

class ResultInput {
  const ResultInput({
    required this.home,
    required this.away,
    required this.homeScore,
    required this.awayScore,
    required this.status,
    this.resultStatus,
    this.isBye = false,
  });

  factory ResultInput.fromJson(Map<String, dynamic> j) => ResultInput(
    home: j['home_team_id'] as String?,
    away: j['away_team_id'] as String?,
    homeScore: (j['home_score'] as num?)?.toInt(),
    awayScore: (j['away_score'] as num?)?.toInt(),
    status: j['status'] as String? ?? 'scheduled',
    resultStatus: j['result_status'] as String?,
    isBye: j['is_bye'] == true,
  );

  final String? home, away, resultStatus;
  final int? homeScore, awayScore;
  final String status;
  final bool isBye;
}

class PointsRules {
  const PointsRules({this.win = 3, this.draw = 1, this.loss = 0});

  final int win, draw, loss;
}

class StandingRow {
  StandingRow(this.teamId);

  final String teamId;
  int played = 0, won = 0, drawn = 0, lost = 0, goalsFor = 0, goalsAgainst = 0, goalDifference = 0, points = 0;

  Map<String, dynamic> toJson() => {
    'teamId': teamId,
    'played': played,
    'won': won,
    'drawn': drawn,
    'lost': lost,
    'goalsFor': goalsFor,
    'goalsAgainst': goalsAgainst,
    'goalDifference': goalDifference,
    'points': points,
  };
}

/// Only confirmed, completed, non-bye results count toward standings.
bool countsForStandings(ResultInput m) =>
    m.status == 'completed' &&
    !m.isBye &&
    (m.resultStatus == null || m.resultStatus == 'confirmed') &&
    m.home != null &&
    m.away != null &&
    m.homeScore != null &&
    m.awayScore != null;

Map<String, StandingRow> _tally(List<String> teamIds, Iterable<ResultInput> matches, PointsRules rules) {
  final rows = {for (final id in teamIds) id: StandingRow(id)};
  for (final m in matches) {
    if (!countsForStandings(m)) continue;
    final home = rows[m.home];
    final away = rows[m.away];
    if (home == null || away == null) continue;
    final hs = m.homeScore!, as = m.awayScore!;
    home.played++;
    away.played++;
    home.goalsFor += hs;
    home.goalsAgainst += as;
    away.goalsFor += as;
    away.goalsAgainst += hs;
    if (hs > as) {
      home.won++;
      away.lost++;
      home.points += rules.win;
      away.points += rules.loss;
    } else if (hs < as) {
      away.won++;
      home.lost++;
      away.points += rules.win;
      home.points += rules.loss;
    } else {
      home.drawn++;
      away.drawn++;
      home.points += rules.draw;
      away.points += rules.draw;
    }
  }
  for (final row in rows.values) {
    row.goalDifference = row.goalsFor - row.goalsAgainst;
  }
  return rows;
}

/// A stable sort (JavaScript's Array.prototype.sort is stable; Dart's isn't).
void _stableSort<T>(List<T> list, int Function(T, T) compare) {
  final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
  indexed.sort((a, b) {
    final r = compare(a.$2, b.$2);
    return r != 0 ? r : a.$1.compareTo(b.$1);
  });
  for (var i = 0; i < list.length; i++) {
    list[i] = indexed[i].$2;
  }
}

/// Standings with deterministic tie-breakers, in order:
///   1. points  2. goal difference  3. goals scored
///   4. head-to-head points among the tied teams  5. head-to-head goal difference
///   6. wins  7. registration order (`order`, lower first)  8. team id
List<StandingRow> computeStandings(List<String> teamIds, List<ResultInput> matches, {PointsRules rules = const PointsRules(), List<String>? order}) {
  final rows = _tally(teamIds, matches, rules).values.toList();
  final orderIndex = {for (final (i, id) in (order ?? teamIds).indexed) id: i};
  int primary(StandingRow a, StandingRow b) {
    final p = b.points - a.points;
    if (p != 0) return p;
    final d = b.goalDifference - a.goalDifference;
    if (d != 0) return d;
    return b.goalsFor - a.goalsFor;
  }

  _stableSort(rows, primary);
  final result = <StandingRow>[];
  for (var i = 0; i < rows.length;) {
    var j = i + 1;
    while (j < rows.length && primary(rows[i], rows[j]) == 0) {
      j++;
    }
    final cluster = rows.sublist(i, j);
    if (cluster.length > 1) {
      final ids = cluster.map((r) => r.teamId).toList();
      final idSet = ids.toSet();
      final h2h = _tally(ids, matches.where((m) => idSet.contains(m.home ?? '') && idSet.contains(m.away ?? '')), rules);
      const big = 1 << 53;
      _stableSort(cluster, (a, b) {
        final ha = h2h[a.teamId]!, hb = h2h[b.teamId]!;
        final p = hb.points - ha.points;
        if (p != 0) return p;
        final d = hb.goalDifference - ha.goalDifference;
        if (d != 0) return d;
        final w = b.won - a.won;
        if (w != 0) return w;
        final o = (orderIndex[a.teamId] ?? big) - (orderIndex[b.teamId] ?? big);
        if (o != 0) return o;
        return a.teamId.compareTo(b.teamId);
      });
    }
    result.addAll(cluster);
    i = j;
  }
  return result;
}

/// final, semi_final, quarter_final, or round_of.
String roundName(int round, int totalRounds) => switch (totalRounds - round) {
  0 => 'final',
  1 => 'semi_final',
  2 => 'quarter_final',
  _ => 'round_of',
};
