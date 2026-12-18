/// Calls the app makes that wait on purpose — the calling side of "Waits
/// declared on purpose" in docs/held-open-calls.md.
///
/// A long-poll (a chat app asking its server for news, holding the request
/// open for up to 25 seconds) waits on purpose. Nothing on the wire tells it
/// apart from a slow call, so only the developer can say it: they name the
/// call with the `declaredWaitCalls` start setting and the kit honours the
/// name.
///
///  - A name is the call's full address without the query
///    (`https://api.example.com/v1/poll`). A segment written `:name` matches
///    exactly one segment; nothing else is a pattern. A host on its own is
///    refused, because it would cover every call to that service.
///  - At most [DeclaredCalls.nameCap] names. A list over the cap is refused
///    WHOLE rather than the kit choosing which to keep, and every call goes on
///    being timed.
///  - Matching happens here, on the device. Neither the addresses nor the
///    names are ever kept in a reading or sent: the kit sends four counts on
///    the network reading and nothing else.
///  - A declared call that answers is kept out of every speed reading and
///    counted instead (with the longest wait). A declared call that fails
///    still counts as a failure — an attempt that failed — but its duration is
///    never banked: it is the wait it was declared for.
///  - Only calls the kit sees by address can match: the chained HttpOverrides
///    and the optional Dio interceptor. A call reported by hand through
///    `NetworkSampler.measure` / `record` carries no address (by design), so
///    it is never matched.
///
/// Dart compares strings by UTF-16 code unit — the unit the JavaScript, Swift
/// and Kotlin kits compare in — so a name one kit accepts or refuses is
/// accepted or refused by every kit. Every case fold here is ASCII only.
///
/// The rules, the refusal reasons and the startup lines are word for word the
/// Node kit's, so a developer moving between kits reads the same sentences.
library;

import '../core/kill_switch.dart';
import '../core/safe.dart';
import '../core/start_announce.dart';
import '../observers/pii.dart' show transmitLabelHasPii;

/// Why a declared name was refused. Closed; the reasons are the contract's.
enum DeclaredCallRefusal {
  wildcard('a wildcard is not a name — name each route exactly'),
  prefix('a prefix covers routes nobody named — name each route exactly'),
  pattern(
      'a pattern is not a name — write the route as the dashboard shows it'),
  kitRoute("the kit's own routes are not yours to declare"),
  hostOnly(
      'a host on its own is not an address — give the full address of the call'),
  malformed(
      'not a name this rule accepts — no spaces, query or fragment, and a route starts with /');

  const DeclaredCallRefusal(this.reason);

  /// The sentence the log line gives for this refusal.
  final String reason;
}

/// One accepted name. The address is held as an origin and path segments, so
/// the comparison never builds a pattern from developer text. Opaque to
/// everything outside this file: a call holds one as its "this call was
/// declared" handle and hands it back when it ends.
class DeclaredCallRule {
  DeclaredCallRule._(this._origin, this._segments, this.shown);

  /// Normalised `scheme://host[:port]`, compared exactly.
  final String _origin;

  /// Each path segment as the literal text between its `:name` parts.
  final List<List<String>> _segments;

  /// What the startup line may say about this name.
  final String shown;

  /// Matched by at least one call since the counts were last cleared.
  bool _matched = false;

  /// The identity two declarations of one name share, so declaring a name
  /// twice holds it once.
  String get _key =>
      '$_origin/${_segments.map((p) => p.join('\u0000')).join('/')}';
}

/// The answer to "is this a name the rule accepts?": exactly one of [rule]
/// and [refusal] is set.
class DeclaredCallParse {
  const DeclaredCallParse._(this.rule, this.refusal);

  final DeclaredCallRule? rule;
  final DeclaredCallRefusal? refusal;
}

class DeclaredCalls {
  DeclaredCalls._();

  /// The most names the kit holds (the contract's cap).
  static const int nameCap = 10;

  /// Longest accepted name, in UTF-16 code units (JavaScript's length).
  static const int nameMax = 200;

