// An occasion's look over the app (New Year, Christmas) as the admins set it,
// on the site or here: migration …0067, the public setting `app.season`. The
// same rules as the site's (src/lib/season.ts). The list is kept on the phone,
// so an occasion starts and ends on its day without a connection too.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum Occasion {
  newYear('new_year'),
  christmas('christmas');

  const Occasion(this.key);

  /// As the database has it.
  final String key;

  static Occasion? of(Object? key) => values.where((o) => o.key == key).firstOrNull;
}

/// In this order everywhere; the names are the database's.
enum SeasonEffect { snow, fireworks, confetti, lights }

@immutable
class SeasonLook {
  const SeasonLook({required this.occasion, required this.effects, this.transition = true});

  final Occasion occasion;
  final List<SeasonEffect> effects;

  /// Pages change in the occasion's own way.
  final bool transition;

  bool has(SeasonEffect effect) => effects.contains(effect);
}

@immutable
class Season extends SeasonLook {
  const Season({
    required this.id,
    required super.occasion,
    required super.effects,
    required super.transition,
    required this.starts,
    required this.ends,
    required this.active,
  });

  final String id;
  final DateTime starts, ends;
  final bool active;

  bool runsAt(DateTime now) => active && !now.isBefore(starts) && now.isBefore(ends);

  /// Two that show the same thing are the same one to the app.
  String get sign => '$id ${occasion.key} ${effects.map((e) => e.name).join(',')} $transition';

  static Season? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], occasion = Occasion.of(j['occasion']), effects = j['effects'];
    final starts = DateTime.tryParse('${j['starts_at']}'), ends = DateTime.tryParse('${j['ends_at']}');
    if (id is! String || occasion == null || starts == null || ends == null) return null;
    return Season(
      id: id,
      occasion: occasion,
      effects: [
        for (final e in SeasonEffect.values)
          if (effects is List && effects.contains(e.name)) e,
      ],
      transition: j['transition'] == true,
      starts: starts,
      ends: ends,
      active: j['active'] == true,
    );
  }
}

/// What each occasion starts from in the admin's form: its effects, and its days.
const seasonPresets = <Occasion, ({List<SeasonEffect> effects, int month, int day, int days})>{
  Occasion.newYear: (effects: [SeasonEffect.fireworks, SeasonEffect.confetti, SeasonEffect.lights], month: 12, day: 31, days: 2),
  Occasion.christmas: (effects: [SeasonEffect.snow, SeasonEffect.lights], month: 12, day: 24, days: 3),
};

/// The setting's list; anything in it that isn't whole is left out.
List<Season> readSeasons(Object? value) => [
  if (value is Map && value['items'] is List)
    for (final i in value['items'] as List) ?Season.fromJson(i),
];

/// The one showing at [now]: of those running, the last to have started (New
/// Year's Eve inside a long Christmas).
Season? seasonAt(Iterable<Season> seasons, DateTime now) {
  Season? shown;
  for (final s in seasons.where((s) => s.runsAt(now))) {
    final later = shown == null ? 1 : s.starts.compareTo(shown.starts);
    if (later > 0 || (later == 0 && s.id.compareTo(shown!.id) > 0)) shown = s;
  }
  return shown;
}

/// When what shows next changes: a start or an end still to come. Null: never again.
DateTime? nextSeasonChange(Iterable<Season> seasons, DateTime now) {
  final times = [
    for (final s in seasons)
      if (s.active) ...[s.starts, s.ends],
  ].where((t) => t.isAfter(now)).toList()..sort();
  return times.firstOrNull;
}

/// Where one stands in the admin's list: [waiting] runs, but another comes before it.
enum SeasonState { on, waiting, coming, ended, off }

SeasonState seasonState(Season s, Season? shown, DateTime now) {
  if (!now.isBefore(s.ends)) return SeasonState.ended;
  if (!s.active) return SeasonState.off;
  if (now.isBefore(s.starts)) return SeasonState.coming;
  return shown?.id == s.id ? SeasonState.on : SeasonState.waiting;
}

const _baghdad = Duration(hours: 3); // no summer time

DateTime _dayIn(DateTime at) {
  final b = at.toUtc().add(_baghdad);
  return DateTime.utc(b.year, b.month, b.day);
}

/// The occasion's days this time round, or next year's once they are over
/// (first and last, in Baghdad).
({DateTime from, DateTime to}) seasonDays(Occasion occasion, DateTime now) {
  final p = seasonPresets[occasion]!;
  final today = _dayIn(now);
  // From last year's: New Year's Day is still in it.
  for (var y = today.year - 1; ; y++) {
    final to = DateTime.utc(y, p.month, p.day + p.days - 1);
    if (!to.isBefore(today)) return (from: DateTime(y, p.month, p.day), to: DateTime(to.year, to.month, to.day));
  }
}

/// The midnight of New Year's Eve in Baghdad nearest ahead of [now].
DateTime nextNewYear(DateTime now) => DateTime.utc(_dayIn(now).year + 1).subtract(_baghdad);

/// The admins' occasions on this phone, and the one showing.
abstract final class Seasons {
  static const _key = 'season.setting';

  /// The occasion showing now; null on an ordinary day.
  static final ValueNotifier<Season?> now = ValueNotifier(null);

  static List<Season> _list = const [];
  static Timer? _clock;

  /// From the phone alone, at start-up.
  static Future<void> load() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(_key);
      if (saved != null) use(readSeasons(jsonDecode(saved)));
    } catch (e) {
      debugPrint('season: $e');
    }
  }

  static DateTime? _asked;
  static bool _asking = false;

  /// Asks for the setting again: at most every ten minutes as the member comes
  /// back to the app, at once when the admins change it ([atOnce]).
  static Future<void> refresh({bool atOnce = false}) async {
    look();
    final last = _asked;
    if (_asking || (!atOnce && last != null && DateTime.now().difference(last) < const Duration(minutes: 10))) return;
    _asking = true;
    _asked = DateTime.now();
    try {
      final row = await Supabase.instance.client.from('platform_settings').select('value').eq('key', 'app.season').maybeSingle();
      use(readSeasons(row?['value']));
      final prefs = await SharedPreferences.getInstance();
      await (row == null ? prefs.remove(_key) : prefs.setString(_key, jsonEncode(row['value'])));
    } catch (e) {
      // Offline: the last one known goes on.
      debugPrint('season: $e');
    } finally {
      _asking = false;
    }
  }

  @visibleForTesting
  static void use(List<Season> list) {
    _list = list;
    look();
  }

  /// By the clock: what shows now, and again when that changes.
  static void look() {
    _clock?.cancel();
    _clock = null;
    final at = DateTime.now();
    final shown = seasonAt(_list, at);
    if (shown?.sign != now.value?.sign) now.value = shown;
    final next = nextSeasonChange(_list, at);
    if (next == null) return;
    // A day at a time: a phone asleep for long wakes to the right one.
    final wait = next.difference(at) + const Duration(milliseconds: 50);
    _clock = Timer(wait > const Duration(days: 1) ? const Duration(days: 1) : wait, look);
  }
}
