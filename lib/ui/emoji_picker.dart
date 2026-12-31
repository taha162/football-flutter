import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/texts.dart';
import '../core/theme.dart';
import 'emoji.dart';
import 'icons.dart';
import 'kit.dart';

/// Al-Malab's own, in the two parts they are shown in.
final _faces = OwnEmoji.values.sublist(0, OwnEmoji.like.number);
final _game = OwnEmoji.values.sublist(OwnEmoji.like.number);

/// Ordinary ones, for a reaction (the phone's keyboard has them all in a message).
const _ordinary = [
  '👍', '❤️', '😂', '😮', '😢', '🙏', '👎', '🤝', '💪', '👌', '✌️', '🤞', '👋', '🤲', '🫡', '👀', //
  '😀', '😁', '😆', '🤣', '😊', '😇', '🙂', '😉', '😍', '🥰', '😘', '😋', '😜', '🤪', '🤩', '😎', //
  '🤔', '🤨', '🧐', '😏', '😒', '🙄', '😬', '😴', '🤤', '😷', '🤒', '🥴', '😵', '🤯', '😱', '😨', //
  '😰', '😥', '😓', '😔', '😞', '😕', '🥺', '😤', '😠', '😡', '🤬', '😈', '💀', '🤡', '🤗', '🤭', //
  '🔥', '✨', '⭐', '💯', '🎉', '🎊', '🎂', '🎁', '🏆', '🥇', '🥈', '🥉', '⚽', '🏀', '🎯', '🇮🇶', //
  '🧡', '💛', '💚', '💙', '💜', '🖤', '🤍', '💔', '✅', '❌', '❓', '❗', '⏰', '📍', '☕', '🌙',
];

/// Emoji to choose from: all of Al-Malab's own, or (for a reaction,
/// [ordinary]) theirs in two parts and then the ordinary ones.
class EmojiGrid extends StatelessWidget {
  const EmojiGrid({super.key, required this.onPick, this.ordinary = false, this.padding = const EdgeInsets.fromLTRB(12, 0, 12, 16)});

  final ValueChanged<String> onPick;
  final bool ordinary;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth - padding.horizontal;
      SliverGrid grid(int count, double cell, Widget Function(int i) one) => SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: (width / cell).floor().clamp(5, 14)),
        itemCount: count,
        itemBuilder: (_, i) => one(i),
      );
      Widget title(String text) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
          child: T(text, size: 13, weight: FontWeight.w700, muted: true),
        ),
      );
      return CustomScrollView(
        shrinkWrap: true,
        slivers: [
          SliverPadding(
            padding: padding,
            sliver: SliverMainAxisGroup(
              slivers: ordinary
                  ? [
                      title(st('messages.emojiFaces')),
                      grid(_faces.length, 58, (i) => _OwnCell(_faces[i], onPick)),
                      title(st('messages.emojiGame')),
                      grid(_game.length, 58, (i) => _OwnCell(_game[i], onPick)),
                      title(st('messages.emojiOther')),
                      grid(
                        _ordinary.length,
                        46,
                        (i) => _Cell(label: _ordinary[i], onTap: () => onPick(_ordinary[i]), child: EmojiGlyph(_ordinary[i], size: 30)),
                      ),
                    ]
                  : [grid(OwnEmoji.values.length, 58, (i) => _OwnCell(OwnEmoji.values[i], onPick))],
            ),
          ),
        ],
      );
    },
  );
}

class _OwnCell extends StatelessWidget {
  const _OwnCell(this.emoji, this.onPick);

  final OwnEmoji emoji;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => _Cell(
    label: emoji.label,
    onTap: () => onPick(emoji.code),
    child: LayoutBuilder(builder: (context, box) => OwnEmojiImage(emoji, size: (box.maxWidth * 0.78).clamp(24, 56))),
  );
}

class _Cell extends StatelessWidget {
  const _Cell({required this.label, required this.onTap, required this.child});

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap,
    label: label,
    haptic: true,
    depth: 0.8,
    child: Center(child: child),
  );
}

/// The panel under the message field, in the keyboard's place: Al-Malab's own
/// emoji, and a key that takes the last one out.
class EmojiPanel extends StatelessWidget {
  const EmojiPanel({super.key, required this.onPick, required this.onBackspace});

  final ValueChanged<String> onPick;
  final VoidCallback onBackspace;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final under = MediaQuery.viewPaddingOf(context).bottom;
    // A tap between two of them is not one outside the field (keyboard.dart).
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(top: BorderSide(color: c.line)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(18, 2, 8, 0),
              child: Row(
                children: [
                  Expanded(child: T(st('messages.emojiOpen'), size: 13, weight: FontWeight.w700, muted: true, maxLines: 1)),
                  _DeleteKey(onBackspace),
                ],
              ),
            ),
            Expanded(
              child: EmojiGrid(onPick: onPick, padding: EdgeInsets.fromLTRB(12, 0, 12, 12 + under)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Takes out what is before the caret; held, one after another.
class _DeleteKey extends StatefulWidget {
  const _DeleteKey(this.onPress);

  final VoidCallback onPress;

  @override
  State<_DeleteKey> createState() => _DeleteKeyState();
}

class _DeleteKeyState extends State<_DeleteKey> {
  Timer? _again;

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      onLongPressStart: (_) => _again = Timer.periodic(const Duration(milliseconds: 110), (_) => widget.onPress()),
      onLongPressEnd: (_) => _again?.cancel(),
      onLongPressCancel: () => _again?.cancel(),
      child: Tap(
        onTap: widget.onPress,
        haptic: true,
        label: st('messages.emojiBackspace'),
        child: SizedBox(width: 52, height: 44, child: Icon(PhRegular.backspace, size: 24, color: c.muted)),
      ),
    );
  }
}
