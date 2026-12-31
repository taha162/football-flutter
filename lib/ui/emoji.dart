import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// Al-Malab's own emoji (the pictures are the site's public/emoji too). In a
/// text each is an ordinary emoji followed by one invisible character,
/// U+E01A0 and on, that says which: where they aren't known (an older app, a
/// notification, a text copied elsewhere) the ordinary one shows.
///
/// [number] is what messages carry: it never changes, and a new one gets the
/// next.
enum OwnEmoji {
  joy(0, '😂', 'يضحك'),
  love(1, '😍', 'معجب'),
  cry(2, '😭', 'يبكي'),
  angry(3, '😡', 'غاضب'),
  cool(4, '😎', 'واثق'),
  shock(5, '😱', 'مصدوم'),
  think(6, '🤔', 'يفكر'),
  sleep(7, '😴', 'نائم'),
  hurt(8, '🤕', 'مصاب'),
  party(9, '🥳', 'يحتفل'),
  sweat(10, '😅', 'محرج'),
  wink(11, '😉', 'يغمز'),
  like(12, '👍', 'إعجاب'),
  clap(13, '👏', 'تصفيق'),
  heart(14, '💚', 'قلب'),
  fire(15, '🔥', 'كرة نار'),
  ball(16, '⚽', 'كرة'),
  goal(17, '🥅', 'مرمى'),
  cup(18, '🏆', 'كأس'),
  medal(19, '🥇', 'ميدالية'),
  crown(20, '👑', 'تاج'),
  yellow(21, '🟨', 'بطاقة صفراء'),
  red(22, '🟥', 'بطاقة حمراء'),
  whistle(23, '📣', 'صفارة'),
  boot(24, '👟', 'حذاء كرة'),
  gloves(25, '🧤', 'قفازات حارس'),
  shirt(26, '👕', 'قميص 10'),
  clock(27, '⏰', 'ساعة'),
  pin(28, '📍', 'موقع'),
  tea(29, '☕', 'استكان شاي');

  const OwnEmoji(this.number, this.plain, this.label);

  final int number;

  /// The ordinary emoji it stands on.
  final String plain;

  /// Read out by a screen reader.
  final String label;

  static const _first = 0xE01A0;

  /// What a message holds.
  String get code => plain + String.fromCharCode(_first + number);
  String get asset => 'assets/images/emoji/$name.webp';

  /// The one an emoji of a text is, or null (an ordinary one, or one newer than this app).
  static OwnEmoji? of(String emoji) {
    final mark = emoji.runes.last - _first;
    if (mark < 0 || mark >= values.length) return null;
    final own = values[mark];
    return emoji.startsWith(own.plain) ? own : null;
  }
}

/// A piece of a text: words, or one emoji.
typedef EmojiRun = ({String text, bool emoji, OwnEmoji? own});

// What an emoji can hold: a flag; a keycap; or a picture (one that is drawn in
// colour by itself, or a symbol that a following character says so of) with its
// skin tone, tags and joined parts, and the mark of one of Al-Malab's own.
// The characters are written out: \p{Emoji_Presentation} and its like come from
// a data file that isn't everywhere this runs, and without it are an error.
const _coloured =
    r'\u231A\u231B\u23E9-\u23EC\u23F0\u23F3\u25FD\u25FE\u2614\u2615\u2648-\u2653\u267F\u2693\u26A1\u26AA\u26AB\u26BD\u26BE\u26C4\u26C5\u26CE\u26D4'
    r'\u26EA\u26F2\u26F3\u26F5\u26FA\u26FD\u2705\u270A\u270B\u2728\u274C\u274E\u2753-\u2755\u2757\u2795-\u2797\u27B0\u27BF\u2B1B\u2B1C\u2B50\u2B55'
    r'\u{1F004}\u{1F0CF}\u{1F18E}\u{1F191}-\u{1F19A}\u{1F201}\u{1F21A}\u{1F22F}\u{1F232}-\u{1F236}\u{1F238}-\u{1F23A}\u{1F250}\u{1F251}'
    r'\u{1F300}-\u{1F320}\u{1F32D}-\u{1F335}\u{1F337}-\u{1F37C}\u{1F37E}-\u{1F393}\u{1F3A0}-\u{1F3CA}\u{1F3CF}-\u{1F3D3}\u{1F3E0}-\u{1F3F0}'
    r'\u{1F3F4}\u{1F3F8}-\u{1F43E}\u{1F440}\u{1F442}-\u{1F4FC}\u{1F4FF}-\u{1F53D}\u{1F54B}-\u{1F54E}\u{1F550}-\u{1F567}\u{1F57A}\u{1F595}\u{1F596}'
    r'\u{1F5A4}\u{1F5FB}-\u{1F64F}\u{1F680}-\u{1F6C5}\u{1F6CC}\u{1F6D0}-\u{1F6D2}\u{1F6D5}-\u{1F6D8}\u{1F6DC}-\u{1F6DF}\u{1F6EB}\u{1F6EC}'
    r'\u{1F6F4}-\u{1F6FC}\u{1F7E0}-\u{1F7EB}\u{1F7F0}\u{1F90C}-\u{1F93A}\u{1F93C}-\u{1F945}\u{1F947}-\u{1F9FF}\u{1FA70}-\u{1FAFF}';
