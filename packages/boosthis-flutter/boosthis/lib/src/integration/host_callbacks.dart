import '../core/kill_switch.dart';
import '../core/safe.dart';

/// Observation never encloses the host's callback in a catch boundary.
/// Shared by the Flutter bridges so their forwarding semantics are testable
/// on the Dart VM without pretending to run Flutter's dispatcher.
class HostCallbacks {
  static R dispatch<T, R>(
    T event, {
    required void Function(T) observe,
    required R Function(T) forward,
  }) {
    if (KillSwitch.isActive()) Safe.fire(() => observe(event));
    return forward(event);
  }
}
