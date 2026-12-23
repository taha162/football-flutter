// What the opening screen shows (…0065): the admins choose it on the site or
// in the app, and phones get it without a new version. The list is kept on the
// phone with its pictures and videos, so the opening never waits for the
// network: a change made now shows from the next opening, and one with dates
// starts and ends on its day even without a connection.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/repository.dart' show publicUrl;

/// [kick]: the logo's player meets the ball. [pitch]: the pitch drawn in
/// light. [lights]: the floodlights come on. [pulse]: the logo, quickly.
/// [file]: the admins' own video or moving picture. [none]: straight in.
enum OpeningScene {
  kick,
  pitch,
  lights,
  pulse,
  file,
  none;

  static OpeningScene of(Object? name) => values.asNameMap()[name] ?? kick;
}

enum OpeningEffect {
  none,
  confetti,
  fireworks,
  ramadan,
  iraq;

  static OpeningEffect of(Object? name) => values.asNameMap()[name] ?? none;
}

@immutable
class OpeningLook {
  const OpeningLook({
    this.id,
    this.scene = OpeningScene.kick,
    this.title = defaultTitle,
    this.line = defaultLine,
    this.background = night,
    this.accent = lime,
    this.effect = OpeningEffect.none,
    this.sound = true,
    this.greet = true,
    this.media,
    this.seconds = 3,
    this.starts,
    this.ends,
  });

  static const defaultTitle = 'الملعب';
  static const defaultLine = 'احنا الاسسنا الملعب واحنا النلعب بي';

  /// The slogan however it was saved: earlier screens have it with a comma in the middle.
  static String lineOf(String saved) => saved.replaceFirst('،', '').trim() == defaultLine ? defaultLine : saved;

  /// The logo's own two colours.
  static const night = Color(0xFF0C0E0B), lime = Color(0xFFBAFF1B);

  final String? id;
  final OpeningScene scene;

  /// Under the logo; empty for none.
  final String title, line;
  final Color background, accent;
  final OpeningEffect effect;

  /// The kick's sound and a light tap in the hand.
  final bool sound;

  /// The member's name, or their match today.
  final bool greet;

  /// Its file in storage: what plays ([OpeningScene.file]), or a picture in
  /// the logo's place.
  final String? media;

  /// How long the admins' own file stays.
  final double seconds;
  final DateTime? starts, ends;

  bool get isVideo => media?.endsWith('.mp4') ?? false;
  bool get dated => starts != null || ends != null;

  bool runsAt(DateTime now) => (starts == null || !now.isBefore(starts!)) && (ends == null || now.isBefore(ends!));

  factory OpeningLook.fromJson(Map<String, dynamic> j) {
    DateTime? at(Object? v) => v is String ? DateTime.tryParse(v) : null;
    final media = j['media_path'];
    return OpeningLook(
      id: j['id'] as String?,
      scene: OpeningScene.of(j['scene']),
      title: '${j['title'] ?? ''}',
      line: lineOf('${j['line'] ?? ''}'),
      background: colorOf(j['background']) ?? night,
      accent: colorOf(j['accent']) ?? lime,
      effect: OpeningEffect.of(j['effect']),
      sound: j['sound'] == true,
      greet: j['greet'] == true,
      // A plain file name, as the uploads make them: never a way out of the folder.
      media: media is String && RegExp(r'^[A-Za-z0-9-]{1,80}\.(png|jpg|webp|gif|mp4)$').hasMatch(media) ? media : null,
      seconds: ((j['seconds'] as num?)?.toDouble() ?? 3).clamp(1, 6),
      starts: at(j['starts_at']),
      ends: at(j['ends_at']),
    );
  }

  /// '#0C0E0B' → a colour; null when it isn't one.
  static Color? colorOf(Object? hex) {
    if (hex is! String || !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(hex)) return null;
    return Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));
  }

  static String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// The one to show: those running now, one with dates before one without (Eid
/// before the everyday one), then the newest. [looks] come newest first. The
/// site's admin page marks the same one (src/lib/app-opening.ts).
OpeningLook? openingAt(Iterable<OpeningLook> looks, DateTime now) {
  final running = looks.where((l) => l.runsAt(now));
  return running.where((l) => l.dated).firstOrNull ?? running.firstOrNull;
}

const _columns = 'id, scene, title, line, background, accent, effect, sound, greet, media_path, seconds, starts_at, ends_at';

abstract final class Opening {
  static const _listKey = 'opening.list', _nameKey = 'opening.name', _matchKey = 'opening.match';
  static const _bucket = 'app-openings';

  /// What this opening of the app shows; null for none (and in tests).
  static OpeningLook? look;

  /// Its file, already on the phone.
  static File? file;

  /// A line for whoever is signed in.
  static String? greeting;

  /// Completed once the opening is over: what waits for it (the welcome, the
  /// new-version notice) starts then.
  static Completer<void> _over = Completer<void>()..complete();
  static Future<void> get over => _over.future;
  static bool get playing => !_over.isCompleted;
  static void end() {
    if (!_over.isCompleted) _over.complete();
  }

