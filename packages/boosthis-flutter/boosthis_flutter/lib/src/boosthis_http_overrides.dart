/// BoosthisHttpOverrides — outbound network sampling, installed by the start
/// call from 0.1.98 (`autoWrapNetwork: false` opts out) or by hand.
///
/// Imports only `dart:` libraries and the pure `boosthis` package, so it runs on
/// the plain Dart VM too: the optional `boosthis_dio` add-on's tests drive this
/// very file next to real Dio traffic to prove every call is counted once. It
/// still ships inside the Flutter adapter package. See `../../../PORT_CONTRACT.md`.
///
/// Install it CHAINED so a host `HttpOverrides.global` is never clobbered:
///
///     BoosthisHttpOverrides.install();
///
/// It wraps `dart:io` `HttpClient` request lifecycles and reports, per request,
/// only counts and durations to the pure package's network sampler — never the
/// URL, headers, body, query string or status body. Instrumented-outbound-only,
/// exactly like every other kit. This covers `dart:io` and package:http clients,
/// and Dio on its default IO adapter. Dio on any other adapter, or behind an
/// app's own overrides that push this one aside, needs the optional
/// `boosthis_dio` add-on's interceptor. Both report through the pure package's
/// one outbound seam (`OutboundCall`), which counts each request once when both
/// are installed.
///
/// Every hook is guarded so a failure inside the kit can never break the host's
/// outbound HTTP.
library;

import 'dart:async' show StreamView;
import 'dart:convert' show Encoding;
import 'dart:io';

import 'package:boosthis/boosthis.dart' as boosthis;

/// True when compiled for a browser — the same test Flutter's `kIsWeb` makes
/// (older SDKs set `dart.library.js_util`, newer ones `dart.library.js_interop`).
/// This file imports no Flutter library (see above), so it cannot import
/// `kIsWeb` itself; the `boosthis_dio` add-on makes the same test the same way.
const bool _onWeb = bool.fromEnvironment('dart.library.js_util') ||
    bool.fromEnvironment('dart.library.js_interop');

/// A chained `HttpOverrides` that samples outbound request timing.
class BoosthisHttpOverrides extends HttpOverrides {
  BoosthisHttpOverrides._(this._previous);

  final HttpOverrides? _previous;

  static bool _installed = false;
  static BoosthisHttpOverrides? _instance;

  /// Install chained over the current global. Idempotent. Does nothing on the
  /// web, where there is no `HttpOverrides` and the kit stands down.
  ///
  /// PASSING THE TRACE ON (BOOSTHIS_TRACE_PROPAGATION_V1). The three trace
  /// headers are written only to a host named in [propagateTo] (a bare host
  /// or a leading-dot suffix) and to this project's own servers, known by
  /// code from the kit's check-in — never to anyone else, never over a header
  /// the app wrote itself. `ownServers: false` turns the second way off;
  /// `propagateTo: ['off']` turns both off. A request that carries the trace
  /// follows its redirects through this wrapper, one hop at a time, so the
  /// headers never ride a redirect to a host that may not see them. The
  /// setting is shared with the Dio add-on's interceptor: the last one stated
  /// wins, even on a repeat call, and leaving both out changes nothing.
  static void install({List<String>? propagateTo, bool? ownServers}) {
    if (_onWeb) return;
    try {
      if (propagateTo != null || ownServers != null) {
        boosthis.TracePropagation.configure(
          propagateTo: propagateTo,
          ownServers: ownServers,
        );
      }
    } catch (_) {
      /* never break the host's networking */
    }
    try {
      if (_installed) return;
      _installed = true;
      final instance = BoosthisHttpOverrides._(HttpOverrides.current);
      _instance = instance;
      HttpOverrides.global = instance;
      boosthis.Boosthis.setHttpOverridesCurrentProbe(
        () => identical(HttpOverrides.current, _instance),
      );
      // Installed, from the start call or by hand: from here on, being pushed
      // aside is positive evidence the kit can name (screen_reach.dart).
      boosthis.Boosthis.noteNetworkInstalled();
    } catch (_) {
      /* never break the host's networking */
    }
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    if (!boosthis.KillSwitch.isActive()) {
      return _previous?.createHttpClient(context) ?? super.createHttpClient(context);
    }
    // Delegate client creation to the previous override (or the platform
    // default) so we never change how the host's client is built, then wrap it.
    HttpClient inner;
    try {
      inner =
          _previous?.createHttpClient(context) ??
          super.createHttpClient(context);
    } catch (_) {
      // If our chaining fails, fall back to the framework default so the host
      // still gets a working client.
      return super.createHttpClient(context);
    }
    try {
      return _BoosthisHttpClient(inner);
    } catch (_) {
      return inner;
    }
  }

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) {
    if (!boosthis.KillSwitch.isActive()) {
      return _previous?.findProxyFromEnvironment(url, environment) ??
          super.findProxyFromEnvironment(url, environment);
    }
    try {
      final HttpOverrides? prev = _previous;
      if (prev != null) return prev.findProxyFromEnvironment(url, environment);
    } catch (_) {
      /* fall through to default */
    }
    return super.findProxyFromEnvironment(url, environment);
  }
}

