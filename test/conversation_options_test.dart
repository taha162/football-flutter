import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/messages/conversation_options.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  Future<BuildContext> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
    return tester.element(find.byType(SizedBox).last);
  }

  testWidgets('a direct chat offers pin, mute, favourite, nickname, the other member, block, report and delete', (tester) async {
    final context = await open(tester);
    showConversationOptions(
      context,
      conversationId: 'c1',
      kind: 'direct',
      title: 'أحمد',
      prefs: const ConversationPrefs(pinned: true, muted: true, nickname: 'أبو علي'),
      other: (id: 'u2', name: 'أحمد'),
      inChat: true,
    );
    await tester.pumpAndSettle();
    for (final t in [
      st('messages.unpin'),
      st('messages.unmute'),
      st('messages.favorite'),
      st('messages.editNickname'),
      'صفحة أحمد',
      st('player.block'),
      st('report.open'),
      st('messages.deleteChat'),
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(find.text(st('messages.groupInfo')), findsNothing);
  });

  testWidgets('a group offers its info and nothing about one member; mute asks for how long', (tester) async {
    final context = await open(tester);
    showConversationOptions(context, conversationId: 'c2', kind: 'group', title: 'الشلة', prefs: const ConversationPrefs());
    await tester.pumpAndSettle();
    expect(find.text(st('messages.groupInfo')), findsOneWidget);
    expect(find.text(st('player.block')), findsNothing);
    await tester.tap(find.text(st('messages.mute')));
    await tester.pumpAndSettle();
    for (final t in [st('messages.mute8h'), st('messages.muteWeek'), st('messages.muteAlways')]) {
      expect(find.text(t), findsOneWidget);
    }
  });
}
