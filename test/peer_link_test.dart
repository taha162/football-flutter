import 'package:al_malab/core/peer_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// A phone's connection the test moves by hand: what it was told, and the state it is in.
class _Peer extends Fake implements RTCPeerConnection {
  _Peer(this.configuration);

  Map<String, dynamic> configuration;
  final log = <String>[];

  /// The description it has; candidates of another one are refused, as WebRTC does.
  String remote = '';
  bool closed = false;

  @override
  RTCPeerConnectionState? connectionState;
  @override
  RTCIceConnectionState? iceConnectionState;
  @override
  Function(RTCPeerConnectionState state)? onConnectionState;
  @override
  Function(RTCIceConnectionState state)? onIceConnectionState;
  @override
  Function(RTCIceCandidate candidate)? onIceCandidate;

  void become(RTCPeerConnectionState state) {
    connectionState = state;
    onConnectionState?.call(state);
  }

  @override
  Future<void> setConfiguration(Map<String, dynamic> configuration) async => this.configuration = configuration;
  @override
  Future<void> restartIce() async => log.add('new addresses');
  @override
  Future<RTCSessionDescription> createOffer([Map<String, dynamic> constraints = const {}]) async {
    log.add('offer');
    return RTCSessionDescription('v=0', 'offer');
  }

  @override
  Future<RTCSessionDescription> createAnswer([Map<String, dynamic> constraints = const {}]) async {
    log.add('answer');
    return RTCSessionDescription('v=0', 'answer');
  }

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {}
  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async => remote = description.sdp!;
  @override
  Future<void> addCandidate(RTCIceCandidate candidate) async {
    if (!candidate.candidate!.startsWith(remote) || remote.isEmpty) throw StateError('unknown ufrag');
    log.add('candidate ${candidate.candidate}');
  }

  @override
  Future<void> close() async => closed = true;
}

const _up = RTCPeerConnectionState.RTCPeerConnectionStateConnected;
const _dropped = RTCPeerConnectionState.RTCPeerConnectionStateDisconnected;
const _failed = RTCPeerConnectionState.RTCPeerConnectionStateFailed;

class _Side {
  _Side({required bool offerer}) {
    link = PeerLink(
      offerer: offerer,
      stream: null,
      servers: () async => [
        {'urls': 'turn:${++asked}'},
      ],
      send: (kind, payload) async => sent.add((kind, payload)),
      onState: states.add,
      create: (configuration) async => peer = _Peer(configuration),
    );
    if (offerer) link.start();
  }

  late final PeerLink link;
  late _Peer peer;
  int asked = 0;
  final sent = <(String, Map<String, dynamic>)>[];
  final states = <LinkState>[];
  List<String> get kinds => [for (final (kind, _) in sent) kind];
  int get offers => peer.log.where((x) => x == 'offer').length;
}

