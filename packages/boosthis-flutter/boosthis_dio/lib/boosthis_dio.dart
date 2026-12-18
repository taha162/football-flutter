/// Boosthis for Dio — OPTIONAL add-on for apps that already use Dio.
///
/// One line, on each Dio instance the app makes, added after the app's own
/// interceptors:
///
///     dio.interceptors.add(BoosthisDioInterceptor());
///
/// Every call that instance makes then feeds the same readings the Flutter
/// adapter's chained `BoosthisHttpOverrides` feed, with the same limits:
/// network timing and outcome, an outbound span with its status, the AI-call
/// readings (classified by host, declared AI endpoints included) and the cache
/// and request-error readings. It works on every Dio adapter — the default IO
/// adapter and the native ones alike — because it watches Dio itself, not the
/// socket underneath.
///
/// ONE COUNT PER CALL. Both adapters report through the pure package's one
/// outbound seam (`OutboundCall`). When the chained overrides are installed
/// too and a call goes out through Dio's default IO adapter, the overrides
/// measure it and this interceptor stands down for that call; a call the
/// overrides never see (a native adapter, or the app's own `HttpOverrides`
/// pushing the kit's aside) is measured here. Each call is counted exactly
/// once either way.
///
/// WHEN THE CLOCK STOPS. The call ends when Dio hands the interceptor its
/// response or its error. For `ResponseType.stream` that is when the status
/// line and headers arrive, never at the end of the streamed body. For the
/// default buffered response types it is when Dio has read the body, as Dio
/// gives an interceptor nothing earlier. A cancelled call ends as a stalled,
/// failed call, exactly as a request the overrides see abandoned.
///
/// PASSING THE TRACE ON. The three Boosthis trace headers go only to a host
/// the app names, and to this project's own servers, known by code from the
/// kit's check-in:
///
///     dio.interceptors.add(BoosthisDioInterceptor(propagateTo: ['api.example.com']));
///
/// A request that already carries any of the three is left exactly as the app
/// wrote it. Dio, and the client under it, copies a request's headers onto a
/// redirect's next hop whatever its host, and an interceptor cannot stop that.
/// So this interceptor writes the headers only on a call made with
/// `followRedirects: false`. With Dio's default the chained overrides write
/// them instead (Dio's IO adapter, the overrides installed), following each
/// redirect themselves so the headers never reach another host; on a native
/// adapter such a call is measured, and nothing is passed on.
///
/// PRIVACY: only the host is used (in process, to classify AI calls and to
/// decide where the trace may go); the path is read in process only to
/// recognise an inference-shaped POST. The URL path, query, headers and body
/// are never put in a payload. The only change to a request is the same three
/// Boosthis trace headers the overrides add, and nothing ever waits on the
/// kit: every hook hands the request, response or error straight on, and a
/// failure in here can never break the app's request.
///
/// ON THE WEB the kit stands down, and so does this interceptor: every
/// request, response and error is handed straight on with nothing measured
/// and no header added (a new header on a browser request can change how a
/// cross-origin call is checked).
///
/// Supported Dio: 5.2.0 and every later 5.x release.
library;

import 'package:boosthis/boosthis.dart' as boosthis;
import 'package:dio/dio.dart';

/// True when compiled for a browser — the same test Flutter's `kIsWeb` makes
/// (older SDKs set `dart.library.js_util`, newer ones `dart.library.js_interop`).
/// This add-on has no Flutter dependency, so it cannot import `kIsWeb` itself.
const bool _onWeb = bool.fromEnvironment('dart.library.js_util') ||
    bool.fromEnvironment('dart.library.js_interop');