  /// The most entries read from one supplied list. Past this the list is
  /// over the cap many times already, and refused whole anyway.
  static const int readMax = 1000;

  /// A request path longer than this is never compared against a name.
  static const int matchPathMax = 2048;

  /// A name segment longer than this is hidden on the startup line.
  static const int shownSegmentMax = 40;

  /// The kept-out count stops here rather than wrapping (JavaScript's largest
  /// safe whole number, where the Node kit stops).
  static const int _countMax = 9007199254740991;

  // ── characters the rules name ─────────────────────────────────────────────

  static const int _slash = 0x2F;
  static const int _question = 0x3F;
  static const int _hash = 0x23;
  static const int _star = 0x2A;
  static const int _amp = 0x26;
  static const int _equals = 0x3D;
  static const int _colon = 0x3A;
  static const int _leftBracket = 0x5B;
  static const int _dot = 0x2E;
  static const int _dash = 0x2D;
  static const int _underscore = 0x5F;
  static const int _ellipsis = 0x2026;

  /// The same characters a JavaScript `\s` matches, so a name refused in one
  /// kit for a space is refused in every kit.
  static bool _isSpace(int c) {
    switch (c) {
      case 0x09:
      case 0x0A:
      case 0x0B:
      case 0x0C:
      case 0x0D:
      case 0x20:
      case 0xA0:
      case 0x1680:
      case 0x2028:
      case 0x2029:
      case 0x202F:
      case 0x205F:
      case 0x3000:
      case 0xFEFF:
        return true;
      default:
        return c >= 0x2000 && c <= 0x200A;
    }
  }

  /// `^ $ ( ) [ ] | + \` — the marks of a regular expression.
  static bool _isPatternChar(int c) {
    switch (c) {
      case 0x5E:
      case 0x24:
      case 0x28:
      case 0x29:
      case 0x5B:
      case 0x5D:
      case 0x7C:
      case 0x2B:
      case 0x5C:
        return true;
      default:
        return false;
    }
  }

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  static bool _isLetter(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  static bool _isHex(int c) =>
      _isDigit(c) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66);

  static bool _isTokenChar(int c) =>
      _isLetter(c) || _isDigit(c) || c == _underscore || c == _dash;

  /// ASCII letters only, as `/i` in JavaScript folds them: no other letter
  /// ever folds onto an ASCII one.
  static String _lowerAscii(String s) {
    final out = List<int>.of(s.codeUnits);
    for (var i = 0; i < out.length; i++) {
      final c = out[i];
      if (c >= 0x41 && c <= 0x5A) out[i] = c + 0x20;
    }
    return String.fromCharCodes(out);
  }

  static bool _any(String s, bool Function(int c) test) {
    for (var i = 0; i < s.length; i++) {
      if (test(s.codeUnitAt(i))) return true;
    }
    return false;
  }

  static bool _all(String s, bool Function(int c) test) {
    for (var i = 0; i < s.length; i++) {
      if (!test(s.codeUnitAt(i))) return false;
    }
    return true;
  }

  /// A run of [length] characters that all pass [test], anywhere in [s].
  static bool _hasRun(String s, int length, bool Function(int c) test) {
    var run = 0;
    for (var i = 0; i < s.length; i++) {
      run = test(s.codeUnitAt(i)) ? run + 1 : 0;
      if (run >= length) return true;
    }
    return false;
  }

  // ── name rules ────────────────────────────────────────────────────────────

