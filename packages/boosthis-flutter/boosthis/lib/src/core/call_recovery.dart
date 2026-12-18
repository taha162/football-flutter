import 'dart:io';
import 'dart:math';
import 'transmit.dart';

/// One schedule for temporary failures; the clock and spread are test seams.
class CallRecovery {
  static int Function() clock = () => DateTime.now().millisecondsSinceEpoch;
  static double Function() random = Random().nextDouble;
  static const steps = [15000, 45000, 120000, 300000];
  static int delay(int step, {int floor = 0}) =>
      (max(floor, steps[min(step, steps.length - 1)]) *
          (0.9 + random() * 0.2)).round();
  static bool answered(TransmitResult result) =>
      (result.status >= 200 && result.status < 300 && result.body != null) ||
      (result.status >= 400 && result.status < 500 &&
          ![404, 408, 429].contains(result.status));
  static int retryAfter(TransmitResult result) {
    if (result.status != 429 || result.retryAfter == null) return 0;
    final text = result.retryAfter!;
    var ms = (double.tryParse(text) ?? 0) * 1000;
    if (double.tryParse(text) == null) {
      try { ms = (HttpDate.parse(text).millisecondsSinceEpoch - clock()).toDouble(); }
      catch (_) {}
    }
    return ms.clamp(0, 86400000).round();
  }
}
