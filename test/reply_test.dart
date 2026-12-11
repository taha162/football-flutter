import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/features/messages/chat_screen.dart';
import 'package:al_malab/features/messages/swipe_to_reply.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child) => MaterialApp(
  theme: buildTheme(Palette.light),
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: Scaffold(body: child),
);

void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  testWidgets('a message pulled far enough to the left is answered; a small pull or one to the right is not', (tester) async {
    var replies = 0;
    await tester.pumpWidget(
      _app(
        Center(
          child: SwipeToReply(
            onReply: () => replies++,
            child: const SizedBox(width: 200, height: 50, child: Text('رسالة')),
          ),
        ),
      ),
    );
    await tester.drag(find.text('رسالة'), const Offset(-30, 0));
    await tester.pumpAndSettle();
    expect(replies, 0);
    // One way only: to the right nothing happens.
    await tester.drag(find.text('رسالة'), const Offset(160, 0));
    await tester.pumpAndSettle();
    expect(replies, 0);
    await tester.drag(find.text('رسالة'), const Offset(-160, 0));
    await tester.pumpAndSettle();
    expect(replies, 1);
  });

  testWidgets('the composer shows what is answered, and the reply quotes it', (tester) async {
    var cancelled = false;
    await tester.pumpWidget(
      _app(
        Column(
          children: [
            ChatBubble(
              message: ChatMessage.fromJson(const {'id': 2, 'sender_id': 'u2', 'body': 'أنا', 'created_at': '2026-12-09T18:00:00Z', 'reply_to_id': 1}),
              mine: true,
              quote: (name: 'حسن', text: 'منو يجيب الكرة؟'),
            ),
            const Spacer(),
            ChatComposer(
              controller: TextEditingController(),
              sending: false,
              onSend: () {},
              onAttach: (_) {},
              onRecord: () {},
              recording: false,
              elapsed: Duration.zero,
              onStopRecording: (_) {},
              progress: null,
              onCancelUpload: () {},
              replyTo: (name: 'حسن', text: 'منو يجيب الكرة؟'),
              onCancelReply: () => cancelled = true,
            ),
          ],
        ),
      ),
    );
    expect(find.text('الرد على حسن'), findsOneWidget);
    expect(find.text('منو يجيب الكرة؟'), findsNWidgets(2));
    await tester.tap(find.byTooltip('إلغاء الرد'));
    expect(cancelled, isTrue);
  });

  test('a reply keeps what it answers when its text is edited', () {
    final m = ChatMessage.fromJson(const {'id': 2, 'sender_id': 'u', 'body': 'x', 'created_at': '2026-12-09T18:00:00Z', 'reply_to_id': 1});
    expect(m.replyToId, 1);
    expect(m.edited('y').replyToId, 1);
    expect(
      messageSnippet(
        ChatMessage.fromJson(const {'id': 3, 'sender_id': 'u', 'body': '', 'created_at': '2026-12-09T18:00:00Z', 'location_lat': 1, 'location_lng': 2}),
      ),
      st('messages.location'),
    );
  });
}
