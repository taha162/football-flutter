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
const _voipKey = 'malaab.voipToken';

bool get _supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

/// Whether notifications can reach this phone: the build has what they need
/// (Firebase's settings on Android), and the member allows them.
typedef PushStatus = ({bool configured, bool allowed});

Future<PushStatus?> pushStatus() async {
  if (!_supported) return null;
  try {
    final m = await _channel.invokeMapMethod<String, Object?>('status');
    if (m == null) return null;
    return (configured: m['configured'] == true, allowed: m['allowed'] == true);
  } catch (_) {
    return null;
  }
}

/// Asks the phone for permission to show notifications (the welcome, before
/// sign-in). The token the phone hands back is only registered after sign-in
/// ([registerForPush]); this just puts the question. True when allowed.
Future<bool> askPushPermission() async {
  if (!_supported) return false;
  try {
    await _channel.invokeMethod<String>('token').timeout(const Duration(minutes: 3));
  } catch (_) {
    // No Firebase settings in this build, or no answer: the status says the rest.
  }
  return (await pushStatus())?.allowed ?? false;
}

DateTime? _registeredAt;

/// Registers again when the app comes back to the front, at most every 6
/// hours: a token the phone changed meanwhile, or a permission given in the
/// phone's settings, then reaches the site without signing out and in.
Future<void> refreshPushRegistration() async {
  final at = _registeredAt;
  if (at != null && DateTime.now().difference(at) < const Duration(hours: 6)) return;
  await registerForPush();
}

/// Registers this phone for the signed-in member's notifications. True when
/// the phone has a token and the site has it.
Future<bool> registerForPush() async {
  if (!_supported) return false;
  var ok = false;
  try {
    // The first time, the phone asks the member: they may take their time.
    final token = await _channel.invokeMethod<String>('token').timeout(const Duration(minutes: 3));
    if (token == null || token.isEmpty) return false;
    await Supabase.instance.client.rpc(
      'register_push_device',
      params: {'p_token': token, 'p_platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'},
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    _registeredAt = DateTime.now();
    ok = true;
  } catch (_) {
    // No notifications on this phone; everything else works.
  }
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    try {
      await _registerVoip(await _channel.invokeMethod<String>('voipToken'));
    } catch (_) {}
  }
  return ok;
}

/// iPhone: the PushKit token calls ring through with the app closed (the
/// site's VoIP push, migration 0054). It can come before or after sign-in.
Future<void> _registerVoip(String? token) async {
  if (token == null || token.length < 20 || Supabase.instance.client.auth.currentSession == null) return;
  try {
    await Supabase.instance.client.rpc('register_push_device', params: {'p_token': token, 'p_platform': 'ios_voip'});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_voipKey, token);
  } catch (_) {}
}

/// Signing out: this phone stops receiving the member's notifications
/// (while the session still allows saying so).
Future<void> unregisterPush() async {
  if (!_supported) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    for (final key in [_tokenKey, _voipKey]) {
      final token = prefs.getString(key);
      if (token == null) continue;
      await Supabase.instance.client.rpc('unregister_push_device', params: {'p_token': token});
      await prefs.remove(key);
    }
  } catch (_) {}
}

/// A call the site's push rings while the app is on the screen (Android): the
/// app rings it itself (the call engine listens here).
void Function(String callId)? onPushedCall;

/// Opens the page of a tapped notification: the one that started the app,
/// and every one tapped while it runs. A web address (the admins' link on a
/// notification to everyone) goes to [openWeb].
void listenToPushTaps(void Function(String route) open, {void Function(Uri link)? openWeb}) {
  if (!_supported) return;
  void handle(String href) {
    final web = href.startsWith('https://') ? Uri.tryParse(href) : null;
    if (web != null && openWeb != null) return openWeb(web);
    open(screenFor(href));
  }

  _channel.setMethodCallHandler((call) async {
    if (call.method == 'tap' && call.arguments is String) handle(call.arguments as String);
    if (call.method == 'call' && call.arguments is String) onPushedCall?.call(call.arguments as String);
    if (call.method == 'voipToken' && call.arguments is String) await _registerVoip(call.arguments as String);
  });
  _channel.invokeMethod<String>('initialHref').then((href) {
    if (href != null && href.isNotEmpty) handle(href);
  }, onError: (_) {});
}