/// Thin wrapper that times request→response and reports counts/durations only.
/// It forwards every method verbatim to the inner client; only [openUrl] adds a
/// timing hook (all HttpClient.get/post/etc. funnel through openUrl).
class _BoosthisHttpClient implements HttpClient {
  _BoosthisHttpClient(this._inner);

  final HttpClient _inner;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (!boosthis.KillSwitch.isActive()) return _inner.openUrl(method, url);
    // Begun at the synchronous call site: the clock starts now and the span's
    // parent is the scope open NOW, never one open after this Future resolves.
    final boosthis.OutboundCall call = boosthis.OutboundCall.begin(
      method: method,
      host: url.host,
    );
    return _inner.openUrl(method, url).then((HttpClientRequest req) {
      // The request is opened; the call ends when its response arrives (the
      // round trip to the status line and headers), recorded on close below.
      return _BoosthisHttpClientRequest(req, call, this);
    });
  }

  // Everything else is a verbatim forward. HttpClient.get/getUrl/post/... are
  // implemented on top of openUrl, so instrumenting openUrl is enough.

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) => openUrl(method, Uri(scheme: 'http', host: host, port: port, path: path));

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('get', host, port, path);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('get', url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('post', host, port, path);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('post', url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('put', host, port, path);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('put', url);

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('delete', host, port, path);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('delete', url);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('patch', host, port, path);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('patch', url);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('head', host, port, path);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('head', url);

  // ── Pass-through configuration surface ──────────────────────────────────────

  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;

  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;

  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;

  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => _inner.maxConnectionsPerHost = value;

  @override
  String? get userAgent => _inner.userAgent;
  @override
  set userAgent(String? value) => _inner.userAgent = value;

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addCredentials(url, realm, credentials);

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addProxyCredentials(host, port, realm, credentials);

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => _inner.authenticate = f;

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => _inner.authenticateProxy = f;

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => _inner.badCertificateCallback = callback;

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => _inner.connectionFactory = f;

  @override
  set findProxy(String Function(Uri url)? f) => _inner.findProxy = f;

  @override
  set keyLog(void Function(String line)? callback) => _inner.keyLog = callback;

  @override
  void close({bool force = false}) => _inner.close(force: force);
}

/// Wraps an [HttpClientRequest] only to observe when its response arrives. It
/// forwards every member to the inner request; it overrides [close] to report
/// the send and the response through the pure package's one outbound seam.
class _BoosthisHttpClientRequest implements HttpClientRequest {
  _BoosthisHttpClientRequest(this._inner, this._call, this._client);

  final HttpClientRequest _inner;
  final boosthis.OutboundCall _call;
  final _BoosthisHttpClient _client;

  /// The redirects already followed on the way to this request, when this
  /// request is a hop the wrapper itself opened. Empty for the app's own.
  List<RedirectInfo> _prior = const <RedirectInfo>[];

  /// The app's own redirect limit, carried onto every hop the wrapper opens.
  int? _maxTotal;

  /// The future [close] answers with, once closed: [done] answers the same.
  Future<HttpClientResponse>? _closed;

  String? _firstHeader(HttpHeaders headers, String name) {
    final values = headers[name];
    return values == null || values.isEmpty ? null : values.first;
  }

  @override
  Future<HttpClientResponse> close() {
    var carried = false;
    var follow = false;
    try {
      // The headers are written only where this destination may see them, and
      // never over a header the app wrote. A Boosthis Dio interceptor's own
      // headers arriving here are how the seam knows this request is one call.
      carried = _call.attachTraceHeaders(
        read: (String name) => _firstHeader(_inner.headers, name),
        remove: (String name) => _inner.headers.removeAll(name),
        set: (String name, String value) => _inner.headers.set(name, value),
        uri: _inner.uri,
      );
      // dart:io copies every header but four onto a redirect's next request,
      // whatever its host. A request carrying the trace therefore follows its
      // redirects HERE: each hop a request of its own, judged on its own host.
      if (carried && _inner.followRedirects) {
        _inner.followRedirects = false;
        follow = true;
      }
    } catch (_) {
      /* never break the host's request */
    }
    // close(), not openUrl(), is the point dart:io actually sends the request.
    // The address is handed over only to be compared, on the device, against
    // the calls the developer declared as waiting on purpose; it is not kept.
    _call.sent(path: _inner.uri.path, uri: _inner.uri);
    final closed = _inner.close().then<HttpClientResponse>(
      (HttpClientResponse resp) {
        _call.responded(
          resp.statusCode,
          (String name) => _firstHeader(resp.headers, name),
        );
        if (carried && _isRedirect(_inner.method, resp.statusCode, follow)) {
          if (follow) return _follow(resp);
          // Not followed: the app may still ask this response to redirect, and
          // that hop must not carry the headers either.
          return _HopResponse(resp, _prior, this);
        }
        if (_prior.isEmpty) return resp;
        return _HopResponse(resp, _prior, null);
      },
      onError: (Object e) {
        _call.failed();
        // Rethrow so the host sees the real error unchanged.
        throw e;
      },
    );
    _closed = closed;
    return closed;
  }

  /// A status dart:io would follow by itself (when [following]) or that the
  /// app may ask to follow (any 3xx that names a next address).
  static bool _isRedirect(String method, int status, bool following) {
    if (!following) {
      return status == HttpStatus.movedPermanently ||
          status == HttpStatus.found ||
          status == HttpStatus.seeOther ||
          status == HttpStatus.temporaryRedirect ||
          status == HttpStatus.permanentRedirect;
    }
    final m = method.toUpperCase();
    if (m == 'GET' || m == 'HEAD') {
      return status == HttpStatus.movedPermanently ||
          status == HttpStatus.found ||
          status == HttpStatus.seeOther ||
          status == HttpStatus.temporaryRedirect ||
          status == HttpStatus.permanentRedirect;
    }
    return m == 'POST' && status == HttpStatus.seeOther;
  }

  /// dart:io's own rule for which header a redirect's next request copies.
  static bool _copiesOnRedirect(String name, Uri from, Uri to) {
    final sameSite = to.isScheme(from.scheme) &&
        to.port == from.port &&
        (to.host == from.host || to.host.endsWith('.${from.host}'));
    if (sameSite) return true;
    const kept = <String>['authorization', 'www-authenticate', 'cookie', 'cookie2'];
    return !kept.contains(name.toLowerCase());
  }

  /// Follow one redirect the way dart:io would, with the limit dart:io keeps,
  /// after the hop's body is drained.
  Future<HttpClientResponse> _follow(HttpClientResponse resp) async {
    if (_prior.length >= (_maxTotal ?? _inner.maxRedirects)) {
      await resp.drain<void>();
      throw RedirectException('Redirect limit exceeded', _prior);
    }
    await resp.drain<void>();
    return _redirect(resp, followOn: true);
  }

  /// Open the next hop through the wrapper, so it is measured and judged on
  /// its own host: the app's headers are copied as dart:io copies them, the
  /// three trace headers never.
  Future<HttpClientResponse> _redirect(
    HttpClientResponse resp, {
    required bool followOn,
    String? method,
    Uri? url,
    bool? followLoops,
  }) async {
    final verb = method ??
        (resp.statusCode == HttpStatus.seeOther &&
                _inner.method.toUpperCase() == 'POST'
            ? 'GET'
            : _inner.method);
    var target = url;
    if (target == null) {
      final location = resp.headers.value(HttpHeaders.locationHeader);
      if (location == null) {
        throw RedirectException(
          'Server response has no Location header for redirect',
          _prior,
        );
      }
      target = Uri.parse(location);
    }
    if (followLoops != true) {
      for (final seen in _prior) {
        if (seen.location == target) {
          throw RedirectException('Redirect loop detected', _prior);
        }
      }
    }
    final from = _inner.uri;
    final resolved = from.resolveUri(target);
    final hops = <RedirectInfo>[
      ..._prior,
      _Redirect(resp.statusCode, verb, target),
    ];
    final limit = _maxTotal ?? _inner.maxRedirects;
    final next = await _client.openUrl(verb, resolved);
    // A hop dart:io follows by itself counts only its own redirects, so it is
    // given what is left of the app's limit.
    next
      ..followRedirects = followOn
      ..maxRedirects = followOn
          ? (limit - hops.length).clamp(0, limit)
          : limit;
    _inner.headers.forEach((String name, List<String> values) {
      final lower = name.toLowerCase();
      if (boosthis.OutboundCall.traceHeaderNames.contains(lower)) return;
      if (next.headers[name] != null) return;
      if (!_copiesOnRedirect(name, from, resolved)) return;
      next.headers.set(name, values);
    });
    next.headers.chunkedTransferEncoding = false;
    next.contentLength = 0;
    if (next is _BoosthisHttpClientRequest) {
      next._prior = List<RedirectInfo>.unmodifiable(hops);
      next._maxTotal = limit;
    }
    return next.close();
  }

  @override
  Future<HttpClientResponse> get done => _closed ?? _inner.done;

  // ── Verbatim forwards ──────────────────────────────────────────────────────

  @override
  bool get bufferOutput => _inner.bufferOutput;
  @override
  set bufferOutput(bool value) => _inner.bufferOutput = value;

  @override
  int get contentLength => _inner.contentLength;
  @override
  set contentLength(int value) => _inner.contentLength = value;

  @override
  Encoding get encoding => _inner.encoding;
  @override
  set encoding(Encoding value) => _inner.encoding = value;

  @override
  bool get followRedirects => _inner.followRedirects;
  @override
  set followRedirects(bool value) => _inner.followRedirects = value;

  @override
  int get maxRedirects => _inner.maxRedirects;
  @override
  set maxRedirects(int value) => _inner.maxRedirects = value;

  @override
  bool get persistentConnection => _inner.persistentConnection;
  @override
  set persistentConnection(bool value) => _inner.persistentConnection = value;

  @override
  HttpHeaders get headers => _inner.headers;

  @override
  List<Cookie> get cookies => _inner.cookies;

  @override
  HttpConnectionInfo? get connectionInfo => _inner.connectionInfo;

  @override
  String get method => _inner.method;

  @override
  Uri get uri => _inner.uri;

  @override
  void abort([Object? exception, StackTrace? stackTrace]) =>
      _inner.abort(exception, stackTrace);

  @override
  void add(List<int> data) => _inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _inner.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) => _inner.addStream(stream);

  @override
  Future<void> flush() => _inner.flush();

  @override
  void write(Object? object) => _inner.write(object);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _inner.writeln(object);
}

