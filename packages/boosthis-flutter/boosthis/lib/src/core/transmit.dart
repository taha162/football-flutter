import 'dart:async';
import 'dart:convert' as convert;
import 'dart:io';

import 'answer_read.dart';
import 'json.dart';
import 'kit_version.dart';
import 'end_user_consent.dart';
import 'runtime_flags.dart';
import 'kill_switch.dart';
import 'safe.dart';
import '../observers/pii.dart' show checkNoPii, findDeniedFragment, findDeniedValue;
import '../observers/pii_detected_error.dart';

/// The decoded result of a send: HTTP status + JSON-decoded body (or null).
class TransmitResult {
  const TransmitResult(this.status, this.body, {this.retryAfter, this.blockedOnDevice});
  final String? retryAfter;
  final int status;
  final Map<String, Object?>? body;

  /// Set when the kit's OWN privacy check refused this send on the device:
  /// nothing left the process. The status and body then read exactly like the
  /// server's own privacy refusal (400, `pii_detected`), so a caller that
  /// judges by status alone treats it as that refusal — never as "no answer",
  /// which would put the same payload back in line. Callers that own a batch
  /// read this to drop it and count it as refused.
  final PiiDetectedError? blockedOnDevice;

  /// The answer for a send the privacy check refused before it left. The body
  /// names only the denied fragment (a fixed word from the kit's own lists,
  /// such as `~email`), never the value that tripped it.
  factory TransmitResult.refusedOnDevice(PiiDetectedError hit) => TransmitResult(
        400,
        <String, Object?>{
          'error': Transmit.privacyRefusal,
          'detail': 'blocked on this device before sending: a field matched '
              'denied fragment "${hit.matchedFragment}"',
          'blockedOnDevice': true,
        },
        blockedOnDevice: hit,
      );
}

/// One bounded read-only answer, kept as it arrived: the status (0 when no
/// answer came), the text, and why the kit cut it short when it did
/// (`too-large` or `too-slow`, else null). A caller that has to tell an answer
/// that was too large from one too slow from one that is simply not JSON reads
/// this instead of [TransmitResult], which folds all three into a null body.
class BoundedAnswer {
  const BoundedAnswer(this.status, this.text, this.cutShort);
  final int status;
  final String text;
  final String? cutShort;
}

/// HTTP transport. Every byte the kit sends leaves through here, and every send
/// passes the no-PII guard FIRST — payload body, then URL query — in the same
/// order as the other runtimes.
///
/// The guard is the kit's real one ([checkNoPii] and [checkNoPiiInUrl]),
/// called directly. It used to be a settable hook whose default did nothing,
/// and nothing in the kit ever set it, so every payload left unchecked. There
/// is deliberately no hook any more: a check that can be swapped for a no-op
/// is one nobody can prove runs. A refused send comes back as
/// [TransmitResult.refusedOnDevice] — the server's own privacy refusal, marked
/// as decided here — never as status 0, and never as a throw.
///
/// Best effort by contract: a failed send is a dropped measurement, NEVER an
/// error thrown into the host. There is no retry storm — one attempt, a short
/// bounded timeout via `HttpClient.connectionTimeout` + a wrapping
/// `Future.timeout`, and the caller decides whether to keep the batch.
///
/// ONE shared `HttpClient` for the process lifetime (never one per call — a
/// client-per-call leaks sockets under load); each send passes its own timeout.
class Transmit {
  Transmit._();

  static HttpClient? _client;

  /// Test seam: swap the wire for a recorder. The recorder receives
  /// (method, url, headers, timeoutMs, body) and returns a [TransmitResult].
  static Future<TransmitResult> Function(
    String method,
    String url,
    Map<String, String> headers,
    int timeoutMs,
    String? body,
  )?
  _sender;

  static String userAgent() => 'boosthis-flutter/$RUNTIME_VERSION';

  /// The machine-readable word the server answers a privacy refusal with. A
  /// send refused on the device carries the same word.
  static const String privacyRefusal = 'pii_detected';

  /// The address check: every name and value in the URL's query string, each
  /// decoded, through the same screens a payload passes — a name through the
  /// denied-name list, a value through the value patterns. Only the query is
  /// read: the path carries the install id and route words the kit itself put
  /// there. Null when clean. Same rule as the Java and Python kits' address
  /// checks.
  static PiiDetectedError? checkNoPiiInUrl(String url) {
    final mark = url.indexOf('?');
    if (mark < 0) return null;
    var query = url.substring(mark + 1);
    final hash = query.indexOf('#');
    if (hash >= 0) query = query.substring(0, hash);
    if (query.isEmpty) return null;
    for (final pair in query.split('&')) {
      if (pair.isEmpty) continue;
      final eq = pair.indexOf('=');
      final name = _decodeQueryPart(eq >= 0 ? pair.substring(0, eq) : pair);
      final value = _decodeQueryPart(eq >= 0 ? pair.substring(eq + 1) : '');
      final nameHit = findDeniedFragment(name);
      if (nameHit != null) {
        return PiiDetectedError(r'$url.query.' + name, name, nameHit);
      }
      final valueHit = findDeniedValue(value);
      if (valueHit != null) {
        return PiiDetectedError(r'$url.query.' + name, name, valueHit);
      }
    }
    return null;
  }

