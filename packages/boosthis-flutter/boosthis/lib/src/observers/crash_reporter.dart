/// Boosthis: privacy-safe crash reporter (Flutter). MONITOR-ONLY.
///
/// Captures REAL uncaught crashes from the host app and turns each one into a
/// tiny, scrubbed fingerprint safe to send off-device. This is NOT a perf
/// checklist rule — it is a separate always-on channel (for registered apps).
/// Nothing here runs as an import side-effect.
///
/// MONITOR-ONLY / NEVER SUPPRESSES: this module only RECORDS. The adapter/
/// integration group chains `FlutterError.onError` / `PlatformDispatcher.onError`
/// and, for every crash, calls [capture] to record it and then ALWAYS delegates
/// to the host's PREVIOUS handler — the kit can never swallow a host crash or
/// clobber host behaviour. Sources are tagged `uncaught` (guarded zone) and
/// `unhandledRejection` (PlatformDispatcher); an escape the guarded zone
/// recorded and handed on is not recorded again when the root zone passes it
/// to PlatformDispatcher. Framework and render errors are non-fatal and are
/// never kept as crashes.
///
/// PRIVACY: the DEFAULT payload carries only the error type, a hashed
/// signature, a redacted top frame, and a bucketed count — never source,
/// values, or PII. OPT-IN detailed mode additionally carries a PII-scrubbed
/// first message line (`summary`) and sanitized stack `frames` (function + file
/// BASENAME + line/col). Anything that trips the PII guard is dropped
/// individually. Field names deliberately avoid the PII denylist.
///
/// READABLE RELEASE FRAMES: a Flutter release built with `--obfuscate
/// --split-debug-info` prints no file, no line and no function — just
/// addresses, under a `build_id:` header. The symbol file that could name them
/// is keyed on that ELF build id plus each frame's DSO-relative `virt`
/// address, so those two now ride the frame. The absolute (`abs`) address does
/// NOT: it says where ASLR put the binary on one launch and nothing about the
/// build. Both halves or neither, so an address from a build we have no
/// symbols for stays honestly unresolved.
///
/// Crash-safety: every entry point is wrapped so a bug in the reporter can
/// never crash the host. Pending crashes are persisted to state storage so a
/// FATAL crash is still reported on the next launch.
library;

import '../core/runtime_flags.dart' show RuntimeFlags;
import '../core/kill_switch.dart';
import '../core/safe.dart' show Safe;
import '../core/store.dart' show Store;
import 'crash_delivery.dart';
import '../meters/meter_axes.dart' show linearScore, ratingFor;
import '../integration/span_scope.dart' show SpanScope;
import 'pii.dart' show checkNoPii;

const String _storageKey = crashPendingKey;

/// Bound the in-memory + persisted crash set (distinct SIGNATURES).
const int kMaxCrashes = 200;

/// Server caps a batch at 50 reports.
const int kMaxBatch = 50;

/// Server caps a single signature's occurrences at 100000.
const int kMaxOccurrences = 100000;

/// Server caps detailed frames at 20.
const int kMaxFrames = 20;

/// The three crash kinds (wire strings).
const String crashKindUncaught = 'uncaught';
const String crashKindUnhandledRejection = 'unhandledRejection';
const String crashKindRender = 'render';

const Set<String> _validKinds = <String>{
  crashKindUncaught,
  crashKindUnhandledRejection,
  crashKindRender,
};

/// Network submitter wired by the telemetry client (→ transmit). Returns the
/// whether the server accepted a sealed batch. Registered on enableTelemetry,
/// cleared on forget().
typedef CrashSubmitter =
    SealedCrashSubmitter;

bool _active = false;
bool _detailedMode = false;
bool _restoredOnce = false;

/// Register the crash auto-submitter. Pass null to clear (on opt-out).
void setCrashSubmitter(CrashSubmitter? submitter) {
  CrashDelivery.submitter = submitter;
}

// ── Redaction helpers ──────────────────────────────────────────────