const _symbol =
    r'\u00A9\u00AE\u203C\u2049\u2122\u2139\u2190-\u21FF\u2300-\u23FF\u2460-\u24FF\u25A0-\u27BF\u2900-\u297F\u2B00-\u2BFF\u3030\u303D\u3297\u3299'
    r'\u{1F000}-\u{1F1E5}\u{1F200}-\u{1FAFF}\u{1FC00}-\u{1FFFD}';
const _tone = r'\u{1F3FB}-\u{1F3FF}';
const _own = r'\u{E01A0}-\u{E01EF}';
final _emoji = RegExp(
  '[\\u{1F1E6}-\\u{1F1FF}]{2}'
  '|[0-9#*]\\uFE0F?\\u20E3'
  '|(?:[$_coloured]|[$_symbol](?=[\\uFE0F\\u200D$_tone$_own]))'
  '[\\uFE0F$_tone]?(?:[\\u{E0020}-\\u{E007E}]+\\u{E007F})?'
  '(?:\\u200D[$_symbol][\\uFE0F$_tone]?)*[$_own]?',
  unicode: true,
);

/// Whether there can be one at all: most texts have none, and are spared the search.
final _maybe = RegExp('[\u203C-\u3299\u20E3\uD83C-\uD83E\u00A9\u00AE]');

/// [text] in pieces: its words, and each emoji on its own.
List<EmojiRun> splitEmoji(String text) {
  if (!_maybe.hasMatch(text)) return [(text: text, emoji: false, own: null)];
  final runs = <EmojiRun>[];
  var at = 0;
  for (final m in _emoji.allMatches(text)) {
    if (m.start > at) runs.add((text: text.substring(at, m.start), emoji: false, own: null));
    final e = m[0]!;
    runs.add((text: e, emoji: true, own: OwnEmoji.of(e)));
    at = m.end;
  }
  if (at < text.length || runs.isEmpty) runs.add((text: text.substring(at), emoji: false, own: null));
  return runs;
}

/// Whether one of Al-Malab's own may be in [text] (cheap: their invisible character).
bool mayHaveOwnEmoji(String text) => text.contains('\uDB40');

/// A message of nothing but one to three emoji: they are shown large.
List<EmojiRun>? onlyEmoji(String text) {
  if (text.length > 120) return null;
  final found = <EmojiRun>[];
  for (final r in splitEmoji(text)) {
    if (r.emoji) {
      found.add(r);
      if (found.length > 3) return null;
    } else if (r.text.trim().isNotEmpty) {
      return null;
    }
  }
  return found.isEmpty ? null : found;
}

/// How much larger than the letters an emoji is drawn (as the phones' own
/// message apps do: at the letters' size it looks smaller than them).
const _larger = 1.25, _ownLarger = 1.45;

/// The iPhone's colour emoji by name: a few (a heart, a sun) are also in its
/// text font, which would draw them flat. Android looks for them by itself.
String? get _emojiFont => defaultTargetPlatform == TargetPlatform.iOS ? 'Apple Color Emoji' : Fonts.text;

TextStyle _emojiStyle(double size) => TextStyle(fontFamily: _emojiFont, fontSize: size, letterSpacing: 0);

/// [text] for a Text.rich in letters of [size]: words as they are, emoji a
/// little [larger], Al-Malab's own as their pictures.
List<InlineSpan> emojiSpans(String text, {required double size, double larger = _larger}) => [
  for (final r in splitEmoji(text))
    if (r.own case final own?)
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: OwnEmojiImage(own, size: size * _ownLarger),
      )
    else if (r.emoji)
      TextSpan(text: r.text, style: _emojiStyle(size * larger))
    else
      TextSpan(text: r.text),
];

