/// BOOSTHIS_TRACE_PROPAGATION_V1 — where this kit may WRITE the trace headers.
///
/// Shared contract: docs/kit-trace-propagation-contract.md. This is the phone
/// policy, the React Native kit's in behaviour: a phone has no neighbours, so
/// there is no "internal" default. A destination sees the three headers in
/// exactly two cases:
///
///   1. The developer NAMED it, in the one line that installs the hook:
///
///        BoosthisHttpOverrides.install(propagateTo: ['api.example.com']);
///        dio.interceptors.add(BoosthisDioInterceptor(propagateTo: [...]));
///
///   2. It is one of THIS PROJECT'S OWN SERVERS, known by code ([OwnServers]).
///      `ownServers: false` turns this second way off.
///
/// Anything else → written nowhere; the call is still measured and its step is
/// still drawn from the device's own record.
///
/// Shared with every kit: the three headers and only those three; an entry is
/// a bare host or a leading-dot suffix, case-insensitive, never a URL or a
/// path; at most [maxEntries]; `none` / `off` switch the whole thing off, the
/// project's own servers included; an address written as a number is refused;
/// a hosting provider's metadata service is refused and cannot be named back
/// in.
library;

import 'dart:convert' show ascii;

import 'propose.dart' show Propose;

/// What the hooks will do with the headers, settled when one is installed.
class PropagationPolicy {
  const PropagationPolicy._(
    this.explicitOff,
    this.hosts,
    this.suffixes,
    this.refused,
    this.dropped,
  );

  /// The developer said `off` / `none`: nothing anywhere.
  final bool explicitOff;
  final List<String> hosts;
  final List<String> suffixes;

  /// Entries refused for their shape, counted so a typo is not silence.
  final int refused;

  /// Entries dropped because the list was over the cap.
  final int dropped;
}

class TracePropagation {
  TracePropagation._();

  static const List<String> offKeywords = <String>['none', 'off'];
  static const int maxEntries = 64;
  static const List<String> providerMetadataHosts = <String>[
    'metadata.google.internal',
    'metadata.goog',
    'instance-data',
  ];
  static const List<String> providerMetadataAddresses = <String>[
    '169.254.169.254',
    '169.254.170.2',
    'fd00:ec2::254',
    '100.100.100.200',
  ];

  static const PropagationPolicy _off =
      PropagationPolicy._(false, <String>[], <String>[], 0, 0);
  static const PropagationPolicy _explicitOff =
      PropagationPolicy._(true, <String>[], <String>[], 0, 0);

  static PropagationPolicy _policy = _off;

  /// The policy in force.
  static PropagationPolicy get policy => _policy;

  /// Settle the policy and the own-server switch for this run. Called by the
  /// hook the app installs; what a call states replaces what an earlier one
  /// stated, and what it leaves out stays as it was. `off` / `none` switch
  /// the project's own servers off too.
  static PropagationPolicy configure({
    List<String>? propagateTo,
    bool? ownServers,
  }) {
    try {
      if (propagateTo != null) _policy = parse(propagateTo);
      if (ownServers != null) _ownServersStated = ownServers;
      OwnServers.setJoin(_ownServersStated && !_policy.explicitOff);
    } catch (_) {
      _policy = _off;
    }
    return _policy;
  }

  static bool _ownServersStated = true;

  static bool _looksLikeHost(String value) {
    if (value.isEmpty || value.length > 253) return false;
    if (!RegExp(r'^[a-z0-9.-]+$').hasMatch(value)) return false;
    if (value.startsWith('-') || value.endsWith('-')) return false;
    return !value.contains('..');
  }

  static bool _isNumericAddressForm(String host) {
    if (host.contains(':')) return true;
    final parts = host.split('.');
    return parts.isNotEmpty &&
        parts.every((p) => p.isNotEmpty && RegExp(r'^[0-9]+$').hasMatch(p));
  }

  /// A provider metadata service, by name or by address. Not nameable.
  static bool isProviderMetadataHost(String? host) {
    if (host == null) return false;
    var h = host.trim().toLowerCase();
    if (h.startsWith('[')) h = h.substring(1);
    if (h.endsWith(']')) h = h.substring(0, h.length - 1);
    if (h.isEmpty) return false;
    if (providerMetadataHosts.contains(h)) return true;
    if (providerMetadataAddresses.contains(h)) return true;
    return providerMetadataHosts.any((m) => h.endsWith('.$m'));
  }