  static String _decodeQueryPart(String raw) {
    final spaced = raw.replaceAll('+', ' ');
    try {
      return Uri.decodeComponent(spaced);
    } catch (_) {
      return spaced;
    }
  }

  static void setSenderForTests(
    Future<TransmitResult> Function(
      String method,
      String url,
      Map<String, String> headers,
      int timeoutMs,
      String? body,
    )?
    fn,
  ) {
    _sender = fn;
  }

  /// Guarded POST: the real privacy check on the payload, then on the URL,
  /// then BOOSTHIS_DISABLED (synthetic 204), then the send. Never throws into
  /// the host — a transport failure returns `{status: 0}`, and a payload or
  /// address the check refuses returns [TransmitResult.refusedOnDevice] with
  /// nothing sent.
  static Future<TransmitResult> safeTransmit(
    String url,
    Object? payload, {
    String? authToken,
    int timeoutMs = 5000,
    Map<String, String>? headers,
  }) async {
    // The privacy check runs unconditionally — inert mode silences outbound
    // traffic, it does NOT relax the privacy contract.
    final hit = checkNoPii(payload) ?? checkNoPiiInUrl(url);
    if (hit != null) return TransmitResult.refusedOnDevice(hit);
    if (RuntimeFlags.disabled || KillSwitch.stoppedUntilRestart) {
      return const TransmitResult(204, null);
    }
    return _post(url, payload, authToken, timeoutMs, headers);
  }

  /// Variant that skips ONLY the payload-body PII check for a payload whose
  /// body legitimately carries a server-issued credential the field-name check
  /// would otherwise refuse: the erase request (its delete token) and a
  /// proposal sent with this install's proof (its install token), exactly as
  /// in the Kotlin kit. These are the only two callers, and the cross-kit
  /// send-point test pins them by name. The URL query is still scanned and
  /// BOOSTHIS_DISABLED is still honoured.
  static Future<TransmitResult> safeTransmitTrustedPayload(
    String url,
    Object? payload, {
    String? authToken,
    int timeoutMs = 5000,
  }) async {
    final hit = checkNoPiiInUrl(url);
    if (hit != null) return TransmitResult.refusedOnDevice(hit);
    if (RuntimeFlags.disabled || KillSwitch.stoppedUntilRestart) {
      return const TransmitResult(204, null);
    }
    return _post(url, payload, authToken, timeoutMs);
  }

