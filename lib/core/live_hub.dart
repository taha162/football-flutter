import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

import 'live.dart';
import 'session.dart';

/// What the database says about the signed-in member, the moment it happens
/// (the site's live signals, …0059), on two private topics:
///  * `user:<id>`, theirs alone: a booking answered, an invitation, a friend,
///    a team, a role given or taken, and their account itself;
///  * `app`, every open app: the home banners and the admins' settings.
///
/// A signal carries only what it is about; screens listen to the counter of
/// their kind and read again through their usual queries. An admin who
/// suspends or deletes the member signs them out here at once.
class LiveHub {
  LiveHub(this._auth, this.userId) {
    // Widget tests have no server to listen to.
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final db = Supabase.instance.client;
      _own = db
          .channel('user:$userId', opts: const RealtimeChannelConfig(private: true))
          .onBroadcast(event: 'changed', callback: (m) => receive('user:$userId', 'changed', m))
          .onBroadcast(event: 'account', callback: (m) => receive('user:$userId', 'account', m))
          .subscribe();
      _app = db
          .channel('app', opts: const RealtimeChannelConfig(private: true))
          .onBroadcast(event: 'changed', callback: (m) => receive('app', 'changed', m))
          .subscribe();
    } catch (e) {
      debugPrint('live hub: $e');
    }
  }

  final AuthState _auth;
  final String userId;
  RealtimeChannel? _own, _app;

  /// Each goes up when something of its kind changed for the member.
  final bookings = ValueNotifier<int>(0);
  final invitations = ValueNotifier<int>(0);
  final friends = ValueNotifier<int>(0);
  final teams = ValueNotifier<int>(0);
  final banners = ValueNotifier<int>(0);

  /// The admins changed the opening screen (…0065).
  final openings = ValueNotifier<int>(0);

  /// The key of a public setting the admins just changed (`app.update`…).
  final setting = ValueNotifier<String?>(null);

  /// What a broadcast does once received (the channels call it; tests too).
  @visibleForTesting
  void receive(String topic, String event, Map<String, dynamic> message) {
    final p = _payload(message);
    if (topic == 'app') {
      _appChanged(p);
    } else if (event == 'account') {
      _account(p);
    } else {
      _changed(p);
    }
  }

  static Map<String, dynamic> _payload(Map<String, dynamic> m) {
    final inner = m['payload'];
    return inner is Map ? Map<String, dynamic>.from(inner) : m;
  }

  void _changed(Map<String, dynamic> p) {
    switch (p['kind']) {
      case 'bookings':
        bookings.value++;
      case 'invitations':
        invitations.value++;
      case 'friends':
        friends.value++;
      case 'teams':
        teams.value++;
      case 'roles':
        // Which admin or venue links to show: the database checks every action anyway.
        _auth.refreshProfile();
    }
  }

  void _account(Map<String, dynamic> p) {
    final status = p['status'];
    if (status == 'suspended' || status == 'deleted') _auth.endAccount(status as String);
  }

  void _appChanged(Map<String, dynamic> p) {
    switch (p['kind']) {
      case 'banners':
        banners.value++;
      case 'openings':
        openings.value++;
      case 'settings':
        // Same key twice in a row still counts as a change.
        setting.value = null;
        setting.value = p['key'] as String?;
    }
  }

  void dispose() {
    for (final ch in [_own, _app]) {
      if (ch != null) Supabase.instance.client.removeChannel(ch);
    }
    for (final n in [bookings, invitations, friends, teams, banners, openings]) {
      n.dispose();
    }
    setting.dispose();
  }
}

/// One hub per signed-in member; none while signed out.
final liveHubProvider = Provider<LiveHub?>((ref) {
  final id = ref.watch(authProvider.select((a) => a.userId));
  if (id == null) return null;
  final hub = LiveHub(ref.read(authProvider), id);
  ref.onDispose(hub.dispose);
  return hub;
});

/// Listens to one of the hub's counters for as long as a screen is open.
/// Screens hold the returned closer and call it in their dispose.
VoidCallback listenLive(WidgetRef ref, ValueListenable<Object?> Function(LiveHub hub) pick, VoidCallback onChange) {
  final hub = ref.read(liveHubProvider);
  if (hub == null) return () {};
  final n = pick(hub);
  n.addListener(onChange);
  return () {
    try {
      n.removeListener(onChange);
    } catch (_) {
      // The hub went with the member (signed out): nothing left to stop.
    }
  };
}

/// Keeps a screen live: [live] names the database topics it shows
/// (`venue:<id>`, `team:<id>`…) and the member's own kinds it depends on;
/// a signal from any of them reads the screen again once (a burst counts
/// once). Everything stops with the screen.
mixin LiveScreen<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  final _liveStops = <VoidCallback>[];
  Timer? _liveSettle;

  void live({
    List<String> topics = const [],
    List<ValueListenable<Object?> Function(LiveHub hub)> kinds = const [],
    required VoidCallback onChange,
    Duration wait = const Duration(milliseconds: 900),
  }) {
    void soon() {
      _liveSettle?.cancel();
      _liveSettle = Timer(wait, () {
        if (mounted) onChange();
      });
    }

    for (final t in topics) {
      final topic = LiveTopic(t, soon, wait: Duration.zero);
      _liveStops.add(topic.dispose);
    }
    for (final k in kinds) {
      _liveStops.add(listenLive(ref, k, soon));
    }
  }

  @override
  void dispose() {
    _liveSettle?.cancel();
    for (final stop in _liveStops) {
      stop();
    }
    _liveStops.clear();
    super.dispose();
  }
}