  /// Read the developer's list. Anything shaped wrong is refused and counted,
  /// never coerced into something that half-matches.
  static PropagationPolicy parse(List<String>? raw) {
    if (raw == null) return _off;
    final entries = raw
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toList();
    if (entries.isEmpty) return _off;
    if (entries.length == 1 && offKeywords.contains(entries[0])) {
      return _explicitOff;
    }
    final hosts = <String>[];
    final suffixes = <String>[];
    var refused = 0;
    var dropped = 0;
    for (final entry in entries) {
      if (hosts.length + suffixes.length >= maxEntries) {
        dropped += 1;
        continue;
      }
      if (offKeywords.contains(entry)) {
        refused += 1;
        continue;
      }
      final isSuffix = entry.startsWith('.');
      final host = isSuffix ? entry.substring(1) : entry;
      if (!_looksLikeHost(host) ||
          _isNumericAddressForm(host) ||
          isProviderMetadataHost(host)) {
        refused += 1;
        continue;
      }
      if (isSuffix) {
        if (!suffixes.contains(host)) suffixes.add(host);
      } else if (!hosts.contains(host)) {
        hosts.add(host);
      }
    }
    return PropagationPolicy._(
      false,
      List<String>.unmodifiable(hosts),
      List<String>.unmodifiable(suffixes),
      refused,
      dropped,
    );
  }

  /// May this destination see the trace headers? [host] is the one the
  /// client itself parsed — the one it will dial. False means the request
  /// goes out exactly as the app wrote it.
  static bool shouldPropagateTo(String? scheme, String? host, {int? now}) {
    try {
      final p = _policy;
      if (p.explicitOff) return false;
      final s = scheme?.toLowerCase();
      if (s != 'http' && s != 'https') return false;
      if (host == null) return false;
      var h = host.trim().toLowerCase();
      if (h.endsWith('.')) h = h.substring(0, h.length - 1);
      if (h.isEmpty) return false;
      if (isProviderMetadataHost(h)) return false;
      if (p.hosts.contains(h)) return true;
      if (p.suffixes.any((x) => h == x || h.endsWith('.$x'))) return true;
      if (!_looksLikeHost(h) || _isNumericAddressForm(h)) return false;
      return OwnServers.isOwnServerHost(h, now: now);
    } catch (_) {
      return false;
    }
  }

  /// One line for the panel: the hosts named, and what is held of the
  /// project's own servers.
  static String summary({int? now}) {
    final p = _policy;
    if (p.explicitOff) {
      return 'trace headers: not written to any host (switched off)';
    }
    final all = <String>[...p.hosts, ...p.suffixes.map((s) => '.$s')];
    final named = all.isEmpty
        ? 'no host named in propagateTo'
        : all.length > 4
            ? '${all.take(4).join(', ')} and ${all.length - 4} more'
            : all.join(', ');
    final refused = p.refused > 0 ? '; ${p.refused} refused' : '';
    final dropped = p.dropped > 0 ? '; ${p.dropped} over the cap' : '';
    return 'trace headers: $named$refused$dropped; ${OwnServers.summary(now: now)}';
  }

  /// Back to the defaults, between isolated tests.
  static void resetForTests() {
    _policy = _off;
    _ownServersStated = true;
    OwnServers.resetForTests();
  }
}

/// What one check-in answer did to the list held.
enum OwnServerAdoption { kept, refused, empty, taken }

/// THIS PROJECT'S OWN SERVERS, KNOWN BY CODE — never by name.
///
/// Decision: docs/decisions/phone-joins-own-servers-by-code.md. The project's
/// Node and Python server kits send a one-way code for each name they answered
/// requests under; Boosthis hands the codes (and the key they were made with)
/// back with the check-in this kit already makes. A host this kit is about to
/// call is coded the same way, ON THE DEVICE, and compared. No host name
/// reaches Boosthis and none comes back.
///
/// Unlike the React Native kit, the list is held in MEMORY only: nothing is
/// written on the device, so a relaunch joins from its first check-in's answer
/// and erasure has no copy to chase. Otherwise the same: HMAC-SHA256 keyed by
/// the salt's own text, first 16 bytes as hex; at most [listCap] codes; good
/// for [listMaxAgeMs]; bound to the install id AND the project key; a dotless
/// name, a number and the internal names below are never coded.
class OwnServers {
  OwnServers._();

  static const int listMaxAgeMs = 7 * 86400000;
  static const int listCap = 64;
  static const int _codeCacheCap = 256;
  static final RegExp _hex32 = RegExp(r'^[0-9a-f]{32}$');
  static const List<String> _internalSuffixes = <String>[
    'localhost',
    'local',
    'internal',
    'intranet',
    'home.arpa',
    'lan',
    'test',
  ];

  static bool _joinOn = true;
  static String? _holder;
  static _Held? _held;
  static final Map<String, String?> _codeCache = <String, String?>{};

  /// Switch the join on or off for this run.
  static void setJoin(bool on) => _joinOn = on;
  static bool get joinOn => _joinOn;

  /// The word the check-in carries: "auto" or "off".
  static String get joinWord => _joinOn ? 'auto' : 'off';

  /// Say who this run is. A list handed to another install or another project
  /// key is dropped the moment either changes.
  static void setHolder(String? installId, String? projectKey) {
    final next = installId == null || installId.isEmpty
        ? null
        : '$installId\u0000${projectKey ?? ''}';
    if (next == _holder) return;
    _holder = next;
    if (_held != null && _held!.holder != next) {
      _held = null;
      _codeCache.clear();
    }
  }