/// Cheap stable djb2 hash. Input is already redacted/non-reversible; the
/// output GROUPS identical crash classes and carries no recoverable data.
String _hash(String input) {
  var h = 5381;
  for (var i = 0; i < input.length; i++) {
    h = ((h * 33) ^ input.codeUnitAt(i)) & 0xFFFFFFFF;
  }
  return (h & 0xFFFFFFFF).toRadixString(36);
}

/// Keep only identifier characters so an error NAME can never carry an
/// email/path/URL/value. Collapses to "Error" if empty.
String _sanitizeErrorName(String name) {
  var cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9_$]'), '');
  if (cleaned.length > 80) cleaned = cleaned.substring(0, 80);
  return cleaned.isNotEmpty ? cleaned : 'Error';
}

/// Reduce a file path/URL to its bare basename, dropping directories, URL
/// scheme/host, query strings, and fragments.
String _fileBasename(String raw) {
  var s = raw;
  final q = s.indexOf(RegExp(r'[?#]'));
  if (q >= 0) s = s.substring(0, q);
  final segs = s.split(RegExp(r'[\\/]'));
  s = segs.isNotEmpty ? segs[segs.length - 1] : '';
  s = s.trim();
  if (s.length > 120) s = s.substring(0, 120);
  return s.isNotEmpty ? s : '<unknown>';
}

class _RawFrame {
  final String func;
  final String file;
  final int? line;
  final int? column;

  /// Obfuscated (AOT) Dart frames only: the ELF GNU build id of the binary the
  /// frame was in, and the frame's DSO-relative address. Together these are
  /// what a `--split-debug-info` symbol file is keyed on; a file and a line are
  /// not, which is why an obfuscated release stack has never been readable.
  final String? buildId;
  final int? offset;
  _RawFrame(
    this.func,
    this.file,
    this.line,
    this.column, {
    this.buildId,
    this.offset,
    this.pkg,
  });

  /// Which code the frame is in, read off its location BEFORE the location is
  /// cut to a basename: a package name, `dart:` for the SDK, `file:` for a
  /// file outside any package cache or SDK. Never sent — it only decides
  /// whether the frame is the app's own.
  final String? pkg;
}

/// The first frame in the app's own code, when the top frame is not.
/// The packages that count as the app's are worked out on the device
/// ([setCrashAppContext]) and never leave it; only the frame does, in the same
/// redacted shape as the top frame.
_RawFrame? _firstAppFrame(List<_RawFrame> frames) {
  if (frames.isEmpty || _isAppFrame(frames.first)) return null;
  for (final f in frames.skip(1)) {
    if (_isAppFrame(f)) return f;
  }
  return null;
}

bool _isAppFrame(_RawFrame f) {
  final pkg = f.pkg;
  if (pkg == null || pkg == 'dart:') return false;
  if (pkg == 'file:') return _appPackages.isNotEmpty;
  return _appPackages.contains(pkg);
}

String? _packageOf(String loc) {
  final m = RegExp(r'^package:([A-Za-z0-9_]+)/').firstMatch(loc);
  if (m != null) return m.group(1);
  if (loc.startsWith('dart:')) return 'dart:';
  if (loc.startsWith('file:')) {
    return RegExp(r'/(\.pub-cache|flutter/packages|flutter/bin/cache)/')
            .hasMatch(loc)
        ? null
        : 'file:';
  }
  return null;
}

// ── What the device knows about the app (never sent) ─────────────────────────

Set<String> _appPackages = const <String>{};
bool _debugBuild = false;

/// Packages that are never the app's own, whatever a caller declares.
const Set<String> _neverAppPackages = {
  'flutter',
  'boosthis',
  'boosthis_flutter',
  'boosthis_dio',
};

