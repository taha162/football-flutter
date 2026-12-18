import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/media.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/features/messages/chat_screen.dart';
import 'package:al_malab/ui/media_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child, {Palette palette = Palette.light, TargetPlatform platform = TargetPlatform.iOS}) => MaterialApp(
  theme: buildTheme(palette).copyWith(platform: platform),
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: Scaffold(body: child),
);

ChatMessage _m(Map<String, dynamic> over) => ChatMessage.fromJson({'id': 7, 'sender_id': 'u1', 'body': '', 'created_at': '2026-12-05T17:00:00Z', ...over});

void main() {
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  test('a message knows its attachment, and only text can be edited', () {
    final place = _m({'location_lat': 33.3, 'location_lng': 44.4});
    expect(place.hasLocation, isTrue);
    expect(place.lat, 33.3);
    expect(place.plain, isFalse);
    expect(_m({'body': 'مرحبا'}).plain, isTrue);
    expect(_m({'call_outcome': 'missed'}).call, isTrue);
    final voice = _m({'voice_path': 'c/v.m4a'}).withUrls(voice: 'https://v');
    expect(voice.voiceUrl, 'https://v');
    expect(voice.edited('x').voiceUrl, 'https://v');
    expect(_m({'body': 'نص'}).removed().deleted, isTrue);
  });

  test('videos the site takes, by their name', () {
    expect(videoTypeOf('clip.MP4'), 'video/mp4');
    expect(videoTypeOf('IMG_0001.MOV'), 'video/quicktime');
    expect(videoTypeOf('a.webm'), 'video/webm');
    expect(videoTypeOf('a.avi'), isNull);
    expect(maxVideoBytes, 50 * 1024 * 1024);
    expect(maxVoiceSeconds, 120);
  });

  testWidgets('a voice note plays in its bubble; a video shows its play button; a place and a call say what they are', (tester) async {
    await tester.pumpWidget(
      _app(
        ListView(
          children: [
            ChatBubble(message: _m({'voice_path': 'c/v.m4a'}).withUrls(voice: 'https://example.invalid/v.m4a'), mine: true),
            ChatBubble(message: _m({'video_path': 'c/v.mp4', 'body': 'الهدف'}).withUrls(video: 'https://example.invalid/v.mp4'), mine: false),
            ChatBubble(message: _m({'location_lat': 33.3, 'location_lng': 44.4}), mine: false),
            ChatBubble(message: _m({'call_outcome': 'missed'}), mine: true),
            ChatBubble(message: _m({'voice_path': 'c/v2.m4a'}), mine: true),
          ],
        ),
      ),
    );
    expect(find.byType(VoiceNote), findsOneWidget);
    expect(find.byType(VideoThumb), findsOneWidget);
    expect(find.text('الهدف'), findsOneWidget);
    expect(find.textContaining(st('messages.location')), findsOneWidget);
    expect(find.text(st('messages.callMissed')), findsOneWidget);
    // The playable note says what it is until played; one whose link
    // couldn't be made says so too.
    expect(find.text(st('messages.voice')), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the composer: the microphone without text, send with text; the recording bar; a video on its way', (tester) async {
    final text = TextEditingController();
    var recorded = 0, sent = 0, stopped = <bool>[], cancelled = 0;
    Widget composer({bool recording = false, double? progress}) => _app(
      Align(
        alignment: Alignment.bottomCenter,
        child: StatefulBuilder(
          builder: (context, set) {
            text.addListener(() => set(() {}));
            return ChatComposer(
              controller: text,
              sending: false,
              onSend: () => sent++,
              onAttach: (_) {},
              onRecord: () => recorded++,
              recording: recording,
              elapsed: const Duration(seconds: 65),
              onStopRecording: stopped.add,
              progress: progress,
              onCancelUpload: () => cancelled++,
            );
          },
        ),
      ),
    );
    await tester.pumpWidget(composer());
    await tester.tap(find.bySemanticsLabel(st('messages.record')));
    expect(recorded, 1);
    await tester.enterText(find.byType(TextField), 'أهلاً');
    // The microphone spins into the send arrow.
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(st('messages.record')), findsNothing);
    await tester.tap(find.bySemanticsLabel(st('messages.send')));
    expect(sent, 1);

    await tester.pumpWidget(composer(recording: true));
    expect(find.textContaining('1:05'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(st('messages.sendVoice')));
    await tester.tap(find.bySemanticsLabel(st('messages.discardRecording')));
    expect(stopped, [true, false]);

    await tester.pumpWidget(composer(progress: 0.42));
    expect(find.textContaining('42'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(st('messages.cancel')));
    expect(cancelled, 1);
    expect(tester.takeException(), isNull);
  });
}
