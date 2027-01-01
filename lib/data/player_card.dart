/// The player's card: their picture, position and real numbers, and the level
/// they have played their way to.
library;

import 'package:flutter/painting.dart' show Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/session.dart' show authProvider;
import 'repository.dart' show publicUrl;

/// The card's levels, by matches played (a match missed doesn't count).
enum CardLevel {
  rookie('الناشئ', 0, deep: Color(0xFF07140C), grass: Color(0xFF1F6B3A), foil: Color(0xFFDDE9E0), glitter: 0),
  starter('الأساسي', 5, deep: Color(0xFF0A0E0B), grass: Color(0xFF2C5413), foil: Color(0xFFB8F23F), glitter: 0.25),
  star('النجم', 15, deep: Color(0xFF10151A), grass: Color(0xFF6C7A84), foil: Color(0xFFF1F6FA), glitter: 0.55),
  captain('الكابتن', 40, deep: Color(0xFF170F02), grass: Color(0xFF96690F), foil: Color(0xFFFFD66B), glitter: 0.8),
  legend('الأسطورة', 100, deep: Color(0xFF050608), grass: Color(0xFF1B2026), foil: Color(0xFFFFFFFF), glitter: 1, holo: 1);

  const CardLevel(this.label, this.from, {required this.deep, required this.grass, required this.foil, required this.glitter, this.holo = 0});

  final String label;

  /// The match it starts at.
  final int from;
  final Color deep, grass, foil;
  final double glitter, holo;

  static CardLevel of(int matches) => values.lastWhere((l) => matches >= l.from, orElse: () => rookie);

  CardLevel? get next => index + 1 < values.length ? values[index + 1] : null;

  /// How far a player is towards the next level, 0 to 1 (1 at the last).
  double progress(int matches) => next == null ? 1 : ((matches - from) / (next!.from - from)).clamp(0, 1).toDouble();
}

/// What is left to the next level, or null at the last.
String? levelAhead(int matches) {
  final next = CardLevel.of(matches).next;
  if (next == null) return null;
  final left = next.from - matches;
  final words = switch (left) {
    1 => 'بقيت مباراة واحدة',
    2 => 'بقيت مباراتان',
    <= 10 => 'بقيت $left مباريات',
    _ => 'بقيت $left مباراة',
  };
  return '$words لتصل إلى ${next.label}';
}

class PlayerCardData {
  const PlayerCardData({
    required this.id,
    required this.name,
    this.photo,
    this.positions = const [],
    this.city,
    this.matches = 0,
    this.goals = 0,
    this.assists = 0,
    this.cleanSheets = 0,
    this.rating,
  });

  /// Null when the player keeps their numbers to themselves (or there are none to read).
  static PlayerCardData? read(Map<String, dynamic>? profile, Object? stats, Object? reputation) {
    if (profile == null || stats is! Map) return null;
    int number(String key) => (stats[key] as num?)?.toInt() ?? 0;
    // The other players' ratings, once there are enough for the site to show them.
    final parts = reputation is Map && reputation['visible'] == true
        ? [
            for (final k in const ['reliability', 'punctuality', 'sportsmanship']) reputation[k],
          ].whereType<num>()
        : const <num>[];
    return PlayerCardData(
      id: profile['id'] as String,
      name: (profile['display_name'] as String? ?? '').trim(),
      photo: publicUrl('avatars', profile['avatar_path'] as String?),
      positions: ((profile['positions'] as List?) ?? const []).whereType<String>().toList(),
      city: (profile['city'] as Map?)?['name_ar'] as String?,
      matches: number('matches_played'),
      goals: number('goals'),
      assists: number('assists'),
      cleanSheets: number('clean_sheets'),
      rating: parts.isEmpty ? null : parts.reduce((a, b) => a + b) / parts.length,
    );
  }

  final String id, name;
  final String? photo, city;

  /// The usual one first.
  final List<String> positions;
  final int matches, goals, assists, cleanSheets;

  /// Out of 5, from the players who played with them.
  final double? rating;

  CardLevel get level => CardLevel.of(matches);
  bool get keeper => positions.firstOrNull == 'goalkeeper';
}

final playerCardProvider = FutureProvider.autoDispose.family<PlayerCardData?, String>((ref, id) async {
  final db = Supabase.instance.client;
  // One's own card follows a new picture, name, position or city at once.
  if (ref.watch(authProvider.select((a) => a.userId)) == id) {
    ref.watch(authProvider.select((a) => (a.profile?.avatarPath, a.profile?.displayName, a.profile?.positions.join(','), a.profile?.cityId)));
  }
  final r = await Future.wait<dynamic>([
    db.from('profiles').select('id, display_name, avatar_path, positions, city:cities(name_ar)').eq('id', id).maybeSingle(),
    db.rpc('player_stats', params: {'p_user_id': id}),
    db.rpc('player_reputation', params: {'p_user_id': id}).then<Object?>((v) => v, onError: (_) => null),
  ]);
  return PlayerCardData.read(r[0] as Map<String, dynamic>?, r[1], r[2]);
});