  /// Read-only GET for the live-data channels (connection status, community
  /// lookups). No body, so no payload PII check; the URL query IS still scanned
  /// (a refused address answers [TransmitResult.refusedOnDevice], nothing
  /// sent) and BOOSTHIS_DISABLED is still honoured (returns 204, no request
  /// made).
  static Future<TransmitResult> safeGet(
    String url, {
    String? authToken,
    int timeoutMs = 5000,
  }) async {
    if (!KillSwitch.allowRequest(url)) return const TransmitResult(0, null);
    final hit = checkNoPiiInUrl(url);
    if (hit != null) return TransmitResult.refusedOnDevice(hit);
    if (RuntimeFlags.disabled || KillSwitch.stoppedUntilRestart) {
      return const TransmitResult(204, null);
    }
    final headers = <String, String>{
      'Accept': 'application/json',
      'User-Agent': userAgent(),
    };
    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }
    final raw = await _send('GET', url, null, headers, timeoutMs);
    KillSwitch.observeRead(url, authToken, raw.status, Json.decode(raw.body));
    return TransmitResult(raw.status, Json.decode(raw.body), retryAfter: raw.retryAfter);
  }

  /// Read-only GET whose answer is held to [maxBytes] on the exchange's own
  /// clock, for the rule lookup. The URL query is still scanned and
  /// BOOSTHIS_DISABLED still answers 204 with no request made. Never throws:
  /// a URL the privacy check refuses returns null (nothing left the process),
  /// and a transport failure, including one partway through the answer,
  /// returns status 0. The text comes back as it arrived, with why it was cut
  /// short.
  static Future<BoundedAnswer?> boundedGet(
    String url, {
    String? authToken,
    int timeoutMs = 5000,
    required int maxBytes,
  }) async {
    if (!KillSwitch.allowRequest(url)) return const BoundedAnswer(0, '', null);
    if (checkNoPiiInUrl(url) != null) return null;
    if (RuntimeFlags.disabled || KillSwitch.stoppedUntilRestart) {
      return const BoundedAnswer(204, '', null);
    }
    final headers = <String, String>{
      'Accept': 'application/json',
      'User-Agent': userAgent(),
    };
    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }
    final raw = await _send('GET', url, null, headers, timeoutMs, maxBytes);
    KillSwitch.observeRead(url, authToken, raw.status, Json.decode(raw.body));
    return BoundedAnswer(raw.status, raw.body, raw.cutShort);
  }

  static Future<TransmitResult> _post(
    String url,
    Object? payload,
    String? authToken,
    int timeoutMs, [
    Map<String, String>? extraHeaders,
  ]) async {
    if (!KillSwitch.allowRequest(url)) return const TransmitResult(0, null);
    final body = Json.encode(payload);
    if (body == null) return const TransmitResult(422, null);

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'User-Agent': userAgent(),
    };
    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }
    if (extraHeaders != null) {
      extraHeaders.forEach((k, v) {
        if (k.isNotEmpty && v.isNotEmpty) headers[k] = v;
      });
    }

    final raw = await _send('POST', url, body, headers, timeoutMs);
    return TransmitResult(raw.status, Json.decode(raw.body), retryAfter: raw.retryAfter);
  }

  static Future<_RawResponse> _send(
    String method,
    String url,
    String? body,
    Map<String, String> headers,
    int timeoutMs, [
    int maxBytes = AnswerRead.answerMaxBytes,
  ]) async {
    // The only exception to withheld is an erasure request. Registration
    // (/installs/consent) is not end-user permission and has no exemption.
    if (!EndUserConsentGate.maySend &&
        !(method == 'POST' &&
            Uri.tryParse(url)?.path.endsWith('/installs/forget') == true)) {
      return const _RawResponse(0, '');
    }
    final sender = _sender;
    if (sender != null) {
      try {
        final r = await sender(method, url, headers, timeoutMs, body);
        return _RawResponse(r.status, Json.encode(r.body) ?? '', null, r.retryAfter);
      } catch (_) {
        return const _RawResponse(0, '');
      }
    }
    return Safe.runAsync<_RawResponse>(
      const _RawResponse(0, ''),
      () => _sendHttp(method, url, body, headers, timeoutMs, maxBytes),
    );
  }

  static Future<_RawResponse> _sendHttp(
    String method,
    String url,
    String? body,
    Map<String, String> headers,
    int timeoutMs,
    int maxBytes,
  ) async {
    final client = _client ??= HttpClient();
    // Bounded connect timeout (never longer than 3s), matching the siblings.
    final connectMs = timeoutMs < 3000 ? timeoutMs : 3000;
    client.connectionTimeout = Duration(milliseconds: connectMs);

    final uri = Uri.parse(url);
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    final answer = () async {
      final req = await client.openUrl(method, uri);
      headers.forEach(req.headers.set);
      if (body != null) {
        req.add(convert.utf8.encode(body));
      }
      return req.close();
    }();

    // Overall bound: even a hung exchange must never block a background flush
    // forever. On timeout we return a dropped-measurement result, and an
    // answer that turns up later is let go unread.
    final HttpClientResponse resp;
    try {
      resp = await answer.timeout(Duration(milliseconds: timeoutMs));
    } on TimeoutException {
      unawaited(answer.then(AnswerRead.abandon, onError: (Object _) {}));
      return const _RawResponse(0, '');
    }
    // The body is read under the answer ceiling, on the same clock. A refused
    // answer is no body, exactly like one that is not JSON: the STATUS decides.
    try {
      final bytes = await AnswerRead.read(resp, deadline, maxBytes: maxBytes);
      return _RawResponse(resp.statusCode, convert.utf8.decode(bytes), null,
          resp.headers.value('retry-after'));
    } on AnswerRefused catch (refused) {
      return _RawResponse(resp.statusCode, '', refused.refusal,
          resp.headers.value('retry-after'));
    } on FormatException {
      // Bytes that are not UTF-8 are not JSON either: no body, and the
      // STATUS still decides, as it does for every other malformed answer.
      return _RawResponse(resp.statusCode, '', null, resp.headers.value('retry-after'));
    }
  }
}

class _RawResponse {
  const _RawResponse(this.status, this.body, [this.cutShort, this.retryAfter]);
  final String? retryAfter;
  final int status;
  final String body;

  /// Why the kit cut the answer short (`too-large` / `too-slow`), else null.
  final String? cutShort;
}
