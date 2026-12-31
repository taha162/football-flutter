/// One phone-to-phone connection of a call, that holds: when the network
/// drops or changes (Wi-Fi to mobile data, a lift, a weak tower), it is made
/// again underneath the same call instead of ending it.
///
/// One side makes the offers ([PeerLink.offerer]); the other answers. To
/// connect again the offerer sends a new offer with fresh addresses (an ICE
/// restart); the other side asks for one with a "restart" message. Both keep
/// trying, a little less often each time, until the sound is back or the call
/// gives up on them.
///
/// The site has the same machine (components/calls/peer-link.ts), so a phone
/// and a browser repair a call together. An app from before it still answers a
/// new offer, and ignores "restart".
library;

import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

enum LinkState { connecting, connected, reconnecting }

typedef Servers = List<Map<String, dynamic>>;

const _fallback = <Map<String, dynamic>>[
  {'urls': 'stun:stun.l.google.com:19302'},
];

/// A dip often passes by itself: the first repair waits this long.
const _dip = Duration(milliseconds: 1500);

/// The first connection may be slow; then a new attempt helps more than waiting.
const _first = Duration(seconds: 10);

/// Two requests this close together are the same one.
const _same = Duration(milliseconds: 2500);
const _serversWait = Duration(seconds: 4);

/// Between attempts: the exchange of messages itself needs a few seconds on a weak network.
Duration _pause(int attempt) => Duration(seconds: (5 + attempt * 2).clamp(5, 15));

/// The voice settings this side asks for: speech at a modest bit rate, silence
/// hardly sent at all, and each packet carrying a spare copy of the one before
/// it. A weak network then drops far less of what is said.
String tuneVoice(String sdp, {int kbps = 32}) {
  final opus = RegExp(r'a=rtpmap:(\d+) opus/48000', caseSensitive: false).firstMatch(sdp)?.group(1);
  if (opus == null) return sdp;
  final want = {'useinbandfec': '1', 'usedtx': '1', 'stereo': '0', 'maxaveragebitrate': '${kbps * 1000}'};
  String join(Map<String, String?> params) => params.entries.map((e) => e.value == null ? e.key : '${e.key}=${e.value}').join(';');
  final line = RegExp('a=fmtp:$opus ([^\\r\\n]*)');
  final now = line.firstMatch(sdp);
  if (now == null) {
    return sdp.replaceFirstMapped(RegExp('(a=rtpmap:$opus [^\\r\\n]*)'), (m) => '${m[1]}\r\na=fmtp:$opus ${join(want)}');
  }
  final have = <String, String?>{
    for (final p in now.group(1)!.split(';').map((p) => p.trim()).where((p) => p.isNotEmpty))
      if (p.contains('=')) p.substring(0, p.indexOf('=')): p.substring(p.indexOf('=') + 1) else p: null,
  };
  return sdp.replaceFirst(line, 'a=fmtp:$opus ${join({...have, ...want})}');
}

class PeerLink {
  PeerLink({
    required this.offerer,
    required this.stream,
    required this.servers,
    required this.send,
    required this.onState,
    this.kbps = 32,
    this.create = createPeerConnection,
  }) {
    _ready = _build();
    // Slow or never: try again rather than wait for the phone to give up on it.
    _wait(offerer ? _first : _first + const Duration(seconds: 3));
  }

  /// This side makes the offers.
  final bool offerer;

  /// The microphone.
  final MediaStream? stream;

  /// Connection servers; asked again for each new attempt (relay credentials expire).
  final Future<Servers> Function() servers;

  /// Hands a set-up message to the other side.
  final Future<void> Function(String kind, Map<String, dynamic> payload) send;
  final void Function(LinkState state) onState;

  /// Voice bit rate asked of the other side.
  final int kbps;
  final Future<RTCPeerConnection> Function(Map<String, dynamic> configuration) create;

  LinkState get state => _state;
  LinkState _state = LinkState.connecting;

