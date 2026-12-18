import 'dart:async';
import 'dart:math';

import 'telemetry.dart';
import 'call_recovery.dart';
import 'transmit.dart';

/// What a copy of this install does when the server says the credential it
/// holds was REPLACED.
///
/// Every phone running an app built with one install id is a copy of the same
/// install, and the server holds one credential for it. When another copy
/// reconnects and is handed a newer credential, this copy's uploads and
/// check-ins start coming back refused — and without this, it stays silent
/// until the app is reinstalled.
///
/// The rules, the same in every kit:
/// - Trigger: an upload or check-in answered 401 whose body carries
///   `credentialRefusal: "mismatch"`. Nothing else renews: not a 429, a 5xx,
///   a network error, `"missing"`, `"not_on_file"`, or `credentials_cut`.
/// - Action: reconnect WITHOUT the held credential, adopt and persist whatever
///   credential comes back ([Telemetry.renewCredential]), and retry the
///   refused call ONCE with it.
/// - Never a new install id, never the reinstall self-heal.
/// - Concurrent refusals share one renewal. Answered attempts wait an hour;
///   unanswered attempts wait at least about a minute. A renewed credential refused again is
///   reported, never renewed again, so nothing can loop.
/// - No credential, or the same one, back: nothing changes and the refusal is
///   reported once ([Telemetry.noteUploadRefused], the existing refused-upload
///   wording) by the call that was refused.
class CredentialRenewal {
  CredentialRenewal._();

  /// The machine-readable field a 401 carries to say why the credential was
  /// refused, and the one value of it that renews.
  static const String refusalField = 'credentialRefusal';
  static const String mismatch = 'mismatch';

  static Future<String?>? _inFlight;

  /// The credential the last renewal started FROM.
  static String? _attemptedFor;
  static int _until = 0;
  static int _misses = 0;
  static bool _answered = false;
  static int _retryAfter = 0;
  static int _generation = 0;

  static void noteAnswer(TransmitResult result) {
    // A 2xx with no credential that is not the orphan answer is temporary
    // (two copies asking in the same moment), like a lost reply:
    // docs/kit-call-recovery.md.
    final body = result.body;
    final token = body?['deleteToken'];
    final credentialless = result.status >= 200 &&
        result.status < 300 &&
        (token is! String || token.isEmpty) &&
        body?['status'] != 'already_registered_no_token';
    _answered = CallRecovery.answered(result) && !credentialless;
    _retryAfter = CallRecovery.retryAfter(result);
  }

  /// The credential the last renewal PRODUCED.
  static String? _renewed;

  /// True only for the one refusal that renews: a 401 saying the presented
  /// credential is not the one on file because it was replaced.
  static bool isMismatch(int status, Map<String, Object?>? body) {
    if (status != 401 || body == null) return false;
    if (body['error'] == 'credentials_cut') return false;
    return body[refusalField] == mismatch;
  }

  /// Send with the held credential; on a "mismatch" refusal renew once and
  /// send once more with the renewed credential. Returns the answer the call
  /// site should judge: the retry's when one ran, otherwise the original. A
  /// send that throws is the call site's to catch, exactly as before.
  static Future<TransmitResult> send(
    String held,
    Future<TransmitResult> Function(String token) attempt,
  ) async {
    final first = await attempt(held);
    if (!isMismatch(first.status, first.body)) return first;
    final fresh = await renew(held);
    if (fresh == null || fresh == held) return first;
    return attempt(fresh);
  }

  /// The single-flight renewal. Returns a credential to retry with, or null.
  static Future<String?> renew(String stale) {
    final flight = _inFlight;
    if (flight != null) return flight;
    // The renewed credential refused again: stop, never loop.
    if (stale == _renewed) return Future<String?>.value(null);
    if (stale == _attemptedFor && CallRecovery.clock() < _until) {
      // A refusal arriving during the memo window may adopt a newer held
      // credential, but cannot start another renewal.
      final renewed = Telemetry.readToken();
      return Future<String?>.value(
        renewed != stale ? renewed : null,
      );
    }
    if (_attemptedFor != stale) _misses = 0;
    _attemptedFor = stale;
    _until = CallRecovery.clock() + 60000;
    _answered = false;
    _retryAfter = 0;
    final future = _run(stale);
    _inFlight = future;
    return future;
  }

  static Future<String?> _run(String stale) async {
    final generation = _generation;
    String? fresh;
    try {
      fresh = await Telemetry.renewCredential(stale);
    } catch (_) {
      fresh = null;
    }
    if (generation != _generation) return null;
    _inFlight = null;
    if (_answered) {
      _until = CallRecovery.clock() + 3600000;
      _misses = 0;
    } else {
      _until = CallRecovery.clock() +
          max(_retryAfter, CallRecovery.delay(_misses++, floor: 60000));
    }
    if (fresh != null && fresh != stale) _renewed = fresh;
    return fresh;
  }

  static void resetForTests() {
    _generation++;
    _until = 0;
    _misses = 0;
    _answered = false;
    _inFlight = null;
    _attemptedFor = null;
    _renewed = null;
  }
}
