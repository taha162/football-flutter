import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:math';

import 'package:http/http.dart' as http;

/// Every request to the database, Auth and storage goes through this:
///  * reads (GET, HEAD) give up after [readLimit] and are tried again up to
///    [retries] times, waiting longer each time with a random spread, so a
///    weak signal costs a short wait instead of an endless spinner, and many
///    phones coming back at once don't all ask in the same instant;
///  * writes are never repeated (a booking must not be made twice); they get
///    a longer [writeLimit], and uploads to storage none (a video on a slow
///    network takes as long as it takes).
class SteadyClient extends http.BaseClient {
  SteadyClient({
    http.Client? inner,
    this.readLimit = const Duration(seconds: 15),
    this.writeLimit = const Duration(seconds: 60),
    this.retries = 2,
    this.backoff = const Duration(milliseconds: 400),
    Random? random,
  }) : _inner = inner ?? http.Client(),
       _random = random ?? Random();

  final http.Client _inner;
  final Duration readLimit, writeLimit, backoff;
  final int retries;
  final Random _random;

  static bool _isRead(http.BaseRequest r) => r.method == 'GET' || r.method == 'HEAD';

  /// Worth asking again: the server's gateway was busy or restarting.
  static bool _busy(int status) => status == 502 || status == 503 || status == 504;

  /// The wait before try [attempt] (1, 2…): doubling, plus up to half again at random.
  Duration delayFor(int attempt) {
    final base = backoff * pow(2, attempt - 1).toInt();
    return base + Duration(milliseconds: _random.nextInt(base.inMilliseconds ~/ 2 + 1));
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!_isRead(request) || request is! http.Request) {
      final upload = request.url.path.contains('/storage/v1/object');
      final sent = _inner.send(request);
      return upload ? sent : sent.timeout(writeLimit);
    }
    var attempt = 0;
    while (true) {
      // A request can be sent once: each try sends a fresh copy.
      final copy = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..followRedirects = request.followRedirects
        ..maxRedirects = request.maxRedirects
        ..persistentConnection = request.persistentConnection;
      try {
        final res = await _inner.send(copy).timeout(readLimit);
        if (!_busy(res.statusCode) || attempt >= retries) return res;
        // Let the connection go before asking again.
        unawaited(res.stream.drain<void>().catchError((_) {}));
      } on TimeoutException {
        if (attempt >= retries) rethrow;
      } on SocketException {
        if (attempt >= retries) rethrow;
      } on http.ClientException {
        if (attempt >= retries) rethrow;
      }
      attempt++;
      await Future<void>.delayed(delayFor(attempt));
    }
  }

  @override
  void close() => _inner.close();
}