/// Tell the reporter which packages are the app's and whether this is a
/// debug build. Called by the adapter at start. The package list stays on the
/// device: it only decides which frame is labelled as the app's.
void setCrashAppContext({
  Iterable<String> appPackages = const <String>[],
  bool debugBuild = false,
}) {
  final keep = <String>{};
  for (final p in appPackages) {
    if (RegExp(r'^[A-Za-z0-9_]{1,64}$').hasMatch(p) &&
        !_neverAppPackages.contains(p)) {
      keep.add(p);
    }
  }
  _appPackages = keep;
  _debugBuild = debugBuild;
}

/// The library a Flutter framework error was caught by, as a closed word. A
/// library string this list does not know becomes `other`: it is never sent
/// as written.
const Map<String, String> kCaughtByWords = {
  'widgets library': 'widgets',
  'rendering library': 'rendering',
  'scheduler library': 'scheduler',
  'gesture library': 'gestures',
  'gestures library': 'gestures',
  'services library': 'services',
  'painting library': 'painting',
  'image resource service': 'image-resource-service',
  'foundation library': 'foundation',
  'animation library': 'animation',
  'material library': 'material',
  'cupertino library': 'cupertino',
  'semantics library': 'semantics',
  'Flutter framework': 'framework',
};

String caughtByWord(String? library) {
  if (library == null || library.trim().isEmpty) return 'other';
  return kCaughtByWords[library.trim()] ?? 'other';
}

final RegExp _widgetSiteShape = RegExp(r'^[A-Za-z0-9_.\-]{1,100}\.dart:\d{1,6}$');

/// Framework errors seen by FlutterError.onError, kept briefly so that the
/// same error object reaching a crash handler afterwards (a host that hands
/// framework errors on to its zone or to PlatformDispatcher) carries where
/// Flutter caught it. Matched by identity, at most 8, for 30 seconds.
final List<(Object, String, String?, int)> _frameworkSeen = [];

/// Remember one framework error. [widgetSite] is `file.dart:line` of the
/// widget Flutter names as the cause (debug and profile builds only); any
/// other shape is dropped.
void noteFrameworkError(Object? exception, {String? library, String? widgetSite}) {
  if (!KillSwitch.isActive()) return;
  if (exception == null) return;
  final site = widgetSite != null && _widgetSiteShape.hasMatch(widgetSite)
      ? widgetSite
      : null;
  final now = DateTime.now().millisecondsSinceEpoch;
  _frameworkSeen.removeWhere((e) => now - e.$4 > 30000 || identical(e.$1, exception));
  _frameworkSeen.add((exception, caughtByWord(library), site, now));
  if (_frameworkSeen.length > 8) _frameworkSeen.removeAt(0);
}

/// One escape, two handlers. The kit's guarded zone records an escaped error
/// and then hands the SAME object, unchanged, to its parent zone (monitor
/// only: never swallowed). In a Flutter app that parent is the root zone, and
/// the engine passes every root-zone error on to PlatformDispatcher.onError,
/// which the adapter also records. Without this one escape was counted twice,
/// once `uncaught` and once `unhandledRejection`, and where no frame names it
/// (a framework error with no stack) each arrival even landed in a crash row
/// of its own. Each hand-over leaves one token naming the identical object; the
/// platform handler spends a matching token instead of recording again. A
/// token is spent once and goes stale after 5 seconds, so a host zone that
/// never forwards to the root cannot make a later, separate escape of the same
/// object disappear. At most 16 are held.
final List<(Object, int)> _handedToParent = [];

/// The kit's zone has recorded [error] and is about to hand it to its parent.
void noteHandedToParentZone(Object error) {
  if (!KillSwitch.isActive()) return;
  final now = DateTime.now().millisecondsSinceEpoch;
  _handedToParent.removeWhere((e) => now - e.$2 > 5000);
  _handedToParent.add((error, now));
  if (_handedToParent.length > 16) _handedToParent.removeAt(0);
}