/// One redirect followed by the wrapper, as dart:io records one.
class _Redirect implements RedirectInfo {
  const _Redirect(this.statusCode, this.method, this.location);

  @override
  final int statusCode;
  @override
  final String method;
  @override
  final Uri location;
}

/// A response the wrapper reached by following redirects itself, or one that
/// carried the trace and that the app may still ask to redirect. Every member
/// is the response's own, but [redirects] names every hop followed, and
/// [redirect] goes the wrapper's way so the headers do not ride along.
class _HopResponse extends StreamView<List<int>> implements HttpClientResponse {
  _HopResponse(this._inner, this._prior, this._from) : super(_inner);

  final HttpClientResponse _inner;
  final List<RedirectInfo> _prior;
  final _BoosthisHttpClientRequest? _from;

  @override
  List<RedirectInfo> get redirects =>
      <RedirectInfo>[..._prior, ..._inner.redirects];

  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) {
    final from = _from;
    if (from == null) return _inner.redirect(method, url, followLoops);
    return from._redirect(
      _inner,
      followOn: false,
      method: method,
      url: url,
      followLoops: followLoops,
    );
  }

  @override
  X509Certificate? get certificate => _inner.certificate;
  @override
  HttpClientResponseCompressionState get compressionState =>
      _inner.compressionState;
  @override
  HttpConnectionInfo? get connectionInfo => _inner.connectionInfo;
  @override
  int get contentLength => _inner.contentLength;
  @override
  List<Cookie> get cookies => _inner.cookies;
  @override
  Future<Socket> detachSocket() => _inner.detachSocket();
  @override
  HttpHeaders get headers => _inner.headers;
  @override
  bool get isRedirect => _inner.isRedirect;
  @override
  bool get persistentConnection => _inner.persistentConnection;
  @override
  String get reasonPhrase => _inner.reasonPhrase;
  @override
  int get statusCode => _inner.statusCode;
}
