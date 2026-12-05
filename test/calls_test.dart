import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/calls.dart';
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
