import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/reactions.dart';
import 'package:al_malab/features/messages/chat_screen.dart';
import 'package:al_malab/features/messages/message_menu.dart';
import 'package:al_malab/features/messages/reactions.dart';
import 'package:al_malab/ui/emoji.dart';
import 'package:al_malab/ui/emoji_motion.dart';
import 'package:al_malab/ui/emoji_picker.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:al_malab/ui/icons.dart';
import 'package:al_malab/ui/keyboard.dart';
import 'package:al_malab/ui/message_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

const _me = '11111111-1111-4111-8111-111111111111', _friend = '22222222-2222-4222-8222-222222222222';
const _chat = '7c9e6679-7425-40de-944b-e07fc1f90ae7';

class _SignedIn extends AuthState {
  @override
  String? get userId => _me;
}

final heart = OwnEmoji.heart.code, joy = OwnEmoji.joy.code, like = OwnEmoji.like.code;

/// What the database would say, and what it was asked.
var _rows = <Map<String, Object?>>[];
var _reactions = <Map<String, Object?>>[];
final _sent = <Object?>[];
bool _known = true, _refuses = false;

Future<http.Response> _answer(http.Request r) async {
  http.Response json(Object? v, [int status = 200]) =>
      http.Response(jsonEncode(v), status, headers: {'content-type': 'application/json; charset=utf-8'}, request: r);
  final path = r.url.path;
  if (path.contains('/rpc/') && path.contains('reac')) {
    if (!_known) return json({'code': 'PGRST202', 'message': 'Could not find the function', 'details': null, 'hint': null}, 404);
    if (path.endsWith('/rpc/message_reactions_of')) return json(_reactions);
    if (path.endsWith('/rpc/message_reactors')) {
      return json([
        {'user_id': _me, 'display_name': 'علي', 'avatar_path': null, 'emoji': heart},
        {'user_id': _friend, 'display_name': 'رانيا', 'avatar_path': null, 'emoji': joy},
      ]);
    }
    final body = jsonDecode(r.body) as Map;
    _sent.add(body['p_emoji']);
    if (_refuses) return json({'code': 'P0001', 'message': 'rate_limited', 'details': null, 'hint': null}, 400);
    // Kept, as the database does: one for each member.
    _reactions = [
      ..._reactions.where((x) => x['message_id'] != body['p_message_id'] || x['mine'] != true),
      if (body['p_emoji'] != null) {'message_id': body['p_message_id'], 'emoji': body['p_emoji'], 'count': 1, 'mine': true},
    ];
    return json([
      if (body['p_emoji'] != null) {'emoji': body['p_emoji'], 'count': 1},
    ]);
  }
  if (path.endsWith('/conversations')) {
    return json([
      {'kind': 'direct', 'is_locked': false, 'photo_path': null},
    ]);
  }
  if (path.endsWith('/messages') && r.method == 'GET') {
    final after = int.tryParse((r.url.queryParameters['id'] ?? '').replaceFirst('gt.', '')) ?? 0;
    return json(_rows.where((m) => (m['id']! as int) > after).toList());
  }
  return json(const []);
}

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authProvider.overrideWith((ref) => _SignedIn())],
      child: MaterialApp(
        theme: buildTheme(Palette.light),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // As the app has it over every page (a tap on empty space puts the keyboard away).
        builder: (_, child) => KeyboardHelper(child: child!),
        home: const ChatScreen(conversationId: _chat, title: 'رانيا'),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// A test with the whole chat open in it.
void _chatTest(String name, Future<void> Function(WidgetTester tester) body) => testWidgets(name, (tester) async {
  await body(tester);
  await tester.pumpWidget(const SizedBox());
  // Supabase's own: the live connection's end.
  await tester.pump(const Duration(seconds: 90));
});

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test', httpClient: MockClient(_answer));
  });
  setUp(() {
    _known = true;
    _refuses = false;
    _sent.clear();
    _reactions = [];
    _rows = [
      {'id': 1, 'sender_id': _friend, 'body': 'فزنا اليوم', 'created_at': '2026-12-25T17:30:01Z'},
      {'id': 2, 'sender_id': _me, 'body': 'مبروك', 'created_at': '2026-12-25T17:31:01Z'},
      {'id': 3, 'sender_id': _friend, 'body': joy, 'created_at': '2026-12-25T17:32:01Z'},
    ];
  });

  group('the count shown before the database answers', () {
    test('a first one, another in its place, and taking it back', () {
      final first = Reactions.none.choosing(heart);
      expect(first.counts, [(emoji: heart, count: 1)]);
      expect(first.mine, heart);
      final other = first.choosing(joy);
      expect(other.counts, [(emoji: joy, count: 1)], reason: 'one each: the first is gone');
      expect(other.choosing(null).isEmpty, isTrue);
      expect(other.choosing(null).mine, isNull);
    });

    test('the most chosen first', () {
      final r = Reactions([(emoji: heart, count: 2), (emoji: joy, count: 2)]);
      expect(r.choosing(joy).counts.first, (emoji: joy, count: 3));
      expect(r.choosing(like).counts.last, (emoji: like, count: 1));
      expect(r.choosing(like).total, 5);
    });

    test('reads what the database says, and leaves out what it does not know', () {
      final r = Reactions.fromCounts([
        {'emoji': heart, 'count': 3},
        {'emoji': joy, 'count': 0},
        {'emoji': 5, 'count': 1},
        'x',
      ], mine: heart);
      expect(r.counts, [(emoji: heart, count: 3)]);
      expect(Reactions.fromCounts(null).isEmpty, isTrue);
    });
  });

  _chatTest('holding a message: reactions over it and its options under it; a chosen one shows at once', (tester) async {
    await _open(tester);
    await tester.longPress(find.text('فزنا اليوم'));
    await _settle(tester);
    expect(find.byType(ReactionBar), findsOneWidget);
    expect(find.text('نسخ النص'), findsOneWidget);
    expect(find.text(st('report.open')), findsOneWidget);
    expect(find.text(st('messages.delete')), findsNothing, reason: 'someone else\'s message');
    await tester.tap(find.bySemanticsLabel(OwnEmoji.heart.label).first);
    await tester.pump();
    await _settle(tester);
    expect(find.byType(ReactionBar), findsNothing);
    expect(_sent, [heart]);
    expect(find.byType(ReactionChip), findsOneWidget);

    // The same one again takes it back.
    await tester.longPress(find.text('فزنا اليوم'));
    await _settle(tester);
    await tester.tap(find.descendant(of: find.byType(ReactionBar), matching: find.bySemanticsLabel(OwnEmoji.heart.label)).first);
    await _settle(tester);
    expect(_sent, [heart, null]);
    expect(find.byType(ReactionChip), findsNothing);
    expect(tester.takeException(), isNull);
  });

  _chatTest('one\'s own message: edit and delete; a tap beside it puts it back', (tester) async {
    await _open(tester);
    await tester.longPress(find.text('مبروك'));
    await _settle(tester);
    expect(find.text(st('messages.edit')), findsOneWidget);
    expect(find.text(st('messages.delete')), findsOneWidget);
    expect(find.text(st('report.open')), findsNothing);
    await tester.tapAt(const Offset(400, 590));
    await _settle(tester);
    expect(find.text(st('messages.edit')), findsNothing);
    expect(find.text('مبروك').hitTestable(), findsOneWidget);
    expect(_sent, isEmpty);
  });

  _chatTest('two quick taps give the heart; a refused one is taken back, with why', (tester) async {
    await _open(tester);
    Future<void> twice() async {
      await tester.tap(find.text('مبروك'));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.text('مبروك'));
      await tester.pump();
    }

    await twice();
    await _settle(tester);
    expect(_sent, [heart]);
    expect(find.byType(ReactionChip), findsOneWidget);
    _refuses = true;
    await twice();
    await _settle(tester);
    expect(_sent, [heart, null]);
    expect(find.byType(ReactionChip), findsOneWidget, reason: 'still there: the database did not take it back');
    expect(find.text(st('errors.rate_limited')), findsOneWidget);
  });

  _chatTest('the ones already there show with who chose them', (tester) async {
    _reactions = [
      {'message_id': 1, 'emoji': heart, 'count': 1, 'mine': true},
      {'message_id': 1, 'emoji': joy, 'count': 1, 'mine': false},
    ];
    await _open(tester);
    expect(find.byType(ReactionChip), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byType(ReactionChip));
    await _settle(tester);
    expect(find.text(st('messages.you')), findsOneWidget);
    expect(find.descendant(of: find.byType(ReactorsList), matching: find.text('رانيا')), findsOneWidget);
    // One's own is taken back from there.
    await tester.tap(find.text(st('messages.you')));
    await _settle(tester);
    expect(_sent, [null]);
  });

  _chatTest('before the database keeps them, a held message shows its options alone', (tester) async {
    _known = false;
    await _open(tester);
    await tester.longPress(find.text('فزنا اليوم'));
    await _settle(tester);
    expect(find.text('نسخ النص'), findsOneWidget);
    expect(find.byType(ReactionBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  _chatTest('a message of emoji alone is large, and moves when tapped', (tester) async {
    await _open(tester);
    final big = find.byType(BigEmoji);
    expect(big, findsOneWidget);
    expect(tester.getSize(find.descendant(of: big, matching: find.byType(OwnEmojiImage))).height, greaterThan(90));
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(big);
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.hasRunningAnimations, isTrue);
    await _settle(tester);
    expect(tester.hasRunningAnimations, isFalse);
  });

  _chatTest('the plus opens every emoji, and one from there is sent as chosen', (tester) async {
    await _open(tester);
    await tester.longPress(find.text('فزنا اليوم'));
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel(st('messages.moreEmoji')).first);
    await _settle(tester);
    expect(find.byType(EmojiGrid), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(OwnEmoji.love.label).first);
    await _settle(tester);
    expect(_sent, [OwnEmoji.love.code]);
  });

  _chatTest('the emoji panel takes the keyboard\'s place, and gives it back', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await _open(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    final list = tester.getSize(find.byType(ListView)).height;

    await tester.tap(find.bySemanticsLabel(st('messages.emojiOpen')).first);
    await _settle(tester);
    expect(find.byType(EmojiPanel), findsOneWidget);
    expect(tester.testTextInput.hasAnyClients, isFalse, reason: 'the keyboard went down');
    expect(tester.getSize(find.byType(ListView)).height, lessThan(list));
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue, reason: 'the caret stays');
    await tester.tap(find.descendant(of: find.byType(EmojiPanel), matching: find.bySemanticsLabel(OwnEmoji.joy.label)).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(field.controller!.text, joy);
    await tester.tap(find.bySemanticsLabel(st('messages.emojiBackspace')).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(field.controller!.text, isEmpty);

    // Between two emoji, or on its title: it stays.
    await tester.tapAt(tester.getTopLeft(find.byType(EmojiGrid)) + const Offset(4, 4));
    await tester.tapAt(tester.getTopLeft(find.byType(EmojiPanel)) + const Offset(300, 12));
    await _settle(tester);
    expect(find.byType(EmojiPanel), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(st('messages.keyboard')).first);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.testTextInput.isVisible, isTrue);
    await _settle(tester);
    expect(find.byType(EmojiPanel), findsNothing);

    // Dragging the messages puts it away, as it does the keyboard.
    await tester.tap(find.bySemanticsLabel(st('messages.emojiOpen')).first);
    await _settle(tester);
    await tester.drag(find.byType(ListView), const Offset(0, 60));
    await _settle(tester);
    expect(find.byType(EmojiPanel), findsNothing);
    expect(tester.testTextInput.hasAnyClients, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  _chatTest('a reaction chosen while writing leaves the keyboard up', (tester) async {
    await _open(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.longPress(find.text('فزنا اليوم'));
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel(OwnEmoji.heart.label).first);
    await _settle(tester);
    expect(_sent, [heart]);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  _chatTest('without the keyboard first, the panel opens without a flash of it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await _open(tester);
    tester.testTextInput.log.clear();
    await tester.tap(find.bySemanticsLabel(st('messages.emojiOpen')).first);
    await _settle(tester);
    expect(find.byType(EmojiPanel), findsOneWidget);
    expect(tester.testTextInput.log.where((c) => c.method == 'TextInput.show'), isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a long message lifted on a short screen is read by scrolling, with its options in reach', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 480)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MessageChoice? chosen;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.darkPalette),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await showMessageMenu(
              context,
              from: const Rect.fromLTWH(12, 40, 296, 900),
              message: MessageText('سطر طويل من الكلام ' * 60),
              start: true,
              options: const [
                GlassAction('نسخ النص', icon: PhBold.copy),
                GlassAction('حذف', destructive: true, icon: PhBold.trash),
              ],
              reactions: true,
            ),
            child: const Text('فتح'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('فتح'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(ReactionBar)).top, greaterThanOrEqualTo(0));
    await tester.tap(find.text('حذف').hitTestable());
    await _settle(tester);
    expect(chosen?.option, 1);
  });
}
