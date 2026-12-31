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
// colour by itself, or that a following character says so of) with its skin
// tone, tags and joined parts, and the mark of one of Al-Malab's own.
final _emoji = RegExp(
  r'\p{RI}{2}'
  r'|[0-9#*]\uFE0F?\u20E3'
  r'|(?!\p{RI})(?:\p{EPres}|\p{ExtPict}(?=\uFE0F|\p{EMod}|\u200D|[\u{E01A0}-\u{E01EF}]))'
  r'(?:\uFE0F|\p{EMod})?(?:[\u{E0020}-\u{E007E}]+\u{E007F})?'
  r'(?:\u200D\p{ExtPict}(?:\uFE0F|\p{EMod})?)*[\u{E01A0}-\u{E01EF}]?',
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
