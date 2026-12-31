// New Year's look over the app as the admins set it,
// on the site or here: migration …0067, the public setting `app.season`. The
// same rules as the site's (src/lib/season.ts). The list is kept on the phone,
// so an occasion starts and ends on its day without a connection too.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The one occasion there is, as the database has it (Christmas went with …0071).
const newYear = 'new_year';

/// In this order everywhere; the names are the database's.
enum SeasonEffect { snow, fireworks, confetti, lights }

@immutable
class SeasonLook {
  const SeasonLook({required this.effects, this.transition = false});

  final List<SeasonEffect> effects;

  /// The next page opens from where the screen was touched.
  final bool transition;

  bool has(SeasonEffect effect) => effects.contains(effect);
}

@immutable
class Season extends SeasonLook {
  const Season({required this.id, required super.effects, required super.transition, required this.starts, required this.ends, required this.active});

  final String id;
  final DateTime starts, ends;
  final bool active;

  bool runsAt(DateTime now) => active && !now.isBefore(starts) && now.isBefore(ends);

  /// Two that show the same thing are the same one to the app.
  String get sign => '$id ${effects.map((e) => e.name).join(',')} $transition';

  static Season? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], effects = j['effects'];
    final starts = DateTime.tryParse('${j['starts_at']}'), ends = DateTime.tryParse('${j['ends_at']}');
    if (id is! String || j['occasion'] != newYear || starts == null || ends == null) return null;
    return Season(
      id: id,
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

/// What a new one starts from in the admin's form.
const seasonPreset = [SeasonEffect.snow, SeasonEffect.fireworks, SeasonEffect.lights];

/// The setting's list; anything in it that isn't whole is left out.
List<Season> readSeasons(Object? value) => [
  if (value is Map && value['items'] is List)
    for (final i in value['items'] as List) ?Season.fromJson(i),
];

/// The one showing at [now]: of those running, the last to have started.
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

/// New Year's Eve and Day, this time's until they are over (in Baghdad).
({DateTime from, DateTime to}) seasonDays(DateTime now) {
  final today = _dayIn(now), day = today.month == 1 && today.day == 1 ? today.year : today.year + 1;
  return (from: DateTime(day - 1, 12, 31), to: DateTime(day));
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
