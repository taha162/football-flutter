import 'dart:async';

import 'chat_types.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'session.dart';

/// How many messages and notifications wait unread (the site's
/// `unread_counts`, which stops at 100): one copy for the whole app. It is
/// asked again the moment a message or notification reaches the member, when
/// the app comes back to the front, every minute as a safety net, and when a
/// screen says it changed ([refresh]).
class UnreadCounts extends ChangeNotifier {
  UnreadCounts(this._userId) {
    if (_userId == null) return;
    refresh();
    unawaited(_markDelivered());
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => refresh());
    _life = AppLifecycleListener(
      onResume: () {
        activity.value++;
        refresh();
        unawaited(_markDelivered());
      },
    );
    final db = Supabase.instance.client;
    _channel = db
        .channel('unread-$_userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: _userId),
          callback: (_) {
            notificationArrived.value++;
            _soon();
          },
        )
        .onPostgresChanges(
          // The database's rules decide which messages reach the member.
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (row) {
            if (row.newRecord['sender_id'] != _userId) {
              _soon();
              _deliveredSoon();
            }
          },
        )
        .subscribe();
  }

  final String? _userId;
  Timer? _timer, _debounce;
  AppLifecycleListener? _life;
  RealtimeChannel? _channel;
  bool _disposed = false;

  int messages = 0, notifications = 0;

  /// Goes up whenever something arrives (a message, a notification) or the
  /// app comes back: lists and chats listen to it to read themselves again.
  final activity = ValueNotifier<int>(0);

  /// Goes up only when a notification arrives: the bell's page and the home
  /// screen (an invitation…) read again then, not on every message.
  final notificationArrived = ValueNotifier<int>(0);

  Timer? _delivered;

  /// The other member's ticks: messages that reached this phone are marked
  /// delivered (…0061), once for a burst; when the app opens or comes back too.
  void _deliveredSoon() {
    _delivered?.cancel();
    _delivered = Timer(const Duration(milliseconds: 1200), () => unawaited(_markDelivered()));
  }

  Future<void> _markDelivered() async {
    if (_userId == null || _disposed) return;
    try {
      await Supabase.instance.client.rpc('mark_conversations_delivered');
    } catch (_) {
      // Before the site's migration 0061, or offline: the ticks stay at one.
    }
  }

  /// A burst of messages is counted once.
  void _soon() {
    activity.value++;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), refresh);
  }

  Future<void> refresh() async {
    if (_userId == null) return;
    try {
      final db = Supabase.instance.client;
      // The bell counts what the notifications page shows: not the
      // «new message» ones (the Messages tab counts those).
      final results = await Future.wait<dynamic>([
        db.rpc('unread_counts'),
        db.from('notifications').select('id').eq('user_id', _userId).isFilter('read_at', null).not('type', 'in', chatNotificationTypes).limit(100),
      ]);
      final data = results[0];
      if (_disposed || data is! Map) return;
      final m = (data['messages'] as num?)?.toInt() ?? 0, n = (results[1] as List).length;
      if (m == messages && n == notifications) return;
      messages = m;
      notifications = n;
      notifyListeners();
    } catch (_) {
      // Offline: the last counts stay until the next try.
    }
  }

  /// The bell's notifications were just read (the page opened): the badge
  /// goes at once, before the database answers.
  void notificationsSeen() {
    if (notifications == 0) return;
    notifications = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    activity.dispose();
    notificationArrived.dispose();
    _disposed = true;
    _timer?.cancel();
    _debounce?.cancel();
    _delivered?.cancel();
    _life?.dispose();
    final ch = _channel;
    if (ch != null) Supabase.instance.client.removeChannel(ch);
    super.dispose();
  }
}

final unreadProvider = ChangeNotifierProvider<UnreadCounts>((ref) => UnreadCounts(ref.watch(authProvider.select((a) => a.userId))));

/// Tells the badges to count again (a chat or the bell was just read).
void refreshUnread(WidgetRef ref) => ref.read(unreadProvider).refresh();
