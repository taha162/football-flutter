/// How the phone is held (its gravity sensor, from the channel «malaab/tilt»):
/// ios/Runner/Tilt.swift, android/…/Tilt.kt. Nothing on a phone without one.
library;

import 'dart:async';

import 'package:flutter/services.dart';

abstract final class Tilt {
  static const _channel = EventChannel('malaab/tilt');

  /// -1 to 1, across and down, from the way the phone has lately been held:
  /// the light comes back to the middle whichever way that is.
  static Stream<Offset> changes() {
    Offset? rest, last;
    return _channel.receiveBroadcastStream().map((event) {
      final now = Offset(((event as List)[0] as num).toDouble(), (event[1] as num).toDouble());
      rest = rest == null ? now : Offset.lerp(rest, now, 0.006)!;
      final to = Offset(((now.dx - rest!.dx) * 2.6).clamp(-1, 1).toDouble(), ((now.dy - rest!.dy) * 2.6).clamp(-1, 1).toDouble());
      // The sensor's own shiver is left out.
      return last = last == null ? to : Offset.lerp(last, to, 0.22)!;
    });
  }
}