  late final Future<RTCPeerConnection?> _ready;
  RTCPeerConnection? _pc;
  bool _closed = false, _described = false, _awaiting = false;
  int _attempt = 0;
  Timer? _timer;

  /// The offers made here are numbered, so an answer to an older one is told apart.
  int _made = 0;
  Timer? _fresh;

  /// The last offer answered here.
  int _answered = 0;
  List<Map<String, dynamic>> _pending = [];

  /// Addresses go out after the description they belong to.
  Future<void> _sent = Future.value();

  /// One step at a time: offers, answers and the other side's messages.
  Future<void> _chain = Future.value();

  bool get _justOffered => _fresh?.isActive ?? false;
  void _markOffered() {
    _fresh?.cancel();
    if (!_closed) _fresh = Timer(_same, () {});
  }

  void _run(Future<void> Function(RTCPeerConnection pc) step) {
    _chain = _chain
        .then((_) async {
          final pc = await _ready;
          if (pc != null && !_closed) await step(pc);
        })
        .catchError((_) {});
  }

  Future<Servers?> _servers() async {
    try {
      return await servers().timeout(_serversWait);
    } catch (_) {
      return null;
    }
  }

  /// Addresses are gathered for as long as the call lasts, so a phone that
  /// moves to another network tells the other side its new ones by itself.
  Map<String, dynamic> _configuration(Servers list) => {'iceServers': list, 'sdpSemantics': 'unified-plan', 'continualGatheringPolicy': 'gather_continually'};

  Future<RTCPeerConnection?> _build() async {
    final list = await _servers();
    if (_closed) return null;
    try {
      final pc = await create(_configuration(list == null || list.isEmpty ? _fallback : list));
      if (_closed) {
        await pc.close();
        return null;
      }
      _pc = pc;
      final voice = stream;
      if (voice != null) {
        for (final track in voice.getTracks()) {
          await pc.addTrack(track, voice);
        }
      }
      pc.onIceCandidate = (c) {
        final text = c.candidate;
        if (text == null || text.isEmpty) return;
        final payload = Map<String, dynamic>.from(c.toMap() as Map);
        unawaited(_sent.then((_) => _closed ? null : send('candidate', payload)));
      };
      pc.onConnectionState = (_) => _check();
      pc.onIceConnectionState = (_) => _check();
      return pc;
    } catch (_) {
      return null;
    }
  }

  void _set(LinkState next) {
    if (_state == next) return;
    _state = next;
    onState(next);
  }

  void _check() {
    final pc = _pc;
    if (pc == null || _closed) return;
    final ice = pc.iceConnectionState;
    final all = pc.connectionState;
    if (all == RTCPeerConnectionState.RTCPeerConnectionStateFailed || ice == RTCIceConnectionState.RTCIceConnectionStateFailed) {
      if (_state == LinkState.connected) _set(LinkState.reconnecting);
      // Nothing left to wait for (unless an attempt is on its way already).
      if (!_justOffered) _wait(Duration.zero);
    } else if (all == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected || ice == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
      if (_state == LinkState.connected) {
        _set(LinkState.reconnecting);
        _wait(_dip);
      }
    } else if (all == RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
        (all == null && (ice == RTCIceConnectionState.RTCIceConnectionStateConnected || ice == RTCIceConnectionState.RTCIceConnectionStateCompleted))) {
      _attempt = 0;
      _timer?.cancel();
      _timer = null;
      _set(LinkState.connected);
    }
  }

