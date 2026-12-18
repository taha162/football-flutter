import 'store.dart';

/// The customer's banner drives this switch, not the server's registration
/// handshake (/installs/consent). Nothing this kit stores on an end user's
/// device is strictly necessary; see the device-storage decision record.
/// Default granted preserves existing installs. No DNT inference is made.
enum EndUserConsent { granted, withheld, memoryOnly }

extension EndUserConsentWire on EndUserConsent {
  String get wire => switch (this) {
    EndUserConsent.granted => 'granted',
    EndUserConsent.withheld => 'withheld',
    EndUserConsent.memoryOnly => 'memory-only',
  };
}

/// Leaf state machine. The store owns the persistence flag so it need not
/// import this module; all durable accesses share its existing memory path.
class EndUserConsentGate {
  EndUserConsentGate._();
  static EndUserConsent _state = EndUserConsent.granted;
  static EndUserConsent get state => _state;
  static bool get maySend => _state != EndUserConsent.withheld;

  static EndUserConsent set(Object? next) {
    if (next is! EndUserConsent || next == _state) return _state;
    final previous = _state;
    _state = next;
    Store.setPersistenceAllowed(next == EndUserConsent.granted);
    if (previous == EndUserConsent.granted || next == EndUserConsent.withheld) {
      Store.forgetAll();
    }
    return _state;
  }
}