/// The Boosthis Dio interceptor. Add it LAST, after the app's own
/// interceptors. The one-count check reads the trace header this interceptor
/// adds: an interceptor running after it that removed that header would make
/// a call the overrides also measure count twice, and one that swapped in a
/// copy of the request would hide the call from this interceptor.
class BoosthisDioInterceptor extends Interceptor {
  /// Creates the interceptor. It holds no state of its own, so one instance
  /// may be shared by several Dio instances.
  ///
  /// [propagateTo] names the hosts (bare, or a leading-dot suffix) that may
  /// see the trace headers; `['off']` sends them nowhere. [ownServers]
  /// `false` stops them reaching this project's own servers by code. Both are
  /// the kit's one setting, shared with `BoosthisHttpOverrides.install`: the
  /// last one stated wins, and leaving both out changes nothing.
  BoosthisDioInterceptor({List<String>? propagateTo, bool? ownServers}) {
    if (propagateTo != null || ownServers != null) {
      try {
        boosthis.TracePropagation.configure(
          propagateTo: propagateTo,
          ownServers: ownServers,
        );
      } catch (_) {
        /* a setting the kit cannot read must never break the app */
      }
    }
    if (!_gateWired) {
      _gateWired = true;
      boosthis.KillSwitch.subscribe(() {
        if (!boosthis.KillSwitch.isActive()) {
          _calls = Expando<boosthis.OutboundCall>('boosthis_dio');
        }
      });
    }
  }
  static bool _gateWired = false;

  // One call per request, keyed on Dio's own request object. Nothing is
  // written into the request (not even its `extra` map), so the request the
  // app built is the request that leaves, plus the three trace headers.
  static Expando<boosthis.OutboundCall> _calls =
      Expando<boosthis.OutboundCall>('boosthis_dio');

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (!boosthis.KillSwitch.isActive()) {
      handler.next(options);
      return;
    }
    try {
      // Nothing begun on the web, so the response and error hooks find no
      // call and hand everything on untouched too.
      if (!_onWeb) _begin(options);
    } catch (_) {
      /* a failure in here must never break the app's request */
    }
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    if (!boosthis.KillSwitch.isActive()) {
      _calls[response.requestOptions] = null;
      handler.next(response);
      return;
    }
    try {
      _take(
        response.requestOptions,
      )?.responded(response.statusCode, _replyReader(response.headers));
    } catch (_) {
      /* sampling must never break the app's response */
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (!boosthis.KillSwitch.isActive()) {
      _calls[err.requestOptions] = null;
      handler.next(err);
      return;
    }
    try {
      final call = _take(err.requestOptions);
      final response = err.response;
      if (call != null) {
        if (response != null && response.statusCode != null) {
          // A reply arrived and Dio judged its status an error: the call was
          // answered, exactly as the overrides see a 4xx or 5xx.
          call.responded(response.statusCode, _replyReader(response.headers));
        } else {
          // No reply: a connection error, a timeout, a cancel.
          call.failed();
        }
      }
    } catch (_) {
      /* sampling must never break the app's error handling */
    }
    handler.next(err);
  }

  static void _begin(RequestOptions options) {
    final uri = options.uri;
    final call = boosthis.OutboundCall.begin(
      method: options.method,
      host: uri.host,
      yieldsToHttpClient: true,
    );
    final headers = options.headers;
    call.attachTraceHeaders(
      read: (String name) => _requestHeader(headers, name),
      remove: (String name) {
        final lower = name.toLowerCase();
        headers.removeWhere((String key, dynamic _) => key.toLowerCase() == lower);
      },
      set: (String name, String value) => headers[name] = value,
      uri: uri,
      // A followed redirect would carry the headers to its next host, and
      // nothing up here can stop it: written only where Dio will not follow.
      mayWrite: !options.followRedirects,
    );
    // The address is handed over only to be compared, on the device, against
    // the calls the developer declared as waiting on purpose; it is not kept.
    call.sent(path: uri.path, uri: uri);
    _calls[options] = call;
  }

  static boosthis.OutboundCall? _take(RequestOptions options) {
    final call = _calls[options];
    if (call != null) _calls[options] = null;
    return call;
  }

  /// The first value of a request header, matched without regard to case.
  /// Dio lets an app store a header as a string or as a list of values.
  static String? _requestHeader(Map<String, dynamic> headers, String name) {
    final lower = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() != lower) continue;
      final value = entry.value;
      if (value is String) return value;
      if (value is Iterable) {
        for (final item in value) {
          if (item != null) return item.toString();
        }
        return null;
      }
      return value?.toString();
    }
    return null;
  }

  /// Reads the first value of a reply header. Dio's own single-value lookup
  /// throws when a header repeats, so the value list is read instead.
  static String? Function(String name) _replyReader(Headers headers) {
    return (String name) {
      final values = headers[name];
      return values == null || values.isEmpty ? null : values.first;
    };
  }
}
