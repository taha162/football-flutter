/// The phone's own call screens for the app's calls: CallKit on iPhone (the
/// lock-screen answer slider, the green call pill, calls listed in Recents)
/// and Android's call notification with a foreground service, so a call
/// keeps its microphone and carries on when the member leaves the app.
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

/// What the member did on the phone's call screen.
sealed class SystemCallAction {
  const SystemCallAction(this.id);
  final String id;
}

class SystemAccept extends SystemCallAction {
  const SystemAccept(super.id);
}

class SystemDecline extends SystemCallAction {
  const SystemDecline(super.id);
}

class SystemEnd extends SystemCallAction {
  const SystemEnd(super.id);
}

class SystemMute extends SystemCallAction {
  const SystemMute(super.id, this.muted);
  final bool muted;
}

/// The phone's call screens. Every call is wrapped: a phone without them
/// (an old Android, a refused permission) still has the in-app call.
abstract class SystemCalls {
  /// The phone's call screens, or null where there are none (the web, tests).
  static SystemCalls? forPlatform() {
    if (kIsWeb) return null;
    if (!Platform.isIOS && !Platform.isAndroid) return null;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    return _CallKitCalls();
  }

  /// A new identity for a call on the phone's screens (CallKit wants a UUID).
  static String newId() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  Stream<SystemCallAction> get actions;

  /// Rings with the phone's own incoming-call screen.
  Future<void> incoming(String id, {required String name, String? avatarUrl});

  /// A call under way, shown by the phone (started here, or answered here).
  Future<void> ongoing(String id, {required String name, String? avatarUrl});

  Future<void> connected(String id);

  Future<void> mute(String id, bool muted);

  Future<void> ended(String id);

  /// The calls already answered on the phone's screen (the app may have been
  /// opened by that answer, before it knew of the call).
  Future<Set<String>> answered();

  /// Whether the phone shows [id] ringing on its own screen right now.
  Future<bool> isRinging(String id);

  /// Whether the phone already knows the call [id]: ringing on its screen,
  /// answered there, or under way.
  Future<bool> isKnown(String id);

  /// Answers the call [id] that rings on the phone's own screen, as its
  /// answer button would (Android): the phone's call carries on, with the
  /// service that keeps its sound outside the app. False where the phone
  /// doesn't ring it, or can't be told (iPhone).
  Future<bool> acceptRinging(String id);

  /// The call is connected with the app on the screen: the service that
  /// keeps its microphone and sound outside the app runs (Android).
  Future<void> keepAlive(String id);

  /// The call's sound to the loudspeaker or the earpiece, through the
  /// phone's call (Android's Telecom owns the route of a call it hosts).
  /// False when the phone can't set it: the app then sets it itself.
  Future<bool> route(String id, {required bool speaker});

  /// Asks, ahead of any call and while the app is in front, what a call
  /// needs on Android: notifications and the full-screen ringing. Never
  /// during a call: a settings page opening then would put the app in the
  /// background just as the call's foreground service starts, which Android
  /// refuses, and the call would lose its sound outside the app.
  Future<void> prepare();
}

class _CallKitCalls implements SystemCalls {
  _CallKitCalls() {
    _sub = FlutterCallkitIncoming.onEvent.listen(_onEvent, onError: (_) {});
    // Android 13+ asks for notifications, Android 14+ for the full-screen
    // incoming call: asked ahead of calls ([prepare]).
  }

  final _actions = StreamController<SystemCallAction>.broadcast();
  // ignore: unused_field
  StreamSubscription<CallEvent?>? _sub;
  bool _asked = false;

  @override
  Stream<SystemCallAction> get actions => _actions.stream;

  void _onEvent(CallEvent? e) {
    switch (e) {
      case CallEventActionCallAccept(:final callKitParams):
        _actions.add(SystemAccept(callKitParams.id));
      case CallEventActionCallDecline(:final callKitParams):
        _actions.add(SystemDecline(callKitParams.id));
      case CallEventActionCallEnded(:final callKitParams):
        _actions.add(SystemEnd(callKitParams.id));
      case CallEventActionCallToggleMute(:final id, :final isMuted):
        _actions.add(SystemMute(id, isMuted));
      default:
        break;
    }
  }