/// True when [error] is an object the kit's zone already recorded and handed
/// on; that one hand-over is spent, so the platform handler records nothing.
bool spendZoneHandOver(Object error) {
  final now = DateTime.now().millisecondsSinceEpoch;
  _handedToParent.removeWhere((e) => now - e.$2 > 5000);
  final i = _handedToParent.indexWhere((e) => identical(e.$1, error));
  if (i < 0) return false;
  _handedToParent.removeAt(i);
  return true;
}

(String, String?)? _frameworkFacts(Object? error) {
  if (error == null) return null;
  final now = DateTime.now().millisecondsSinceEpoch;
  for (final e in _frameworkSeen) {
    if (identical(e.$1, error) && now - e.$4 <= 30000) return (e.$2, e.$3);
  }
  return null;
}

int? _clampInt(String s) {
  final n = int.tryParse(s);
  if (n == null || n < 0) return null;
  return n > 100000000 ? 100000000 : n;
}

/// The server's ceiling for a frame offset (`crashFrameOffsetMax`). Bigger than
/// the line/column clamp because this is an address inside a binary, not a
/// position in a file.
const int _kMaxFrameOffset = 4294967295;

/// Parse a hex address. Out of range is null rather than clamped: a wrong
/// offset resolves to a confidently wrong symbol, which is worse than no
/// symbol at all.
int? _parseHexOffset(String? raw) {
  if (raw == null || raw.isEmpty || raw.length > 16) return null;
  final n = int.tryParse(raw, radix: 16);
  if (n == null || n < 0 || n > _kMaxFrameOffset) return null;
  return n;
}

/// Parse a Dart / JS stack into frames. Handles Dart's
/// ("#0  Foo.bar (package:app/x.dart:12:3)") and the V8/JSC formats a
/// cross-platform host may emit. Paths reduce to basenames here so no absolute
/// path/URL survives parsing.
List<_RawFrame> parseStack(String? stack) {
  if (stack == null || stack.isEmpty) return <_RawFrame>[];
  final frames = <_RawFrame>[];
  // An obfuscated AOT stack states the binary's build id ONCE, in a header
  // above the frames, and then prints addresses. Every frame below it belongs
  // to that build, so the id is picked up here and attached to each one.
  String? buildId;
  for (final lineRaw in stack.split('\n')) {
    final line = lineRaw.trim();
    if (line.isEmpty) continue;

    // "build_id: '2f7d…'" — the ELF GNU build id, and the ONLY thing that says
    // which build the addresses below belong to.
    final idHeader = RegExp(
      r"^build_id:\s*'?([0-9a-fA-F]{4,64})'?",
    ).firstMatch(line);
    if (idHeader != null) {
      buildId = idHeader.group(1)!.toLowerCase();
      continue;
    }

    // Obfuscated frame: "#00 abs 7f0f8ecad3af virt 00000000000ad3af Sym+0x1f".
    // `abs` is where ASLR happened to put it on THIS launch and never leaves
    // the device; `virt` is the DSO-relative address a split-debug-info file
    // is keyed on, so that is what travels.
    final aot = RegExp(
      r'^#\d+\s+abs\s+([0-9a-fA-F]+)(?:\s+virt\s+([0-9a-fA-F]+))?'
      r'(?:\s+(\S+))?\s*$',
    ).firstMatch(line);
    if (aot != null) {
      final off = _parseHexOffset(aot.group(2));
      // Only a frame that has BOTH halves of the key can be looked up, so
      // either both travel or neither does. Half a key is an invitation to
      // match it against the wrong build.
      final keyed = off != null && buildId != null;
      var sym = (aot.group(3) ?? '').split('+').first;
      sym = sym.replaceAll(RegExp(r'[^A-Za-z0-9_$.<>]'), '');
      if (sym.length > 120) sym = sym.substring(0, 120);
      frames.add(
        _RawFrame(
          sym.isNotEmpty ? sym : '<anonymous>',
          '<unknown>',
          null,
          null,
          // One without them stays an unresolved frame, which is the truth.
          buildId: keyed ? buildId : null,
          offset: keyed ? off : null,
        ),
      );
      if (frames.length >= kMaxFrames) break;
      continue;
    }

    var func = '<anonymous>';
    var loc = '';
    // Dart: "#12  Foo.bar (file:line:col)"
    final dart = RegExp(r'^#\d+\s+(.*?)\s+\((.*)\)$').firstMatch(line);
    final v8 = RegExp(r'^at\s+(.*?)\s+\((.*)\)$').firstMatch(line);
    if (dart != null) {
      func = dart.group(1) ?? '<anonymous>';
      loc = dart.group(2) ?? '';
    } else if (v8 != null) {
      func = v8.group(1) ?? '<anonymous>';
      loc = v8.group(2) ?? '';
    } else {
      final v8NoFn = RegExp(r'^at\s+(.*)$').firstMatch(line);
      final jsc = RegExp(r'^(.*?)@(.*)$').firstMatch(line);
      if (v8NoFn != null) {
        loc = v8NoFn.group(1) ?? '';
      } else if (jsc != null) {
        final g1 = jsc.group(1);
        func = (g1 != null && g1.isNotEmpty) ? g1 : '<anonymous>';
        loc = jsc.group(2) ?? '';
      } else {
        continue;
      }
    }
    var file = loc;
    int? lineNo;
    int? colNo;
    final m =
        RegExp(r'^(.*):(\d+):(\d+)$').firstMatch(loc) ??
        RegExp(r'^(.*):(\d+)$').firstMatch(loc);
    if (m != null) {
      file = m.group(1) ?? loc;
      lineNo = _clampInt(m.group(2)!);
      colNo = m.groupCount >= 3 && m.group(3) != null
          ? _clampInt(m.group(3)!)
          : null;
    }
    func = func.replaceAll(RegExp(r'[^A-Za-z0-9_$.<>\s]'), '').trim();
    if (func.length > 120) func = func.substring(0, 120);
    if (func.isEmpty) func = '<anonymous>';
    frames.add(
      _RawFrame(func, _fileBasename(file), lineNo, colNo, pkg: _packageOf(file)),
    );
    if (frames.length >= kMaxFrames) break;
  }
  return frames;
}

