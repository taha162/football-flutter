import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'site_api.dart';

SupabaseClient get _db => Supabase.instance.client;

/// The member's profile: what the screens show about them. Roles are not
/// read here: every action is checked again by the database's rules.
class Profile {
  const Profile({required this.id, required this.displayName, this.avatarPath, this.cityId, this.username, this.onboarded = false, this.positions = const []});

  final String id, displayName;
  final String? avatarPath, cityId, username;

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
      final row = await _db.from('profiles').select('id, display_name, username, avatar_path, city_id, onboarded_at, positions').eq('id', id).maybeSingle();
      if (row != null) {
        profile = Profile(
          id: id,
          displayName: row['display_name'] as String? ?? '',
          avatarPath: row['avatar_path'] as String?,
          cityId: row['city_id'] as String?,
          username: row['username'] as String?,
          onboarded: row['onboarded_at'] != null,
          positions: ((row['positions'] as List?) ?? const []).whereType<String>().toList(),
        );
        notifyListeners();
      }
    } catch (_) {
      // Shown again on the next change; the screens work without it.
    }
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