  CallKitParams _params(String id, String name, String? avatarUrl) => CallKitParams(
    id: id,
    nameCaller: name.isEmpty ? 'لاعب' : name,
    appName: 'الملعب',
    avatar: avatarUrl,
    handle: name.isEmpty ? 'مكالمة صوتية' : name,
    type: 0,
    duration: 55000,
    missedCallNotification: const NotificationParams(showNotification: false),
    callingNotification: const NotificationParams(showNotification: true, isShowCallback: true, subtitle: 'مكالمة جارية', callbackText: 'إنهاء'),
    android: const AndroidParams(
      isCustomNotification: true,
      isShowLogo: false,
      backgroundColor: '#06120B',
      actionColor: '#B8F23F',
      textColor: '#FFFFFF',
      incomingCallNotificationChannelName: 'مكالمات واردة',
      missedCallNotificationChannelName: 'مكالمات فائتة',
      isShowFullLockedScreen: true,
      isImportant: true,
      textAccept: 'رد',
      textDecline: 'رفض',
    ),
    ios: const IOSParams(
      handleType: 'generic',
      supportsVideo: false,
      maximumCallGroups: 1,
      maximumCallsPerCallGroup: 1,
      supportsDTMF: false,
      supportsHolding: false,
      supportsGrouping: false,
      supportsUngrouping: false,
      includesCallsInRecents: true,
      configureAudioSession: true,
      audioSessionMode: 'voiceChat',
      audioSessionActive: true,
    ),
  );

  Future<void> _ask() async {
    if (_asked) return;
    _asked = true;
    if (!Platform.isAndroid) return;
    try {
      await FlutterCallkitIncoming.requestNotificationPermission({
        'title': 'السماح بإشعارات المكالمات',
        'rationaleMessagePermission': 'ليظهر لك من يتصل بك وأنت خارج التطبيق.',
        'postNotificationMessageRequired': 'فعّل الإشعارات من الإعدادات ليرن هاتفك عند المكالمات.',
      });
      if (!await FlutterCallkitIncoming.canUseFullScreenIntent()) await FlutterCallkitIncoming.requestFullIntentPermission();
    } catch (_) {}
  }

  Future<void> _try(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }

  @override
  Future<void> incoming(String id, {required String name, String? avatarUrl}) =>
      _try(() => FlutterCallkitIncoming.showCallkitIncoming(_params(id, name, avatarUrl)));

  @override
  Future<void> ongoing(String id, {required String name, String? avatarUrl}) => _try(() => FlutterCallkitIncoming.startCall(_params(id, name, avatarUrl)));

  @override
  Future<void> prepare() => _ask();

  @override
  Future<void> connected(String id) => _try(() => FlutterCallkitIncoming.setCallConnected(id));

  @override
  Future<void> mute(String id, bool muted) => _try(() => FlutterCallkitIncoming.muteCall(id, isMuted: muted));

  @override
  Future<void> ended(String id) => _try(() => FlutterCallkitIncoming.endCall(id));

  static const _call = MethodChannel('malaab/call');

  @override
  Future<bool> isKnown(String id) async {
    if (Platform.isAndroid) {
      try {
        return await _call.invokeMethod<bool>('known', {'id': id}) ?? false;
      } catch (_) {}
    }
    try {
      final calls = await FlutterCallkitIncoming.activeCalls();
      return calls.any((c) => c.id.toLowerCase() == id.toLowerCase());
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> acceptRinging(String id) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _call.invokeMethod<bool>('accept', {'id': id}) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> keepAlive(String id) async {
    if (!Platform.isAndroid) return;
    try {
      await _call.invokeMethod<bool>('keep', {'id': id});
    } catch (_) {}
  }

  @override
  Future<bool> route(String id, {required bool speaker}) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _call.invokeMethod<bool>('route', {'id': id, 'speaker': speaker}) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isRinging(String id) async {
    try {
      final calls = await FlutterCallkitIncoming.activeCalls();
      return calls.any((c) => c.id.toLowerCase() == id.toLowerCase() && !c.isAccepted);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Set<String>> answered() async {
    try {
      final calls = await FlutterCallkitIncoming.activeCalls();
      return {
        for (final c in calls)
          if (c.isAccepted) c.id.toLowerCase(),
      };
    } catch (_) {
      return const {};
    }
  }
}