String _formatRedactedFrame(_RawFrame? top) {
  if (top == null) return '<unknown>';
  final lineSuffix = top.line != null ? ':${top.line}' : '';
  var s = '${top.func} (${top.file}$lineSuffix)';
  if (s.length > 160) s = s.substring(0, 160);
  return s;
}

/// Any `scheme://` address: an HTTP client's error message can name the
/// request's full URL (path, query and all), and the PII guard alone does not
/// look for one.
final RegExp _urlInSummary = RegExp(r'[A-Za-z][A-Za-z0-9+.\-]*://');

/// First line of the message, scrubbed: dropped entirely if it trips the PII
/// guard or names a URL. Returns null when there is nothing safe to keep.
String? _sanitizeSummary(String message) {
  var first = message.split(RegExp(r'\r?\n')).first.trim();
  if (first.isEmpty) return null;
  // Judged on the whole first line, before the length cap, so a cap that cuts
  // through an address can never leave half of one behind.
  if (_urlInSummary.hasMatch(first)) return null;
  if (first.length > 300) first = first.substring(0, 300);
  if (checkNoPii(first) != null) return null;
  return first;
}

class _RedactedCrash {
  final String signature;
  final String errorName;
  final String kind;
  final String redactedFrame;
  final String? summary;
  final List<Map<String, Object?>>? frames;

  /// The crash's origin facts, each one absent when it does not apply:
  /// `stackMissing`, `appFrame`, `caughtBy`, `widgetSite`, `debugBuild`.
  final Map<String, Object?> origin;
  _RedactedCrash(
    this.signature,
    this.errorName,
    this.kind,
    this.redactedFrame,
    this.summary,
    this.frames, [
    this.origin = const <String, Object?>{},
  ]);
}