/// One of Al-Malab's own, as a picture.
class OwnEmojiImage extends StatelessWidget {
  const OwnEmojiImage(this.emoji, {super.key, required this.size});

  final OwnEmoji emoji;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    emoji.asset,
    width: size,
    height: size,
    // Read at the size it is shown: sharp, and light on memory.
    cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(1, 288),
    filterQuality: FilterQuality.medium,
    semanticLabel: emoji.label,
    errorBuilder: (_, _, _) => Text(emoji.plain, style: TextStyle(fontSize: size * 0.8, height: 1)),
  );
}

/// Any emoji on its own, [size] across: a reaction, a large one in a chat.
class EmojiGlyph extends StatelessWidget {
  const EmojiGlyph(this.emoji, {super.key, required this.size});

  final String emoji;
  final double size;

  @override
  Widget build(BuildContext context) {
    final own = OwnEmoji.of(emoji);
    return SizedBox.square(
      dimension: size,
      child: own != null
          ? OwnEmojiImage(own, size: size)
          : FittedBox(
              child: Text(
                emoji,
                textScaler: TextScaler.noScaling,
                // The font's own height, so nothing of it is cut.
                style: _emojiStyle(size).copyWith(height: 1.2),
              ),
            ),
    );
  }
}

/// The text being written: its emoji drawn as they will be in the message,
/// Al-Malab's own included. The text itself stays plain.
class EmojiTextController extends TextEditingController {
  EmojiTextController({super.text});

  /// The caret never stands inside one of Al-Malab's own (it is several
  /// characters long, and shows as one).
  @override
  set value(TextEditingValue v) => super.value = mayHaveOwnEmoji(v.text) ? v.copyWith(selection: _outside(v)) : v;

  static TextSelection _outside(TextEditingValue v) {
    final s = v.selection;
    if (!s.isValid) return s;
    int clear(int offset) {
      var at = 0;
      for (final r in splitEmoji(v.text)) {
        final end = at + r.text.length;
        if (r.own != null && offset > at && offset < end) return end;
        if (end >= offset) return offset;
        at = end;
      }
      return offset;
    }

    final base = clear(s.baseOffset), extent = clear(s.extentOffset);
    return base == s.baseOffset && extent == s.extentOffset ? s : s.copyWith(baseOffset: base, extentOffset: extent);
  }

  /// Puts [what] where the caret is (or in place of what is selected).
  void insert(String what) {
    final s = selection.isValid ? selection : TextSelection.collapsed(offset: text.length);
    value = TextEditingValue(
      text: text.replaceRange(s.start, s.end, what),
      selection: TextSelection.collapsed(offset: s.start + what.length),
    );
  }

  /// Takes out what is selected, or the one character (or emoji) before the caret.
  void backspace() {
    final s = selection.isValid ? selection : TextSelection.collapsed(offset: text.length);
    if (!s.isCollapsed) return insert('');
    if (s.start == 0) return;
    final before = text.substring(0, s.start).characters.skipLast(1).toString();
    value = TextEditingValue(
      text: before + text.substring(s.start),
      selection: TextSelection.collapsed(offset: before.length),
    );
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final runs = splitEmoji(text);
    if (runs.every((r) => !r.emoji)) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    final size = style?.fontSize ?? 16;
    // The keyboard's underline under the word being written (Android).
    final composing = withComposing && value.isComposingRangeValid ? value.composing : TextRange.empty;
    final children = <InlineSpan>[];
    var at = 0;
    for (final r in runs) {
      final end = at + r.text.length;
      if (r.own case final own?) {
        children
          ..add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: OwnEmojiImage(own, size: size * _ownLarger),
            ),
          )
          // As many characters as the text has there, so the caret keeps its place.
          ..add(TextSpan(text: '\u200B' * (r.text.length - 1), style: const TextStyle(fontSize: 0.01, letterSpacing: 0)));
      } else if (r.emoji) {
        children.add(TextSpan(text: r.text, style: _emojiStyle(size * _larger)));
      } else {
        final from = composing.start.clamp(at, end), to = composing.end.clamp(at, end);
        if (composing.isValid && !composing.isCollapsed && from < to) {
          children
            ..add(TextSpan(text: text.substring(at, from)))
            ..add(
              TextSpan(
                text: text.substring(from, to),
                style: const TextStyle(decoration: TextDecoration.underline),
              ),
            )
            ..add(TextSpan(text: text.substring(to, end)));
        } else {
          children.add(TextSpan(text: r.text));
        }
      }
      at = end;
    }
    return TextSpan(style: style, children: children);
  }
}