  /// `[?&][^/?&]*=` — a query pair, which no address carries.
  static bool _hasQueryPair(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c != _question && c != _amp) continue;
      for (var j = i + 1; j < s.length; j++) {
        final d = s.codeUnitAt(j);
        if (d == _slash || d == _question || d == _amp) break;
        if (d == _equals) return true;
      }
    }
    return false;
  }

  /// `^/_{1,2}boosthis(?:/|$)`, letters in either case: the kit's own page.
  static bool _isKitRoute(String p) {
    if (p.isEmpty || p.codeUnitAt(0) != _slash) return false;
    var i = 1;
    while (i < p.length && p.codeUnitAt(i) == _underscore) {
      i++;
    }
    final underscores = i - 1;
    if (underscores < 1 || underscores > 2) return false;
    const word = 'boosthis';
    if (p.length < i + word.length) return false;
    if (_lowerAscii(p.substring(i, i + word.length)) != word) return false;
    final after = i + word.length;
    return after == p.length || p.codeUnitAt(after) == _slash;
  }

  /// The length of a leading `http` / `https` (either case) followed by
  /// `://`, or null.
  static int? _schemeLength(String n) {
    if (n.length < 7) return null;
    if (_lowerAscii(n.substring(0, 4)) != 'http') return null;
    final length = (n.codeUnitAt(4) | 0x20) == 0x73 ? 5 : 4;
    if (n.length < length + 3) return null;
    if (n.codeUnitAt(length) != _colon ||
        n.codeUnitAt(length + 1) != _slash ||
        n.codeUnitAt(length + 2) != _slash) {
      return null;
    }
    return length;
  }

  /// `^[^/]+/?$` — a host on its own, with at most a trailing slash.
  static bool _isHostAlone(String n) {
    var body = n;
    if (body.isNotEmpty && body.codeUnitAt(body.length - 1) == _slash) {
      body = body.substring(0, body.length - 1);
    }
    return body.isNotEmpty && !body.contains('/');
  }

  /// The path half of a name: the refusals a route and a call path share.
  static DeclaredCallRefusal? _pathRefusal(String p) {
    if (p.isEmpty || p.codeUnitAt(0) != _slash) {
      return DeclaredCallRefusal.malformed;
    }
    if (_any(p, _isSpace) || p.contains('#')) {
      return DeclaredCallRefusal.malformed;
    }
    // A query is not part of an address; a bare "?" is a wildcard.
    if (p.contains('?')) {
      return _hasQueryPair(p)
          ? DeclaredCallRefusal.malformed
          : DeclaredCallRefusal.wildcard;
    }
    final last = p.codeUnitAt(p.length - 1);
    if (p.endsWith('...') || last == _ellipsis || last == _star) {
      return DeclaredCallRefusal.prefix;
    }
    if (p.contains('*')) return DeclaredCallRefusal.wildcard;
    if (_any(p, _isPatternChar)) return DeclaredCallRefusal.pattern;
    if (_isKitRoute(p)) return DeclaredCallRefusal.kitRoute;
    return null;
  }

  /// `scheme://host[:port]` the way a browser writes an origin: scheme and
  /// host in lower case, a default port dropped. Null when the authority is
  /// not one this rule can compare — empty, carrying a user name, a port that
  /// is not a port, or a host written outside plain letters, digits, dots,
  /// dashes and underscores (an international name is compared in its `xn--`
  /// form).
  static String? normalOrigin(String scheme, String authority) {
    final s = _lowerAscii(scheme);
    if (s != 'http' && s != 'https') return null;
    if (authority.isEmpty || authority.contains('@')) return null;
    final String host;
    final String portText;
    if (authority.codeUnitAt(0) == _leftBracket) {
      final close = authority.indexOf(']');
      if (close < 2) return null;
      host = _lowerAscii(authority.substring(0, close + 1));
      final inner = host.substring(1, host.length - 1);
      if (!_all(inner, (c) => _isHex(c) || c == _colon || c == _dot)) {
        return null;
      }
      final tail = authority.substring(close + 1);
      if (tail.isEmpty) {
        portText = '';
      } else if (tail.codeUnitAt(0) == _colon) {
        portText = tail.substring(1);
      } else {
        return null;
      }
    } else {
      final colonAt = authority.lastIndexOf(':');
      host = _lowerAscii(
          colonAt == -1 ? authority : authority.substring(0, colonAt));
      portText = colonAt == -1 ? '' : authority.substring(colonAt + 1);
      if (host.isEmpty) return null;
      final plain = _all(
        host,
        (c) =>
            (c >= 0x61 && c <= 0x7A) ||
            _isDigit(c) ||
            c == _dot ||
            c == _dash ||
            c == _underscore,
      );
      if (!plain) return null;
    }
    int? port;
    if (portText.isNotEmpty) {
      if (portText.length > 5 || !_all(portText, _isDigit)) return null;
      final p = int.parse(portText);
      if (p > 65535) return null;
      port = p;
    }
    final origin = '$s://$host';
    final defaultPort = s == 'https' ? 443 : 80;
    if (port != null && port != defaultPort) return '$origin:$port';
    return origin;
  }

  /// One path segment as the literal text between its `:name` placeholders
  /// (`:[A-Za-z_][A-Za-z0-9_]*`). One part = an exact segment; k+1 parts =
  /// k placeholders.
  static List<String> _segmentParts(String seg) {
    final parts = <String>[];
    var last = 0;
    var i = 0;
    while (i < seg.length) {
      if (seg.codeUnitAt(i) == _colon &&
          i + 1 < seg.length &&
          (_isLetter(seg.codeUnitAt(i + 1)) ||
              seg.codeUnitAt(i + 1) == _underscore)) {
        var j = i + 2;
        while (j < seg.length &&
            (_isLetter(seg.codeUnitAt(j)) ||
                _isDigit(seg.codeUnitAt(j)) ||
                seg.codeUnitAt(j) == _underscore)) {
          j++;
        }
        parts.add(seg.substring(last, i));
        last = j;
        i = j;
      } else {
        i++;
      }
    }
    parts.add(seg.substring(last));
    return parts;
  }

  /// The startup line's view of a name: every segment that could carry a
  /// credential pasted in place of a placeholder is hidden.
  static String _shownCallName(String origin, String path) {
    final shown = path.substring(1).split('/').map((seg) {
      if (seg.length > shownSegmentMax ||
          _hasRun(seg, 6, _isDigit) ||
          _hasRun(seg, 20, _isTokenChar) ||
          transmitLabelHasPii('/$seg') != null) {
        return '…';
      }
      return seg;
    });
    return '$origin/${shown.join('/')}';
  }

  static DeclaredCallParse _refused(DeclaredCallRefusal r) =>
      DeclaredCallParse._(null, r);

  /// Is this a name the rule accepts? The rule it becomes, or why not.
  static DeclaredCallParse parse(Object? name) {
    if (name is! String) return _refused(DeclaredCallRefusal.malformed);
    final n = name;
    if (n.isEmpty || n.length > nameMax) {
      return _refused(DeclaredCallRefusal.malformed);
    }
    if (_any(n, _isSpace) || n.contains('#')) {
      return _refused(DeclaredCallRefusal.malformed);
    }
    if (n.contains('?')) {
      return _refused(_hasQueryPair(n)
          ? DeclaredCallRefusal.malformed
          : DeclaredCallRefusal.wildcard);
    }
    final schemeLen = _schemeLength(n);
    if (schemeLen == null) {
      // A host on its own ("api.example.com") would name every call to a
      // service; a site path or another scheme is not an outside address.
      if (n.codeUnitAt(0) != _slash && _isHostAlone(n)) {
        return _refused(n.contains('*')
            ? DeclaredCallRefusal.wildcard
            : DeclaredCallRefusal.hostOnly);
      }
      return _refused(DeclaredCallRefusal.malformed);
    }
    final rest = n.substring(schemeLen + 3);
    final slashAt = rest.indexOf('/');
    final authority = slashAt == -1 ? rest : rest.substring(0, slashAt);
    final path = slashAt == -1 ? '' : rest.substring(slashAt);
    if (authority.isEmpty || authority.contains('@')) {
      return _refused(DeclaredCallRefusal.malformed);
    }
    if (authority.contains('*')) return _refused(DeclaredCallRefusal.wildcard);
    if (path.isEmpty || path == '/') {
      return _refused(DeclaredCallRefusal.hostOnly);
    }
    final refusal = _pathRefusal(path);
    if (refusal != null) return _refused(refusal);
    final origin = normalOrigin(n.substring(0, schemeLen), authority);
    if (origin == null) return _refused(DeclaredCallRefusal.malformed);
    final segments = path.substring(1).split('/').map(_segmentParts).toList();
    return DeclaredCallParse._(
      DeclaredCallRule._(origin, segments, _shownCallName(origin, path)),
      null,
    );
  }

  /// Does one request segment fit one name segment? Linear: each literal is
  /// found once, left to right, and a placeholder takes at least one
  /// character. Never a regular expression built from developer text.
  static bool _segmentFits(List<String> parts, String seg) {
    if (parts.length == 1) return seg == parts[0];
    final first = parts[0];
    final last = parts[parts.length - 1];
    if (!seg.startsWith(first)) return false;
    var pos = first.length;
    for (var i = 1; i < parts.length - 1; i++) {
      final lit = parts[i];
      final from = pos + 1;
      if (lit.isEmpty) {
        pos = from;
        continue;
      }
      if (from + lit.length > seg.length) return false;
      final at = seg.indexOf(lit, from);
      if (at == -1) return false;
      pos = at + lit.length;
    }
    return seg.length - last.length >= pos + 1 && seg.endsWith(last);
  }

  // ── state ─────────────────────────────────────────────────────────────────

  static final List<DeclaredCallRule> _rules = <DeclaredCallRule>[];
  static final Set<String> _keysSeen = <String>{};

  /// Valid names held, counted even past the cap (at most [readMax]).
  static int _namesHeld = 0;
  static bool _overCap = false;
  static int _excluded = 0;
  static int _worstMs = 0;

  /// Take a declaration. Every call adds to the names already held — the
  /// union, in the order first supplied — and the cap counts the valid names
  /// in that union. Says what was declared, or why a name was refused, on the
  /// line after the startup line. Never throws.
  ///
  /// Returns how many names are in force: 0 when the list is over the cap,
  /// because then none is.
  static int declare(Iterable<Object?>? names) {
    return Safe.run<int>(0, () {
      if (names == null) return inForce();
      var changed = false;
      var i = 0;
      for (final raw in names.take(readMax)) {
        i++;
        final parsed = parse(raw);
        final rule = parsed.rule;
        if (rule == null) {
          StartAnnounce.sayAfterStartupLine(
            '[boosthis] Boosthis will not use declared call $i: '
            '${parsed.refusal!.reason}.',
          );
          continue;
        }
        if (!_keysSeen.add(rule._key)) continue;
        changed = true;
        if (_namesHeld < readMax) _namesHeld++;
        _rules.add(rule);
      }
      if (_namesHeld > nameCap && !_overCap) {
        _overCap = true;
        StartAnnounce.sayAfterStartupLine(
          '[boosthis] Boosthis will not use the declared calls: $_namesHeld '
          'were declared and at most $nameCap are accepted, so every one of '
          'them is still timed until the list is cut to $nameCap.',
        );
      }
      if (changed) _announce();
      return inForce();
    });
  }

  static void _announce() {
    if (_rules.isEmpty || _overCap) return;
    StartAnnounce.sayAfterStartupLine(
      '[boosthis] Waits declared on purpose: calls '
      '${_rules.map((r) => r.shown).join(', ')}. Their durations are kept out '
      'of every speed reading and counted instead; their errors still count.',
    );
  }

  /// How many names are in force: 0 over the cap.
  static int inForce() => _overCap ? 0 : _rules.length;

  /// Is any name held (in force, or refused over the cap)?
  static bool hasNames() => _namesHeld > 0;

  /// Does this call match a declared name? [uri] is the address the call is
  /// made to; any query is ignored. Null when nothing matches, nothing is
  /// declared, or the list is over the cap. The address is compared here and
  /// never kept. Cheap when nothing is declared: the address is not even
  /// written out.
  static DeclaredCallRule? matchUri(Uri? uri) {
    if (uri == null || _rules.isEmpty || _overCap) return null;
    return Safe.run<DeclaredCallRule?>(null, () => match(uri.toString()));
  }

  /// [matchUri] for an address already written out. The match is marked at
  /// once.
  static DeclaredCallRule? match(String? url) {
    if (url == null || _rules.isEmpty || _overCap) return null;
    if (!KillSwitch.isActive()) return null;
    return Safe.run<DeclaredCallRule?>(null, () {
      final schemeEnd = url.indexOf('://');
      if (schemeEnd <= 0) return null;
      final afterScheme = url.substring(schemeEnd + 3);
      var end = afterScheme.length;
      for (var i = 0; i < afterScheme.length; i++) {
        final c = afterScheme.codeUnitAt(i);
        if (c == _slash || c == _question || c == _hash) {
          end = i;
          break;
        }
      }
      var authority = afterScheme.substring(0, end);
      final at = authority.lastIndexOf('@');
      if (at != -1) authority = authority.substring(at + 1);
      final origin = normalOrigin(url.substring(0, schemeEnd), authority);
      if (origin == null) return null;
      final tail = afterScheme.substring(end);
      var stop = tail.length;
      for (var i = 0; i < tail.length; i++) {
        final c = tail.codeUnitAt(i);
        if (c == _question || c == _hash) {
          stop = i;
          break;
        }
      }
      final path = tail.substring(0, stop);
      if (path.length > matchPathMax ||
          path.isEmpty ||
          path.codeUnitAt(0) != _slash) {
        return null;
      }
      final segs = path.substring(1).split('/');
      for (final rule in _rules) {
        if (rule._origin != origin || rule._segments.length != segs.length) {
          continue;
        }
        var fits = true;
        for (var i = 0; i < segs.length; i++) {
          if (!_segmentFits(rule._segments[i], segs[i])) {
            fits = false;
            break;
          }
        }
        if (fits) {
          rule._matched = true;
          return rule;
        }
      }
      return null;
    });
  }

  /// A declared call that ended with an answer: kept out, and counted. The
  /// rule it matched is marked again, so a call that began before the counts
  /// were cleared still names a match in the window it is counted in.
  static void noteExcluded(DeclaredCallRule? rule, num durationMs) {
    if (!KillSwitch.isActive()) return;
    Safe.fire(() {
      if (rule != null) rule._matched = true;
      if (_excluded < _countMax) _excluded++;
      final ms = durationMs.isFinite && durationMs > 0 ? durationMs.round() : 0;
      if (ms > _worstMs) _worstMs = ms;
    });
  }

  /// Calls kept out since the counts were last cleared.
  static int keptOut() => _overCap ? 0 : _excluded;

  /// The four counts the network reading carries — zeros when nothing is
  /// declared, never absent. Over the cap the true number of names goes with
  /// three zeros, so the server refuses the declaration and says why instead
  /// of reporting it as in force.
  static Map<String, int> counts() {
    if (_overCap) {
      return <String, int>{
        'waitDeclaredNames': _namesHeld,
        'waitDeclaredMatched': 0,
        'waitDeclaredExcluded': 0,
        'waitDeclaredWorstMs': 0,
      };
    }
    return <String, int>{
      'waitDeclaredNames': _rules.length,
      'waitDeclaredMatched': _rules.where((r) => r._matched).length,
      'waitDeclaredExcluded': _excluded,
      'waitDeclaredWorstMs': _excluded > 0 ? _worstMs : 0,
    };
  }

  /// Reset the counts with the network counts they sit beside. The NAMES
  /// stay: they are configuration, not readings.
  static void clearCounts() {
    for (final rule in _rules) {
      rule._matched = false;
    }
    _excluded = 0;
    _worstMs = 0;
  }

  /// Test seam: forget the declaration as well as the counts.
  static void resetForTests() {
    _rules.clear();
    _keysSeen.clear();
    _namesHeld = 0;
    _overCap = false;
    _excluded = 0;
    _worstMs = 0;
  }
}