  /// Read from the phone alone, at start-up.
  static Future<void> load({DateTime? now}) async {
    final at = now ?? DateTime.now();
    var chosen = const OpeningLook();
    file = null;
    greeting = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = _parse(prefs.getString(_listKey));
      // An own file not here yet (or gone): the next one that can play.
      while (true) {
        final next = openingAt(saved, at);
        if (next == null) break;
        final f = next.media == null ? null : await _onPhone(next.media!);
        if (next.scene == OpeningScene.file && f == null) {
          saved.remove(next);
          continue;
        }
        chosen = next;
        file = f;
        break;
      }
      if (chosen.greet) greeting = openingGreeting(name: prefs.getString(_nameKey), match: prefs.getString(_matchKey), now: at);
    } catch (e) {
      debugPrint('opening: $e');
    }
    look = chosen.scene == OpeningScene.none ? null : chosen;
    if (look != null) _over = Completer<void>();
  }

  static List<OpeningLook> _parse(String? body) {
    if (body == null) return [];
    try {
      return [for (final r in jsonDecode(body) as List) OpeningLook.fromJson(Map<String, dynamic>.from(r as Map))];
    } catch (_) {
      return [];
    }
  }

  static Future<Directory> _folder() async => Directory('${(await getApplicationSupportDirectory()).path}/openings');

  static Future<File?> _onPhone(String name) async {
    final f = File('${(await _folder()).path}/$name');
    return await f.exists() ? f : null;
  }

  static DateTime? _asked;
  static bool _asking = false;

  /// Asks for the list again (behind the app, for the next opening) and brings
  /// what it needs onto the phone. Coming back to the app asks at most every
  /// ten minutes; the admins' live signal asks at once ([now]).
  static Future<void> refresh({bool now = false}) async {
    final last = _asked;
    if (_asking || (!now && last != null && DateTime.now().difference(last) < const Duration(minutes: 10))) return;
    _asking = true;
    _asked = DateTime.now();
    try {
      final rows = await Supabase.instance.client
          .from('app_openings')
          .select(_columns)
          .eq('is_active', true)
          .or('ends_at.is.null,ends_at.gt.${DateTime.now().toUtc().toIso8601String()}')
          .order('updated_at', ascending: false)
          .limit(20);
      await _keepFiles(_parse(jsonEncode(rows)));
      await (await SharedPreferences.getInstance()).setString(_listKey, jsonEncode(rows));
    } catch (e) {
      // Offline, or before …0065: the last list known stays.
      debugPrint('opening: $e');
    } finally {
      _asking = false;
    }
  }

  static Future<void> _keepFiles(List<OpeningLook> looks) async {
    final folder = await _folder();
    final wanted = {for (final l in looks) ?l.media};
    if (await folder.exists()) {
      await for (final f in folder.list()) {
        if (!wanted.contains(f.uri.pathSegments.last)) await f.delete(recursive: true);
      }
    }
    for (final name in wanted) {
      final f = File('${folder.path}/$name');
      if (await f.exists()) continue;
      final url = publicUrl(_bucket, name);
      if (url == null) continue;
      try {
        final res = await http.get(Uri.parse(url)).timeout(const Duration(minutes: 2));
        if (res.statusCode != 200 || res.bodyBytes.isEmpty) continue;
        await folder.create(recursive: true);
        // Whole or not at all: a download cut short is never played.
        final part = await File('${f.path}.part').writeAsBytes(res.bodyBytes, flush: true);
        await part.rename(f.path);
      } catch (e) {
        debugPrint('opening file: $e'); // asked again next time
      }
    }
  }

  /// The signed-in member's first name, for the next opening; null at sign-out.
  static Future<void> rememberName(String? name) => _remember(_nameKey, name?.trim());

  /// When the member's next match starts, for the next opening.
  static Future<void> rememberMatch(String? startsAt) => _remember(_matchKey, startsAt);

  static Future<void> _remember(String key, String? value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await (value == null || value.isEmpty ? prefs.remove(key) : prefs.setString(key, value));
    } catch (_) {}
  }
}

/// The line for the member: their match later today, Friday's greeting, or the
/// time of day. Nothing for someone signed out.
String? openingGreeting({required String? name, required String? match, required DateTime now}) {
  if (name == null || name.isEmpty) return null;
  final baghdad = now.toUtc().add(const Duration(hours: 3));
  final starts = match == null ? null : DateTime.tryParse(match)?.toUtc().add(const Duration(hours: 3));
  if (starts != null && starts.isAfter(baghdad) && starts.day == baghdad.day && starts.difference(baghdad) < const Duration(days: 1)) {
    final h = starts.hour;
    final clock = '${h % 12 == 0 ? 12 : h % 12}:${starts.minute.toString().padLeft(2, '0')} ${h < 12 ? 'صباحًا' : 'مساءً'}';
    return 'يا $name، مباراتك اليوم $clock';
  }
  if (baghdad.weekday == DateTime.friday) return 'جمعة مباركة يا $name';
  return baghdad.hour >= 4 && baghdad.hour < 12 ? 'صباح الخير يا $name' : 'مساء الخير يا $name';
}