  void _wait(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, _repair);
  }

  /// The next attempt, and the one after it if this one doesn't bring the sound back.
  void _repair() {
    _timer = null;
    if (_closed || _state == LinkState.connected) return;
    _attempt++;
    _again();
    _wait(_pause(_attempt));
  }

  void _again() {
    if (offerer) {
      _offer(restart: true);
    } else {
      unawaited(send('restart', {'n': _attempt}));
    }
  }

  /// The offerer's first offer. The other side only waits for it.
  void start() => _offer(restart: false);

  void _offer({required bool restart}) {
    _markOffered();
    _run((pc) async {
      if (restart) {
        final list = await _servers();
        if (_closed) return;
        try {
          if (list != null && list.isNotEmpty) await pc.setConfiguration(_configuration(list));
        } catch (_) {
          // The ones it has will do.
        }
        await pc.restartIce();
      }
      final offer = await pc.createOffer({'offerToReceiveAudio': true});
      if (_closed) return;
      final sent = Completer<void>();
      _sent = sent.future;
      try {
        await pc.setLocalDescription(offer);
        _awaiting = true;
        _markOffered();
        await send('offer', {'type': 'offer', 'sdp': tuneVoice(offer.sdp ?? '', kbps: kbps), 'n': ++_made});
      } finally {
        sent.complete();
      }
    });
  }

  static RTCIceCandidate _candidate(Map<String, dynamic> c) =>
      RTCIceCandidate(c['candidate'] as String?, c['sdpMid'] as String?, (c['sdpMLineIndex'] as num?)?.toInt());

  Future<void> _take(RTCPeerConnection pc, Map<String, dynamic> candidate) async {
    try {
      await pc.addCandidate(_candidate(candidate));
    } catch (_) {
      // It belongs to a description still on its way: kept for it.
      if (_pending.length < 60) _pending.add(candidate);
    }
  }

  Future<void> _describe(RTCPeerConnection pc, Map<String, dynamic> payload) async {
    await pc.setRemoteDescription(RTCSessionDescription(payload['sdp'] as String?, payload['type'] as String?));
    _described = true;
    final held = _pending;
    _pending = [];
    for (final c in held) {
      await _take(pc, c);
    }
  }

  /// A set-up message from the other side.
  void signal(String kind, Map<String, dynamic> payload) {
    if (_closed) return;
    final n = (payload['n'] as num?)?.toInt();
    if (kind == 'restart') {
      if (offerer && !_justOffered) _offer(restart: true);
      return;
    }
    _run((pc) async {
      if (kind == 'offer' && !offerer) {
        if (n != null && n <= _answered) return;
        // The other side is at it: give this attempt its time before asking for another.
        if (_timer != null) _wait(_pause(_attempt));
        await _describe(pc, payload);
        final answer = await pc.createAnswer();
        final sent = Completer<void>();
        _sent = sent.future;
        try {
          await pc.setLocalDescription(answer);
          if (n != null) _answered = n;
          await send('answer', {'type': 'answer', 'sdp': tuneVoice(answer.sdp ?? '', kbps: kbps), 'n': ?n});
        } finally {
          sent.complete();
        }
      } else if (kind == 'answer' && offerer) {
        if (!_awaiting || (n != null && n != _made)) return;
        if (_timer != null) _wait(_pause(_attempt));
        _awaiting = false;
        await _describe(pc, payload);
      } else if (kind == 'candidate') {
        _described ? await _take(pc, payload) : _pending.add(payload);
      }
    });
  }

  /// The app is on the screen again, or the network came back: a connection
  /// that isn't up doesn't wait for its next turn.
  void nudge() {
    if (_closed || _state == LinkState.connected || _justOffered) return;
    _wait(const Duration(milliseconds: 200));
  }

  /// How loud the other side is right now, 0 to 1.
  Future<double> level() async {
    final pc = _pc;
    if (pc == null || _closed || _state != LinkState.connected) return 0;
    try {
      for (final r in await pc.getStats()) {
        if (r.type == 'inbound-rtp') {
          final level = r.values['audioLevel'];
          if (level is num) return level.toDouble();
        }
      }
    } catch (_) {}
    return 0;
  }

  void close() {
    _closed = true;
    _fresh?.cancel();
    _timer?.cancel();
    _timer = null;
    final pc = _pc;
    _pc = null;
    if (pc != null) unawaited(pc.close().catchError((_) {}));
  }
}
