import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The database's "this changed" signals (the site's live match updates,
/// …0057): a private broadcast topic — `match:<id>` for a match's page,
/// `matches:<city>` for a city's lists. Nothing is read until a signal comes;
/// then [onChange] runs once for a burst of them (a join changes the
/// players and the count together). The screen reads again with its usual
/// queries, so a signal itself carries nothing.
class LiveTopic {
  LiveTopic(this.topic, this.onChange, {this.wait = const Duration(milliseconds: 700)}) {
    // Widget tests have no server to listen to.
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final db = Supabase.instance.client;
      _channel = db
          .channel(topic, opts: const RealtimeChannelConfig(private: true))
          .onBroadcast(
            event: 'changed',
            callback: (_) {
              _timer?.cancel();
              _timer = Timer(wait, () {
                if (!_closed) onChange();
              });
            },
          )
          .subscribe();
    } catch (e) {
      // No connection set up (a test, or before sign-in): nothing live.
      debugPrint('live $topic: $e');
    }
  }

  final String topic;
  final VoidCallback onChange;
  final Duration wait;
  RealtimeChannel? _channel;
  Timer? _timer;
  bool _closed = false;

  void dispose() {
    _closed = true;
    _timer?.cancel();
    final ch = _channel;
    if (ch != null) Supabase.instance.client.removeChannel(ch);
  }
}
