/// The match on the iPhone's lock screen and in the Dynamic Island (Live
/// Activities, the site's migration 0073): a countdown before kick-off, then
/// the clock and the score. The phone draws it and runs its clocks
/// (ios/NextMatchWidget/MatchBoardWidget.swift); the site sends each goal to
/// it through Apple, also with the app closed.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/models.dart';
import 'config.dart' show siteUrl;

abstract final class MatchBoards {
  static const _channel = MethodChannel('malaab/board');
  static const _starterKey = 'malaab.boardStarter';

  static bool get _iphone => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  static SupabaseClient get _db => Supabase.instance.client;

  /// Matches whose board is up on this phone.
  static final up = ValueNotifier<Set<String>>(const {});

  /// Whether this iPhone can show one: iOS 16.2, and allowed in its settings.
  static Future<bool> supported() async {
    if (!_iphone) return false;
    try {
      return await _channel.invokeMethod<bool>('supported') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> refresh() async {
    if (!_iphone) return;
    try {
      up.value = {...?await _channel.invokeListMethod<String>('active')};
    } catch (_) {}
  }

  /// From four hours before kick-off until the end (as the database allows).
  static bool offered({required String startsAt, required String endsAt, required String status, DateTime? now}) {
    final at = now ?? DateTime.now();
    return const ['open', 'full', 'confirmed', 'in_progress'].contains(status) &&
        !DateTime.parse(startsAt).subtract(const Duration(hours: 4)).isAfter(at) &&
        DateTime.parse(endsAt).isAfter(at);
  }

  /// Puts a match up. False when the phone wouldn't; what the site refuses is thrown.
  static Future<bool> show(String matchId) async {
    if (!await supported()) return false;
    final said = await _db.rpc('match_board', params: {'p_match_id': matchId});
    if (said is! Map || said['key'] is! String || said['state'] is! Map) return false;
    final shown =
        await _channel.invokeMethod<bool>('show', {
          'matchId': matchId,
          'key': said['key'],
          'report': '$siteUrl/api/board',
          'state': jsonEncode(said['state']),
        }) ??
        false;
    await refresh();
    return shown;
  }

  static Future<void> end(String matchId) async {
    if (!_iphone) return;
    try {
      await _channel.invokeMethod<void>('end', {'matchId': matchId});
    } catch (_) {}
    await refresh();
  }

  static bool _busy = false;

  /// The member's own next match goes up by itself in its last two hours,
  /// when the app is opened. One they took down stays down.
  static Future<void> follow(List<MatchCard> mine, {DateTime? now}) async {
    if (!_iphone || _busy) return;
    final next = due(mine, now: now);
    if (next == null) return;
    _busy = true;
    try {
      await refresh();
      if (up.value.contains(next.id)) return;
      final gone = await _channel.invokeListMethod<String>('dismissed') ?? const [];
      if (!gone.contains(next.id)) await show(next.id);
    } catch (e) {
      // Before the site's update, or no network: the match simply isn't there.
      debugPrint('match board: $e');
    } finally {
      _busy = false;
    }
  }

  /// Of the member's matches, the soonest being played or starting within two hours.
  @visibleForTesting
  static MatchCard? due(List<MatchCard> mine, {DateTime? now}) {
    final at = now ?? DateTime.now();
    return mine
        .where(
          (m) =>
              const ['open', 'full', 'confirmed', 'in_progress'].contains(m.status) &&
              !DateTime.parse(m.startsAt).subtract(const Duration(hours: 2)).isAfter(at) &&
              DateTime.parse(m.endsAt).isAfter(at),
        )
        .firstOrNull;
  }

  /// Signed in: the site may put the member's next match up by itself (iOS
  /// 17.2 and later), so it needs this phone's address for that.
  static Future<void> register() async {
    if (!_iphone) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'starter' && call.arguments is String) await _starter(call.arguments as String);
    });
    try {
      await _starter(await _channel.invokeMethod<String>('starter'));
    } catch (_) {}
  }

  static Future<void> _starter(String? token) async {
    if (token == null || token.isEmpty || _db.auth.currentSession == null) return;
    try {
      await _db.rpc('register_board_starter', params: {'p_token': token});
      final prefs = await SharedPreferences.getInstance();
      final was = prefs.getString(_starterKey);
      if (was != null && was != token) await _db.rpc('unregister_board_starter', params: {'p_token': was});
      await prefs.setString(_starterKey, token);
    } catch (_) {}
  }

  /// Signing out: no board of theirs stays on this phone, and none comes
  /// (while the session can still say so).
  static Future<void> signOut() async {
    if (!_iphone) return;
    try {
      await _channel.invokeMethod<void>('end');
      up.value = const {};
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString(_starterKey);
      if (token == null) return;
      await _db.rpc('unregister_board_starter', params: {'p_token': token});
      await prefs.remove(_starterKey);
    } catch (_) {}
  }
}
