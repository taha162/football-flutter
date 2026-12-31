import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/text_direction.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/ui/emoji.dart';
import 'package:al_malab/ui/emoji_picker.dart';
import 'package:al_malab/ui/kit.dart';
import 'package:al_malab/ui/message_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child, {double scale = 1, bool bold = false}) => MaterialApp(
  theme: buildTheme(Palette.light),
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale), boldText: bold),
    child: child!,
  ),
  home: Scaffold(
    body: Align(alignment: Alignment.topRight, child: child),
  ),
);

const _stamp = SizedBox(key: ValueKey('stamp'), width: 50, height: 14);

void main() {
  final joy = OwnEmoji.joy.code, cup = OwnEmoji.cup.code;

  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  group('Al-Malab\'s own emoji', () {
    test('each has its picture and a number of its own that never changes', () {
      expect({for (final e in OwnEmoji.values) e.code}, hasLength(OwnEmoji.values.length));
      for (final e in OwnEmoji.values) {
        expect(File(e.asset).existsSync(), isTrue, reason: e.name);
        expect(e.number, e.index, reason: '${e.name}: sent messages hold the number');
        expect(OwnEmoji.of(e.code), e);
        expect(e.label, isNotEmpty);
      }
      // What was sent stays what it was: a few of them, by hand.
      expect(joy, '😂\u{E01A0}');
      expect(cup, '🏆\u{E01B2}');
      expect(OwnEmoji.tea.code, '☕\u{E01BD}');
    });

    test('an app that does not know one shows the ordinary emoji it stands on', () {
      expect(OwnEmoji.of('😂'), isNull);
      expect(OwnEmoji.of('😂\u{E01EF}'), isNull, reason: 'newer than this app');
      expect(OwnEmoji.of('🔥\u{E01A0}'), isNull, reason: 'a mark on another emoji');
      expect(splitEmoji('😂\u{E01EF}').single.emoji, isTrue);
    });
  });

  test('every character that is an emoji by itself is one here (a new Unicode may add some: write them into the pattern)', () {
    RegExp all(String property) => RegExp('^\\p{$property}\$', unicode: true);
    final known = all('Emoji_Presentation'), flag = all('Regional_Indicator');
    final missed = [
      for (final (from, to) in [(0x2000, 0x3300), (0x1F000, 0x20000)])
        for (var c = from; c < to; c++)
          if (String.fromCharCode(c) case final e when known.hasMatch(e) && !flag.hasMatch(e) && !splitEmoji('م$e').last.emoji) 'U+${c.toRadixString(16)}',
    ];
    expect(missed, isEmpty);
    expect(known.hasMatch('😂'), isTrue, reason: 'the names are known where the tests run');
  });

  test('a text is split at its emoji, each whole', () {
    List<String> emoji(String text) => [
      for (final r in splitEmoji(text))
        if (r.emoji) r.text,
    ];
    for (final whole in ['👨‍👩‍👧‍👦', '🇮🇶', '👍🏽', '❤️', '1️⃣', '🏴󠁧󠁢󠁥󠁮󠁧󠁿', '🧑‍🤝‍🧑', '❤️‍🔥', joy]) {
      expect(emoji('هلو $whole خوية'), [whole]);
      expect(splitEmoji('هلو $whole خوية').map((r) => r.text).join(), 'هلو $whole خوية', reason: 'nothing lost');
    }
    expect(emoji('$joy$joy😂'), [joy, joy, '😂']);
    for (final none in ['الساعة 8:30', '3 # 5 *', '© ™', 'هلو', '', '٣٠ ألف']) {
      expect(emoji(none), isEmpty, reason: none);
    }
  });

  test('one to three emoji and nothing else are shown large', () {
    expect(onlyEmoji('❤️❤️❤️'), hasLength(3));
    expect(onlyEmoji(' $joy '), hasLength(1));
    expect(onlyEmoji('$cup 🔥'), hasLength(2));
    for (final no in ['😂😂😂😂', 'هلو 😂', '😂.', '', '   ', '5']) {
      expect(onlyEmoji(no), isNull, reason: no);
    }
  });

  test('a text runs the way its first letter does', () {
    expect(directionOf('هلو bro'), TextDirection.rtl);
    expect(directionOf('ok هلو'), TextDirection.ltr);
    expect(directionOf('5 😂'), isNull);
    expect(leftToRight('Omar Hassan'), isTrue);
    expect(leftToRight('Omar محمد'), isFalse);
    expect(leftToRight('05:30'), isFalse);
  });

  group('writing them', () {
    test('goes where the caret is, and comes out whole', () {
      final t = EmojiTextController(text: 'هلو خوية')..selection = const TextSelection.collapsed(offset: 4);
      t.insert(joy);
      expect(t.text, 'هلو $joyخوية');
      expect(t.selection.baseOffset, 4 + joy.length);
      t.backspace();
      expect(t.text, 'هلو خوية');
      expect(t.selection.baseOffset, 4);
      t.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
      t.insert(cup);
      expect(t.text, '$cup خوية');
      for (final whole in ['👨‍👩‍👧‍👦', '🇮🇶', cup]) {
        final one = EmojiTextController(text: 'ا$whole')..backspace();
        expect(one.text, 'ا', reason: whole);
      }
      EmojiTextController()
        ..backspace()
        ..dispose();
    });

    test('the caret never stands inside one', () {
      final t = EmojiTextController(text: 'ا$joy');
      for (var at = 0; at <= t.text.length; at++) {
        t.selection = TextSelection.collapsed(offset: at);
        expect(t.selection.baseOffset, at <= 1 ? at : t.text.length);
      }
    });

    testWidgets('they show as pictures in the field, without moving the caret', (tester) async {
      final t = EmojiTextController(text: 'هلو $joy 😂 $cup');
      await tester.pumpWidget(_app(TextField(controller: t)));
      expect(find.byType(OwnEmojiImage), findsNWidgets(2));
      final span = t.buildTextSpan(context: tester.element(find.byType(TextField)), withComposing: false);
      expect(span.toPlainText().length, t.text.length, reason: 'as long as the text, so the caret keeps its place');
      expect(tester.takeException(), isNull);
    });
  });

  group('a message\'s text', () {
    RenderParagraph words(WidgetTester tester) =>
        tester.renderObject<RenderParagraph>(find.descendant(of: find.byType(MessageText), matching: find.byType(RichText)).first);
    Future<void> show(WidgetTester tester, String text, {double width = 300, double scale = 1, bool bold = false}) => tester.pumpWidget(
      _app(
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: MessageText(text, stamp: _stamp),
        ),
        scale: scale,
        bold: bold,
      ),
    );

    testWidgets('has its time after the last word, on the side the text ends at', (tester) async {
      await show(tester, 'هلو');
      final arabic = tester.getRect(find.byType(MessageText)), time = tester.getRect(find.byKey(const ValueKey('stamp')));
      expect(words(tester).textDirection, TextDirection.rtl);
      expect(time.left, arabic.left);
      expect(arabic.width, lessThan(160), reason: 'on one line, no wider than both');
      expect(time.bottom, moreOrLessEquals(arabic.bottom, epsilon: 1));

      await show(tester, 'Ok bro.');
      expect(words(tester).textDirection, TextDirection.ltr);
      expect(tester.getRect(find.byKey(const ValueKey('stamp'))).right, moreOrLessEquals(tester.getRect(find.byType(MessageText)).right, epsilon: 0.5));
    });

    testWidgets('has it under a last line that fills the width', (tester) async {
      // The test font is a square per letter: 17 letters of 17 fill 289 of 300.
      await show(tester, 'ا' * 17);
      final text = words(tester).size, all = tester.getSize(find.byType(MessageText));
      expect(all.height, moreOrLessEquals(text.height + 1 + 14, epsilon: 0.5));
      await show(tester, '${'ا' * 17} ا');
      expect(tester.getSize(find.byType(MessageText)).height, words(tester).size.height, reason: 'beside a short last line');
    });

    testWidgets('follows the phone: its text size, past the pages\' own limit, and bold text', (tester) async {
      await show(tester, 'هلو');
      double size() => (words(tester).text as TextSpan).style!.fontSize!;
      expect(size(), messageSize);
      await show(tester, 'هلو', scale: 1.35);
      expect(size(), moreOrLessEquals(messageSize * 1.35));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, 'هلو', scale: 1.35);
      expect(size(), moreOrLessEquals(messageSize * 2));
      await show(tester, 'هلو', bold: true);
      expect((words(tester).text as TextSpan).style!.fontWeight, FontWeight.bold);
    });

    testWidgets('has emoji a little taller than its letters, its own as pictures, on lines of one height', (tester) async {
      await show(tester, 'هلو');
      final line = words(tester).size.height;
      await show(tester, 'هلو 😂 $joy');
      expect(words(tester).size.height, line);
      final sizes = <double>[];
      words(tester).text.visitChildren((s) {
        if (s is TextSpan && s.text == '😂') sizes.add(s.style!.fontSize!);
        return true;
      });
      expect(sizes.single, greaterThan(messageSize));
      expect(tester.getSize(find.byType(OwnEmojiImage)).height, greaterThan(messageSize));
    });
  });

  testWidgets('a name in Latin letters runs left to right, on the side the page starts at', (tester) async {
    await tester.pumpWidget(_app(const SizedBox(width: 120, child: T('Omar Hassan Al-Somebody', maxLines: 1))));
    final p = tester.renderObject<RenderParagraph>(find.descendant(of: find.byType(T), matching: find.byType(RichText)));
    expect(p.textDirection, TextDirection.ltr, reason: 'its … at its right end');
    expect(p.textAlign, TextAlign.right);
    await tester.pumpWidget(_app(T('فزنا $cup')));
    expect(find.byType(OwnEmojiImage), findsOneWidget, reason: 'in a preview or a quote too');
  });

  testWidgets('the panel: every one of them, and a key that deletes, again and again while held', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final picked = <String>[];
    var deleted = 0;
    for (final width in [280.0, 390.0, 844.0]) {
      tester.view
        ..physicalSize = Size(width, 700)
        ..devicePixelRatio = 1;
      await tester.pumpWidget(
        _app(
          SizedBox(
            height: 330,
            child: EmojiPanel(onPick: picked.add, onBackspace: () => deleted++),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: '$width');
    }
    addTearDown(tester.view.reset);
    await tester.tap(find.bySemanticsLabel(OwnEmoji.joy.label).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(picked, [joy]);
    await tester.tap(find.bySemanticsLabel(st('messages.emojiBackspace')).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(deleted, 1);
    final hold = await tester.startGesture(tester.getCenter(find.bySemanticsLabel(st('messages.emojiBackspace')).first));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 450));
    await hold.up();
    final after = deleted;
    expect(after, greaterThan(3));
    await tester.pump(const Duration(seconds: 1));
    expect(deleted, after, reason: 'stops when let go');
    debugDefaultTargetPlatformOverride = null;
  });
}