/// Turn a raw throw into the closed, PII-safe crash shape. Detailed fields are
/// added only when [_detailedMode] is on and they pass the PII guard.
_RedactedCrash _redactError(Object? error, String? stack, String rawKind) {
  // The wire vocabulary is CLOSED: the server refuses a whole batch whose kind
  // is not one of the three. A caller naming its own source ("flutter", "zone")
  // must never be able to make a report unsendable, so an unknown kind becomes
  // `uncaught` here — at capture, where the persisted copy is written too.
  final kind = _validKinds.contains(rawKind) ? rawKind : crashKindUncaught;
  // The REAL type of what was thrown — an Exception, a framework error or a
  // thrown String is named as itself, never folded into "Error". A type name
  // is code-defined; one the privacy screen refuses is sent as "Error".
  final rawName = error == null ? 'Error' : error.runtimeType.toString();
  final message = error?.toString() ?? '';
  var errorName = _sanitizeErrorName(rawName);
  if (checkNoPii(<String, Object?>{'errorName': errorName}) != null) {
    errorName = 'Error';
  }
  final frames = parseStack(stack);
  final top = frames.isNotEmpty ? frames.first : null;
  final redactedFrame = _formatRedactedFrame(top);
  final origin = <String, Object?>{};
  // "No stack came with this error" is a different fact from "a stack came
  // and no frame in it could be read": both used to read "<unknown>".
  if (stack == null || stack.trim().isEmpty) origin['stackMissing'] = true;
  final app = _firstAppFrame(frames);
  final appFrame = app == null ? null : _formatRedactedFrame(app);
  if (appFrame != null) origin['appFrame'] = appFrame;
  final fw = _frameworkFacts(error);
  if (fw != null) {
    origin['caughtBy'] = fw.$1;
    if (fw.$2 != null) origin['widgetSite'] = fw.$2;
  }
  if (_debugBuild) origin['debugBuild'] = true;
  if (checkNoPii(origin) != null) {
    origin.removeWhere((k, v) => v is String && checkNoPii({k: v}) != null);
  }
  // Signature basis must never contain user values. A redacted top frame is
  // code-defined + safe; with NO frame we fall back to code-defined tokens
  // only — never the raw message, which could carry a value. The app's own
  // frame and, with no frame, where Flutter caught the error and the widget's
  // FILE split what used to fold together. Lines are left out of both, so an
  // edit that only moves a line keeps the crash's group.
  var basis = top != null ? redactedFrame : '$errorName|$kind|<no-frame>';
  if (app != null) basis = '$basis|app:${app.func}@${app.file}';
  if (top == null && origin['stackMissing'] == true) basis = '$basis|no-stack';
  if (top == null && origin['caughtBy'] != null) {
    final w = origin['widgetSite'] as String?;
    basis = '$basis|by:${origin['caughtBy']}|w:${w?.split(':').first ?? ''}';
  }
  var signature = '$errorName:${_hash(basis)}';
  if (signature.length > 120) signature = signature.substring(0, 120);
  String? summary;
  List<Map<String, Object?>>? outFrames;
  if (_detailedMode) {
    summary = _sanitizeSummary(message);
    final safeFrames = <Map<String, Object?>>[];
    for (final f in frames.take(kMaxFrames)) {
      final fr = <String, Object?>{'func': f.func, 'file': f.file};
      if (f.line != null) fr['line'] = f.line;
      if (f.column != null) fr['column'] = f.column;
      // The split-debug-info key. Both halves or neither — a build id with no
      // offset points at a symbol file and says nothing to look up in it.
      if (f.buildId != null && f.offset != null) {
        fr['buildId'] = f.buildId;
        fr['offset'] = f.offset;
      }
      if (checkNoPii(fr) != null) continue;
      safeFrames.add(fr);
    }
    if (safeFrames.isNotEmpty) outFrames = safeFrames;
  }
  return _RedactedCrash(
    signature,
    errorName,
    kind,
    redactedFrame,
    summary,
    outFrames,
    origin,
  );
}

// ── Capture + flush ────────────────────────────────────────────────

