import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'home_widget_sync.dart';
import 'push.dart';
import 'site_api.dart';

SupabaseClient get _db => Supabase.instance.client;

/// The member's profile: what the screens show about them. Roles are not
/// read here: every action is checked again by the database's rules.
class Profile {
  const Profile({
    required this.id,
    required this.displayName,
    this.avatarPath,
    this.cityId,
    this.username,
    this.onboarded = false,
    this.positions = const [],
    this.skillLevel,
    this.roles = const [],
    this.venueStaff = false,
  });

  final String id, displayName;
  final String? avatarPath, cityId, username, skillLevel;

  /// "admin", "moderator"…: only which links to show; the database checks every action.
  final List<String> roles;

  /// Works at a venue (its bookings to answer): again only for the links.
  final bool venueStaff;

  bool get moderator => roles.contains('admin') || roles.contains('moderator');

  /// Finished the site's onboarding (needed before joining a match).
  final bool onboarded;

  /// Preferred positions, the first is the usual one.
  final List<String> positions;

  String get firstName => displayName.trim().split(RegExp(r'\s+')).first;
}

/// Who is signed in, and whether their second step is still owed. The router
/// listens to it, so signing in or out moves the app by itself.
class AuthState extends ChangeNotifier {
  AuthState() {
    _sub = _db.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.signedOut) {
        needsSecondStep = false;
        profile = null;
      }
      notifyListeners();
      if (event.session != null && profile == null) unawaited(_loadProfile());
    });
    if (session != null) unawaited(_checkLevel());
  }

  late final StreamSubscription<dynamic> _sub;
  bool needsSecondStep = false;
  Profile? profile;

  Session? get session => _db.auth.currentSession;
  String? get userId => session?.user.id;
  bool get signedIn => session != null;

  Future<void> _loadProfile() async {
    final id = userId;
    if (id == null) return;
    try {
      final r = await Future.wait<dynamic>([
        _db.from('profiles').select('id, display_name, username, avatar_path, city_id, onboarded_at, positions, skill_level').eq('id', id).maybeSingle(),
        _db.from('user_roles').select('role').eq('user_id', id),
        _db.from('venue_staff').select('venue_id').eq('user_id', id).limit(1),
      ]);
      final row = r[0] as Map<String, dynamic>?;
      if (row != null) {
        profile = Profile(
          id: id,
          displayName: row['display_name'] as String? ?? '',
          avatarPath: row['avatar_path'] as String?,
          cityId: row['city_id'] as String?,
          username: row['username'] as String?,
          onboarded: row['onboarded_at'] != null,
          positions: ((row['positions'] as List?) ?? const []).whereType<String>().toList(),
          skillLevel: row['skill_level'] as String?,
          roles: [
            for (final x in (r[1] as List? ?? const []))
              if (x is Map && x['role'] is String) x['role'] as String,
          ],
          venueStaff: (r[2] as List? ?? const []).isNotEmpty,
        );
        notifyListeners();
      }
    } catch (_) {
      // Shown again on the next change; the screens work without it.
    }
  }

  /// Reads the profile again (after it was edited or a picture was changed).
  Future<void> refreshProfile() => _loadProfile();

  /// A session the site handed over (after a sign-up, a code, a reset): kept,
  /// then the profile is read. False when it could not be kept.
  Future<bool> adoptSession(String accessToken, String refreshToken) async {
    try {
      await _db.auth.setSession(refreshToken, accessToken: accessToken);
    } catch (_) {
      return false;
    }
    needsSecondStep = false;
    await _loadProfile();
    notifyListeners();
    return true;
  }

  /// A kept session whose second step was never finished stays at that step.
  Future<void> _checkLevel() async {
    try {
      final level = _db.auth.mfa.getAuthenticatorAssuranceLevel();
      needsSecondStep = level.nextLevel == AuthenticatorAssuranceLevels.aal2 && level.currentLevel != AuthenticatorAssuranceLevels.aal2;
      notifyListeners();
    } catch (_) {}
  }

  /// Through the site (its limits on wrong passwords, its logging); the
  /// session it hands back then talks to the database under its rules.
  Future<({String? error, String? fieldName, String? fieldError})> signIn(String method, String login, String password) async {
    final res = await siteApi('/api/app/sign-in', {method: login, 'password': password});
    final access = res.data['accessToken'] as String?;
    final refresh = res.data['refreshToken'] as String?;
    if (!res.ok || access == null || refresh == null) {
      return (error: res.error ?? 'generic', fieldName: res.fieldName, fieldError: res.fieldError);
    }
    needsSecondStep = res.data['secondStep'] == true;
    try {
      await _db.auth.setSession(refresh, accessToken: access);
    } catch (_) {
      needsSecondStep = false;
      return (error: 'generic', fieldName: null, fieldError: null);
    }
    await _loadProfile();
    notifyListeners();
    return (error: null, fieldName: null, fieldError: null);
  }

  /// The code from the authenticator app, checked by the site (same limits as there).
  Future<String?> verifySecondStep(String code) async {
    final s = session;
    if (s == null) return 'not_authenticated';
    final res = await siteApi('/api/app/second-factor', {'step': 'verify', 'code': code, 'accessToken': s.accessToken, 'refreshToken': s.refreshToken});
    if (!res.ok || res.data['ok'] != true) return res.fieldError ?? res.error ?? 'generic';
    final next = res.data['session'];
    if (next is Map && next['accessToken'] is String && next['refreshToken'] is String) {
      await _db.auth.setSession(next['refreshToken'] as String, accessToken: next['accessToken'] as String);
    }
    needsSecondStep = false;
    await _loadProfile();
    notifyListeners();
    return null;
  }

  Future<void> signOut() async {
    // The next match of whoever signed out leaves the home screen with them.
    unawaited(syncHomeWidget(null));
    // This phone stops receiving their notifications (while the session can still say so).
    await unregisterPush();
    try {
      await _db.auth.signOut();
    } catch (_) {
      await _db.auth.signOut(scope: SignOutScope.local);
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}

final authProvider = ChangeNotifierProvider<AuthState>((ref) => AuthState());

/// Two-step verification through the site (/api/app/second-factor), so wrong
/// codes count toward the same limits as on the site. A code that passes
/// changes the session; the new one is kept.
Future<SiteResult> secondFactor(String step, {String? code, String? factorId}) async {
  final s = _db.auth.currentSession;
  if (s == null) return const SiteResult({}, error: 'not_authenticated');
  final res = await siteApi('/api/app/second-factor', {
    'step': step,
    'code': ?code,
    'factorId': ?factorId,
    'accessToken': s.accessToken,
    'refreshToken': s.refreshToken,
  });
  if (!res.ok || res.data['ok'] != true) {
    return SiteResult(res.data, error: res.fieldError ?? res.error ?? 'generic', fieldName: res.fieldName, fieldError: res.fieldError);
  }
  final next = res.data['session'];
  if (next is Map && next['accessToken'] is String && next['refreshToken'] is String) {
    await _db.auth.setSession(next['refreshToken'] as String, accessToken: next['accessToken'] as String);
  }
  return res;
}

/// Whether the member has an authenticator app confirmed.
Future<bool> hasSecondFactor() async {
  try {
    final f = await _db.auth.mfa.listFactors();
    return f.totp.any((x) => x.status == FactorStatus.verified);
  } catch (_) {
    return false;
  }
}

/// Light, dark, or as the phone is set (the default); kept on this phone.
class ThemeModeState extends ChangeNotifier {
  ThemeModeState() {
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_key);
      final m = ThemeMode.values.where((x) => x.name == v).firstOrNull;
      if (m != null && m != mode) {
        mode = m;
        notifyListeners();
      }
    }, onError: (_) {});
  }

  static const _key = 'theme_mode';
  ThemeMode mode = ThemeMode.system;

  Future<void> set(ThemeMode m) async {
    mode = m;
    notifyListeners();
    try {
      (await SharedPreferences.getInstance()).setString(_key, m.name);
    } catch (_) {}
  }
}

final themeModeProvider = ChangeNotifierProvider<ThemeModeState>((ref) => ThemeModeState());
