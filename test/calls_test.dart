import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/calls.dart';
import 'package:al_malab/core/system_call.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/calls/call_overlay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

CallEngine _engine(CallPhase phase, {CallNote? note, bool minimized = false}) => CallEngine()
  ..phase = phase
  ..peer = const CallPeer(id: 'u2', name: 'حسن كريم الجبوري')
  ..note = note
  ..minimized = minimized
  ..ringing = phase == CallPhase.outgoing
  ..durationAtEnd = note == CallNote.ended ? 125 : null
  ..connectedAt = phase == CallPhase.active ? DateTime.now().subtract(const Duration(seconds: 75)) : null;

Widget _app(CallEngine engine, {TargetPlatform platform = TargetPlatform.iOS}) => ProviderScope(
  overrides: [callProvider.overrideWith((ref) => engine)],
  child: MaterialApp(
    theme: buildTheme(Palette.light).copyWith(platform: platform),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: const Scaffold(
      body: Stack(fit: StackFit.expand, children: [SizedBox.expand(), CallOverlay()]),
    ),
  ),
);

void main() {
  systemCallTests();
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  test("the database's refusals, as the site words them", () {
    expect(noteFor('user_busy'), CallNote.busy);
    expect(noteFor('user_blocked'), CallNote.blocked);
    expect(noteFor('rate_limited'), CallNote.rateLimited);
    expect(noteFor('conversation_locked'), CallNote.unavailable);
    expect(noteFor('anything else'), CallNote.error);
    for (final n in CallNote.values) {
      expect(hasText('calls.note.${n.name}'), isTrue, reason: n.name);
    }
  });

  testWidgets('every moment of a call fits a small phone and an iPad', (tester) async {
    addTearDown(tester.view.reset);
    final cases = <(CallEngine Function(), String)>[
      (() => _engine(CallPhase.incoming), st('calls.accept')),
      (() => _engine(CallPhase.outgoing), st('calls.ringing')),
      (() => _engine(CallPhase.connecting), st('calls.connecting')),
      (() => _engine(CallPhase.active), '1:15'),
      (() => _engine(CallPhase.active, minimized: true), st('calls.inCall')),
      (() => _engine(CallPhase.ended, note: CallNote.ended), '2:05'),
      (() => _engine(CallPhase.ended, note: CallNote.noAnswer), st('calls.note.noAnswer')),
    ];
    for (final size in const [Size(320, 568), Size(1024, 1366)]) {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      for (final (make, shows) in cases) {
        final engine = make();
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_app(engine));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining(shows), findsWidgets, reason: '$size ${engine.phase} $shows');
        expect(tester.takeException(), isNull, reason: '$size ${engine.phase}');
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('nothing shows without a call; the minimized pill opens the call again', (tester) async {
    final idle = CallEngine();
    await tester.pumpWidget(_app(idle));
    expect(find.text(st('calls.hangUp')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    final talking = _engine(CallPhase.active, minimized: true);
    await tester.pumpWidget(_app(talking));
    await tester.pump();
    await tester.tap(find.textContaining(st('calls.inCall')));
    await tester.pump();
    expect(talking.minimized, isFalse);
    expect(find.text(st('calls.hangUp')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

class _FakeSystem implements SystemCalls {
  _FakeSystem({this.ringing = const {}, this.canAccept = false});

  /// Calls the phone's own screen rings, and whether it can answer them for the app (Android).
  final Set<String> ringing;
  final bool canAccept;
  final _c = StreamController<SystemCallAction>.broadcast();
  final log = <String>[];
  void send(SystemCallAction a) => _c.add(a);
  @override
  Stream<SystemCallAction> get actions => _c.stream;
  @override
  Future<void> incoming(String id, {required String name, String? avatarUrl}) async => log.add('incoming $id');
  @override
  Future<void> ongoing(String id, {required String name, String? avatarUrl}) async => log.add('ongoing $id');
  @override
  Future<void> connected(String id) async => log.add('connected $id');
  @override
  Future<void> mute(String id, bool muted) async => log.add('mute $id $muted');
  @override
  Future<void> ended(String id) async => log.add('ended $id');
  @override
  Future<Set<String>> answered() async => const {};
  @override
  Future<bool> isRinging(String id) async => ringing.contains(id);
  @override
  Future<bool> isKnown(String id) async => ringing.contains(id);
  @override
  Future<bool> acceptRinging(String id) async {
    if (!canAccept || !ringing.contains(id)) return false;
    log.add('accept $id');
    return true;
  }

  @override
  Future<void> keepAlive(String id) async => log.add('keep $id');

  @override
  Future<bool> route(String id, {required bool speaker}) async {
    log.add('route $id ${speaker ? 'speaker' : 'earpiece'}');
    return true;
  }

  @override
  Future<void> prepare() async => log.add('prepare');
}

void systemCallTests() {
  test("the phone's call screen: ending or muting there ends or mutes the call, once", () async {
    final system = _FakeSystem();
    final engine = CallEngine(system: system)
      ..phase = CallPhase.active
      ..peer = const CallPeer(id: 'u2', name: 'حسن')
      ..connectedAt = DateTime.now()
      ..debugSystemId = 'sys-1';
    system.send(const SystemMute('sys-1', true));
    await Future<void>.delayed(Duration.zero);
    expect(engine.muted, isTrue);
    // Another call's button changes nothing here.
    system.send(const SystemEnd('sys-other'));
    await Future<void>.delayed(Duration.zero);
    expect(engine.phase, CallPhase.active);
    system.send(const SystemEnd('sys-1'));
    await Future<void>.delayed(Duration.zero);
    expect(engine.phase, CallPhase.ended);
    expect(engine.note, CallNote.ended);
    // The phone already closed its screen: it isn't told again.
    expect(system.log.where((l) => l.startsWith('ended')), isEmpty);
    engine.dispose();
  });

  test("an answer on the phone's screen for a call the app doesn't follow yet changes nothing until that call arrives", () async {
    final system = _FakeSystem();
    final engine = CallEngine(system: system);
    system.send(const SystemAccept('7c9e6679-7425-40de-944b-e07fc1f90ae7'));
    system.send(const SystemDecline('not-a-call'));
    await Future<void>.delayed(Duration.zero);
    expect(engine.phase, CallPhase.idle);
    expect(system.log, isEmpty);
    engine.dispose();
  });

  const call = '7c9e6679-7425-40de-944b-e07fc1f90ae7';

  test("answered in the app while the phone's screen rings it (Android): the phone's call is answered, not ended", () async {
    final system = _FakeSystem(ringing: {call}, canAccept: true);
    final engine = CallEngine(system: system)
      ..debugServerEnds = []
      ..debugSystemId = call;
    await engine.debugTakeOverSystemCall(call);
    expect(system.log, ['accept $call']);
    // The phone's answer comes back as an event: the call isn't answered twice or ended.
    system.send(const SystemAccept(call));
    await Future<void>.delayed(Duration.zero);
    expect(engine.debugServerEnds, isEmpty);
    // The sound goes through that same call.
    engine.toggleSpeaker();
    await Future<void>.delayed(Duration.zero);
    expect(system.log.last, 'route $call speaker');
    engine.dispose();
  });

  test("where the phone can't answer for the app (iPhone), its ringing screen goes away without refusing the call", () async {
    final system = _FakeSystem(ringing: {call});
    final engine = CallEngine(system: system)
      ..debugServerEnds = []
      ..debugSystemId = call;
    await engine.debugTakeOverSystemCall(call);
    expect(system.log.first, 'ended $call');
    expect(system.log.last, startsWith('ongoing '));
    expect(system.log.last, isNot('ongoing $call'));
    // The plugin reports the app's own ending of an unanswered call as a
    // refusal: it is not passed on to the site (that ended the call as it was answered).
    system.send(const SystemDecline(call));
    system.send(const SystemEnd(call));
    await Future<void>.delayed(Duration.zero);
    expect(engine.debugServerEnds, isEmpty);
    engine.dispose();
  });

  test('answered in the app with nothing ringing on the phone: the phone shows the call from now on', () async {
    final system = _FakeSystem();
    final engine = CallEngine(system: system)..debugSystemId = call;
    await engine.debugTakeOverSystemCall(call);
    expect(system.log, ['ongoing $call']);
    engine.dispose();
  });

  test("a refusal on the phone's screen before the app follows the call still reaches the site", () async {
    final system = _FakeSystem();
    final engine = CallEngine(system: system)..debugServerEnds = [];
    system.send(const SystemDecline(call));
    await Future<void>.delayed(Duration.zero);
    expect(engine.debugServerEnds, ['$call decline']);
    engine.dispose();
  });

  test('a call that ends in the app closes the phone\'s call screen', () async {
    final system = _FakeSystem();
    final engine = CallEngine(system: system)
      ..phase = CallPhase.active
      ..peer = const CallPeer(id: 'u2', name: 'حسن')
      ..connectedAt = DateTime.now()
      ..debugSystemId = 'sys-2';
    engine.hangUp();
    expect(system.log, ['ended sys-2']);
    engine.dispose();
  });
}