/// Record one crash. Never throws. No-op until [installCrashReporter] has run.
/// MONITOR-ONLY: this records; the caller (adapter) ALWAYS delegates to the
/// host's previous handler afterwards.
void capture(Object? error, StackTrace? stack, String kind) {
  if (!KillSwitch.isActive()) return;
  Safe.fire(() {
    if (!_active || RuntimeFlags.disabled || kind == crashKindRender) return;
    final r = _redactError(error, stack?.toString(), kind);
    final at = SpanScope.currentAction();
    CrashDelivery.capture({
      ..._entryFromRedacted(r),
      if (at != null) 'traceId': at.traceId,
      if (at != null) 'spanId': at.spanId,
    });
  });
}

/// Public entry for the kit's own error boundary render throws (SDK-internal).
void reportRenderError(Object? error, StackTrace? stack) {
  capture(error, stack, crashKindRender);
}

void _scheduleFlush() {
  // Fire-and-forget; never blocks the host / UI isolate.
  Safe.fire(() {
    _flush();
  });
}

/// Flush out of band with a capture. The lifecycle calls this once the
/// submitter is registered, so crashes parked by a previous fatal session
/// leave on this launch instead of waiting for the next crash. Never throws.
void flushCrashes() {
  Safe.fireAsync(CrashDelivery.offer);
}

List<Map<String, Object?>> buildBatch() {
  return CrashDelivery.pending().take(kMaxBatch).map((row) =>
      <String, Object?>{for (final e in row.entries)
        if (e.key != 'firstAt') e.key: e.value}).toList();
}

/// Flush pending crashes through the registered submitter. Always-on for
/// registered apps (only BOOSTHIS_DISABLED / forget() / a missing submitter
/// stop it). Never throws.
Future<void> _flush() async {
  await CrashDelivery.offer();
}

// ── Persistence ─────────────────────────────────────────────────────

/// Restore any crashes persisted from a previous (possibly fatal) session.
/// Synchronous — the store holds the structured list directly. Idempotent;
/// never throws.
void restore() {
  if (_restoredOnce) return;
  _restoredOnce = true;
  Safe.fire(CrashDelivery.launch);
}

// ── Install / uninstall ─────────────────────────────────────────────

/// Activate the reporter even before registration/activation. Idempotent:
/// calling again only updates `detailed`. Opens the durable history and offers
/// carried crashes before the next crash pipeline upload. Never throws.
void installCrashReporter({required bool detailed}) {
  if (!KillSwitch.isActive()) return;
  Safe.fire(() {
    _detailedMode = detailed;
    if (_active) return;
    _active = true;
    // Restore any crashes persisted from a previous (possibly fatal) session
    // and flush them now that a submitter is registered.
    Safe.fire(() {
      restore();
      _scheduleFlush();
    });
  });
}

/// Tear down the reporter and clear all pending crash state, including the
/// persisted store. Called by telemetry.forget(). Never throws. The adapter is
/// responsible for restoring the host's previous handlers.
void uninstallCrashReporter() {
  _active = false;
  _detailedMode = false;
  _restoredOnce = false;
  Safe.fire(CrashDelivery.forget);
}

// ── crashFree axis inputs ───────────────────────────────────────────

/// Crashes in the durable trailing 24-hour history.
int crashCount() => CrashDelivery.reading()['crashes'] ?? 0;

/// Minutes observed across launches in the trailing 24 hours.
/// 0 before install / after forget. Never throws.
int crashWindowMin() {
  return CrashDelivery.reading()['windowMin'] ?? 0;
}

/// Observe at least this many minutes before claiming crash-free (a crash
/// surfaces immediately regardless).
const int kCrashFreeMinWindowMin = 5;

/// Crash-rate bands: crashes per hour. 0/hr -> 100 - 3/hr -> 0.
const int kCrashFreeRateGood = 0;
const int kCrashFreeRatePoor = 3;