void main() {
  testWidgets('offers, connects, and leaves a short dip alone', (tester) async {
    final a = _Side(offerer: true);
    await tester.pump();
    expect(a.kinds, ['offer']);
    expect(a.sent.first.$2['n'], 1);
    // A phone that moves to another network says its new addresses by itself.
    expect(a.peer.configuration['continualGatheringPolicy'], 'gather_continually');
    a.link.signal('answer', {'type': 'answer', 'sdp': 'one', 'n': 1});
    await tester.pump();
    a.peer.become(_up);
    a.peer.become(_dropped);
    await tester.pump(const Duration(seconds: 1));
    a.peer.become(_up);
    await tester.pump(const Duration(minutes: 1));
    expect(a.states, [LinkState.connected, LinkState.reconnecting, LinkState.connected]);
    expect(a.peer.log, ['offer']);
    a.link.close();
  });

  testWidgets("a lost connection is offered again, with fresh servers, until it is back; the call isn't ended", (tester) async {
    final a = _Side(offerer: true);
    await tester.pump();
    a.link.signal('answer', {'type': 'answer', 'sdp': 'one', 'n': 1});
    await tester.pump();
    a.peer.become(_up);
    await tester.pump(const Duration(seconds: 5));
    a.peer.become(_dropped);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump();
    expect(a.peer.log, ['offer', 'new addresses', 'offer']);
    expect(a.peer.configuration['iceServers'], [
      {'urls': 'turn:2'},
    ]);
    // iPhone and Android both say "failed" here: never the end of the call.
    a.peer.become(_failed);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(a.offers, inInclusiveRange(4, 6));
    // An answer to an earlier offer is told apart from the one to the last.
    a.link.signal('answer', {'type': 'answer', 'sdp': 'late', 'n': 2});
    await tester.pump();
    expect(a.peer.remote, 'one');
    a.link.signal('answer', {'type': 'answer', 'sdp': 'last', 'n': a.offers});
    await tester.pump();
    expect(a.peer.remote, 'last');
    a.peer.become(_up);
    expect(a.link.state, LinkState.connected);
    final made = a.offers;
    await tester.pump(const Duration(minutes: 1));
    expect(a.offers, made);
    expect(a.peer.closed, isFalse);
    a.link.close();
  });

  testWidgets('the side that answers asks for a new offer, and answers it on the same connection', (tester) async {
    final b = _Side(offerer: false);
    // Addresses can come before the offer they belong to.
    b.link.signal('candidate', {'candidate': 'one-1'});
    b.link.signal('offer', {'type': 'offer', 'sdp': 'one', 'n': 1});
    await tester.pump();
    expect(b.peer.log, ['candidate one-1', 'answer']);
    expect(b.sent.single.$2['n'], 1);
    b.peer.become(_up);
    b.peer.become(_failed);
    await tester.pump(const Duration(milliseconds: 10));
    expect(b.kinds, ['answer', 'restart']);
    // A new address ahead of the new offer is kept for it; an offer already answered isn't answered twice.
    b.link.signal('candidate', {'candidate': 'two-1'});
    b.link.signal('offer', {'type': 'offer', 'sdp': 'one', 'n': 1});
    b.link.signal('offer', {'type': 'offer', 'sdp': 'two', 'n': 2});
    await tester.pump();
    expect(b.peer.log, ['candidate one-1', 'answer', 'candidate two-1', 'answer']);
    b.peer.become(_up);
    expect(b.states, [LinkState.connected, LinkState.reconnecting, LinkState.connected]);
    b.link.close();
  });

  testWidgets("the other side's request brings a new offer, once", (tester) async {
    final a = _Side(offerer: true);
    await tester.pump();
    a.link.signal('restart', {'n': 1});
    await tester.pump();
    expect(a.kinds, ['offer']);
    await tester.pump(const Duration(seconds: 3));
    a.link.signal('restart', {'n': 2});
    a.link.signal('restart', {'n': 2});
    await tester.pump();
    expect(a.kinds, ['offer', 'offer']);
    a.link.close();
  });

  testWidgets('back in front, it is tried at once; hung up, never again', (tester) async {
    final a = _Side(offerer: true);
    await tester.pump();
    a.link.signal('answer', {'type': 'answer', 'sdp': 'one', 'n': 1});
    await tester.pump();
    a.peer.become(_up);
    // Up: nothing to do.
    a.link.nudge();
    await tester.pump(const Duration(seconds: 5));
    expect(a.offers, 1);
    a.peer.become(_dropped);
    a.link.nudge();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(a.offers, 2);
    a.link.close();
    expect(a.peer.closed, isTrue);
    await tester.pump(const Duration(minutes: 1));
    expect(a.offers, 2);
  });

  testWidgets('works with an app from before: answers without numbers, and offers without them', (tester) async {
    final a = _Side(offerer: true);
    await tester.pump();
    a.link.signal('answer', {'type': 'answer', 'sdp': 'one'});
    await tester.pump();
    expect(a.peer.remote, 'one');
    a.link.close();
    final b = _Side(offerer: false);
    b.link.signal('offer', {'type': 'offer', 'sdp': 'one'});
    await tester.pump();
    expect(b.sent.single.$2.containsKey('n'), isFalse);
    b.link.close();
  });

  test('asks for a voice that survives a weak network, keeping the rest of the description', () {
    const sdp =
        'm=audio 9 UDP/TLS/RTP/SAVPF 111 63\r\na=rtpmap:111 opus/48000/2\r\na=rtcp-fb:111 transport-cc\r\n'
        'a=fmtp:111 minptime=10;useinbandfec=1\r\na=rtpmap:63 red/48000/2\r\na=fmtp:63 111/111\r\n';
    final tuned = tuneVoice(sdp, kbps: 24);
    expect(tuned, contains('a=fmtp:111 minptime=10;useinbandfec=1;usedtx=1;stereo=0;maxaveragebitrate=24000\r\n'));
    expect(tuned, contains('a=fmtp:63 111/111\r\n'));
    expect(
      tuneVoice('a=rtpmap:109 opus/48000/2\r\na=mid:0\r\n'),
      'a=rtpmap:109 opus/48000/2\r\na=fmtp:109 useinbandfec=1;usedtx=1;stereo=0;maxaveragebitrate=32000\r\na=mid:0\r\n',
    );
    expect(tuneVoice('no sound here'), 'no sound here');
  });
}
