/// Notifications on this phone (the site's migration 0051): the phone's own
/// token (FCM on Android, APNs on iPhone, from the app's native side through
/// the channel «malaab/push») is registered for the signed-in member, and
/// the site sends to it. Asked once, after sign-in. A build without the
/// settings notifications need (Firebase's file on Android, the push
/// capability on iPhone) simply has none.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'links.dart';

const _channel = MethodChannel('malaab/push');
const _tokenKey = 'malaab.pushToken';

bool get _supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

/// Registers this phone for the signed-in member's notifications.
Future<void> registerForPush() async {
  if (!_supported) return;
  try {
    final token = await _channel.invokeMethod<String>('token').timeout(const Duration(seconds: 30));
    if (token == null || token.isEmpty) return;
    await Supabase.instance.client.rpc(
      'register_push_device',
      params: {'p_token': token, 'p_platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'},
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
  } catch (_) {
    // No notifications on this phone; everything else works.
  }
}

/// Signing out: this phone stops receiving the member's notifications
/// (while the session still allows saying so).
Future<void> unregisterPush() async {
  if (!_supported) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    if (token == null) return;
    await Supabase.instance.client.rpc('unregister_push_device', params: {'p_token': token});
    await prefs.remove(_tokenKey);
  } catch (_) {}
}

/// Opens the page of a tapped notification: the one that started the app,
/// and every one tapped while it runs.
void listenToPushTaps(void Function(String route) open) {
  if (!_supported) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'tap' && call.arguments is String) open(screenFor(call.arguments as String));
  });
  _channel.invokeMethod<String>('initialHref').then((href) {
    if (href != null && href.isNotEmpty) open(screenFor(href));
  }, onError: (_) {});
}