/// The Crash Free axis - how stable this app is for real users - derived
/// purely from the crash hook the kit ALREADY installs, via durable history. No new
/// collection. Scored on the observed crash RATE (crashes per hour) against
/// the cross-runtime band good 0 / poor 3, matching the React Native kit
/// byte-for-byte.
///
/// Warm-up gate: null (OMITTED / warming) while there have been ZERO crashes
/// AND fewer than [kCrashFreeMinWindowMin] minutes observed - but a crash
/// surfaces IMMEDIATELY, even during warm-up, so a real crash is never hidden
/// behind the window. Numbers-only wire ({score, rating, crashes, windowMin});
/// the server rebuilds any caption. Additive + display-only: never feeds the
/// TTFF/TTI/FID speed composite. Pure read - never throws.
Map<String, Object?>? readCrashFree() {
  try {
    final rawCrashes = crashCount();
    final rawWindow = crashWindowMin();
    final crashes = rawCrashes < 0 ? 0 : rawCrashes;
    final windowMin = rawWindow < 0 ? 0 : rawWindow;
    // No crash yet and too little time observed -> warming.
    if (crashes == 0 && windowMin < kCrashFreeMinWindowMin) return null;
    // Floor the window at one minute so a crash in the first seconds cannot
    // divide by ~0 into a nonsense rate.
    const minHours = 1 / 60;
    final rawHours = windowMin / 60;
    final hours = rawHours < minHours ? minHours : rawHours;
    final perHour = crashes / hours;
    final score = linearScore(perHour, kCrashFreeRateGood, kCrashFreeRatePoor);
    return <String, Object?>{
      'score': score,
      'rating': ratingFor(score),
      'crashes': crashes,
      'windowMin': windowMin,
      if ((CrashDelivery.reading()['runsInWindow'] ?? 0) > 1)
        'runsInWindow': CrashDelivery.reading()['runsInWindow'],
      if (CrashDelivery.reading()['runsAtLeast'] == 1) 'runsAtLeast': true,
    };
  } catch (_) {
    return null;
  }
}

/// Test/debug helpers.
class CrashInternals {
  static String get storageKey => _storageKey;
  static bool isActive() => _active;
  static bool isDetailed() => _detailedMode;
  static int pendingSize() => CrashDelivery.pending().length;
  static List<Map<String, Object?>> getPending() =>
      CrashDelivery.pending();

  static Map<String, Object?> redactErrorForTests(
    Object? error,
    String? stack,
    String kind,
  ) => _entryFromRedacted(_redactError(error, stack, kind));

  static List<Map<String, Object?>> buildBatchForTests() => buildBatch();

  static void setCrashCountForTests(int n) {
    final h = Store.get(crashHistoryKey, <String, Object?>{}) as Map;
    Store.set(crashHistoryKey, {...h, 'crashes': [
      if (n > 0) {'at': DateTime.now().millisecondsSinceEpoch, 'count': n}
    ]});
  }
  static void setTelemetryStartedAtForTests(int t) {
    final h = Store.get(crashHistoryKey, <String, Object?>{}) as Map;
    Store.set(crashHistoryKey, {...h, 'runs': [
      if (t > 0) {'id': 'test', 'start': t,
        'lastSeen': DateTime.now().millisecondsSinceEpoch}
    ]});
  }
  static void setDetailedForTests(bool d) => _detailedMode = d;
  static void setActiveForTests(bool a) => _active = a;

  static void reset() {
    CrashDelivery.reset();
    _active = false;
    _detailedMode = false;
    _appPackages = const <String>{};
    _debugBuild = false;
    _frameworkSeen.clear();
    _handedToParent.clear();
    _restoredOnce = false;
  }
}

Map<String, Object?> _entryFromRedacted(_RedactedCrash r) => <String, Object?>{
  'signature': r.signature,
  'errorName': r.errorName,
  'kind': r.kind,
  'redactedFrame': r.redactedFrame,
  if (r.summary != null) 'summary': r.summary,
  if (r.frames != null) 'frames': r.frames,
  ...r.origin,
};