  /// Take over the list an ACTIVE check-in answer carried. Null keeps the one
  /// held; a list of the wrong shape is refused whole and the one held kept;
  /// an empty list says the project has no own server to join yet.
  static OwnServerAdoption adopt(Object? raw, {int? now}) {
    try {
      if (raw == null) return OwnServerAdoption.kept;
      if (raw is! Map) return OwnServerAdoption.refused;
      final codesRaw = raw['codes'];
      if (codesRaw is! List) return OwnServerAdoption.refused;
      if (codesRaw.length > listCap) return OwnServerAdoption.refused;
      final codes = <String>{};
      for (final c in codesRaw) {
        if (c is! String || !_hex32.hasMatch(c)) {
          return OwnServerAdoption.refused;
        }
        codes.add(c);
      }
      final at = now ?? DateTime.now().millisecondsSinceEpoch;
      if (codes.isEmpty) {
        _codeCache.clear();
        _held = _Held('', const <String>{}, at, _holder);
        return OwnServerAdoption.empty;
      }
      final salt = raw['salt'];
      if (salt is! String || !_hex32.hasMatch(salt)) {
        return OwnServerAdoption.refused;
      }
      if (_held?.salt != salt) _codeCache.clear();
      _held = _Held(salt, codes, at, _holder);
      return OwnServerAdoption.taken;
    } catch (_) {
      return OwnServerAdoption.refused;
    }
  }

  /// Erasure, or the kit going inert: nothing held, nothing cached.
  static void clear() {
    _held = null;
    _codeCache.clear();
  }

  static _Held? _fresh(int now) {
    final mine = _held;
    if (mine == null || mine.holder != _holder) return null;
    if (mine.codes.isEmpty) return null;
    if (now - mine.takenAt > listMaxAgeMs) return null;
    return mine;
  }

  /// Is this host one of the project's own servers, by code?
  static bool isOwnServerHost(String host, {int? now}) {
    try {
      if (!_joinOn) return false;
      var h = host.toLowerCase();
      if (h.endsWith('.')) h = h.substring(0, h.length - 1);
      if (h.isEmpty || h.length > 253) return false;
      if (!RegExp(r'^[a-z0-9.-]+$').hasMatch(h) || !h.contains('.')) {
        return false;
      }
      if (h.startsWith('.') || h.contains('..')) return false;
      if (RegExp(r'^[0-9.]+$').hasMatch(h)) return false;
      if (_internalSuffixes.any((s) => h == s || h.endsWith('.$s'))) {
        return false;
      }
      final list = _fresh(now ?? DateTime.now().millisecondsSinceEpoch);
      if (list == null) return false;
      String? code;
      if (_codeCache.containsKey(h)) {
        code = _codeCache[h];
      } else {
        code = hostCode(list.salt, h);
        if (_codeCache.length >= _codeCacheCap) _codeCache.clear();
        _codeCache[h] = code;
      }
      return code != null && list.codes.contains(code);
    } catch (_) {
      return false;
    }
  }

  /// The one-way code of [host] under [salt]: HMAC-SHA256 keyed by the salt's
  /// own ASCII text, first 16 bytes as lowercase hex. Null for non-ASCII text.
  static String? hostCode(String salt, String host) {
    if (salt.codeUnits.any((c) => c > 0x7f) ||
        host.codeUnits.any((c) => c > 0x7f)) {
      return null;
    }
    List<int> key = ascii.encode(salt);
    if (key.length > 64) key = _hexToBytes(Propose.sha256HexOfBytes(key));
    final block = List<int>.filled(64, 0)..setRange(0, key.length, key);
    final inner = <int>[
      ...block.map((b) => b ^ 0x36),
      ...ascii.encode(host),
    ];
    final innerHash = _hexToBytes(Propose.sha256HexOfBytes(inner));
    final outer = <int>[...block.map((b) => b ^ 0x5c), ...innerHash];
    return Propose.sha256HexOfBytes(outer).substring(0, 32);
  }

  static List<int> _hexToBytes(String hex) => <int>[
        for (var i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ];

  /// One line for the panel: what is held of the project's own servers.
  static String summary({int? now}) {
    if (!_joinOn) return 'own servers: switched off';
    final mine = _held;
    final at = now ?? DateTime.now().millisecondsSinceEpoch;
    if (mine == null || mine.holder != _holder) {
      return 'own servers: no list yet (it arrives with the next check-in)';
    }
    if (mine.codes.isEmpty) {
      return "own servers: none reported by this project's servers yet";
    }
    if (at - mine.takenAt > listMaxAgeMs) {
      return 'own servers: list too old to use (a check-in renews it)';
    }
    return 'own servers: ${mine.codes.length} known by code';
  }

  static void resetForTests() {
    _joinOn = true;
    _holder = null;
    _held = null;
    _codeCache.clear();
  }
}

class _Held {
  const _Held(this.salt, this.codes, this.takenAt, this.holder);
  final String salt;
  final Set<String> codes;
  final int takenAt;
  final String? holder;
}
