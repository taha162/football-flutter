import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/reactions.dart';
import '../../data/repository.dart' show dbCode;
import '../../ui/emoji.dart';
import '../../ui/emoji_picker.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

/// The six closest to hand; the rest are behind the plus.
final quickReactions = [
  for (final e in const [OwnEmoji.heart, OwnEmoji.like, OwnEmoji.joy, OwnEmoji.fire, OwnEmoji.clap, OwnEmoji.cry]) e.code,
];

/// What two quick taps on a message give it.
String get tapTwiceReaction => OwnEmoji.heart.code;

/// The name of [emoji] for a screen reader.
String emojiName(String emoji) => OwnEmoji.of(emoji)?.label ?? emoji;

/// The reactions under a message, in one capsule: the emoji chosen (four at
/// most) and by how many. Tinted when the member's own is among them; a new
/// one pops in. A tap says who.
class ReactionChip extends StatefulWidget {
  const ReactionChip(this.reactions, {super.key, required this.onTap, this.arriving = false});

  final Reactions reactions;
  final VoidCallback? onTap;

  /// Whether the ones it starts with pop in too (they are new).
  final bool arriving;

  @override
  State<ReactionChip> createState() => _ReactionChipState();
}

class _ReactionChipState extends State<ReactionChip> {
  late final Set<String> _still = widget.arriving ? {} : {for (final x in widget.reactions.counts) x.emoji};

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final r = widget.reactions;
    final still = MediaQuery.disableAnimationsOf(context);
    final base = c.dark ? const Color(0xFF223029) : Colors.white;
    return Tap(
      onTap: widget.onTap,
      label: '${st('messages.reactions')}: ${[for (final x in r.counts) '${emojiName(x.emoji)} ${x.count}'].join('، ')}',
      depth: 0.92,
      child: DecoratedBox(
        // Cut out of the page, so it reads as a thing on the bubble.
        decoration: ShapeDecoration(color: c.bg, shape: const StadiumBorder()),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: AnimatedContainer(
            duration: Duration(milliseconds: still ? 0 : 200),
            padding: const EdgeInsetsDirectional.fromSTEB(6, 2, 7, 2),
            decoration: ShapeDecoration(
              color: r.mine == null ? base : Color.alphaBlend(c.accent.withValues(alpha: c.dark ? 0.26 : 0.42), base),
              shape: StadiumBorder(side: BorderSide(color: r.mine == null ? c.lineStrong : c.accentText.withValues(alpha: 0.55))),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final x in r.counts.take(4))
                  Padding(
                    key: ValueKey(x.emoji),
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: TweenAnimationBuilder(
                      tween: Tween(begin: still || _still.contains(x.emoji) ? 1.0 : 0.0, end: 1.0),
                      duration: const Duration(milliseconds: 380),
                      curve: Curves.easeOutBack,
                      builder: (context, v, child) => Transform.scale(scale: v, child: child),
                      child: EmojiGlyph(x.emoji, size: 20),
                    ),
                  ),
                if (r.total > 1)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 3),
                    child: Text(
                      r.total > 99 ? '99+' : '${r.total}',
                      style: TextStyle(
                        fontFamily: Fonts.text,
                        fontSize: 12,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: r.mine == null ? c.muted : c.ink,
                        fontFeatures: Fonts.tabular,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A message with its reactions hanging over its lower edge, on the side of
/// who wrote it ([start]: the member themselves).
class Reacted extends StatefulWidget {
  const Reacted({super.key, required this.child, required this.start, this.reactions, this.onTap, this.under = false});

  final Widget child;
  final bool start;
  final Reactions? reactions;
  final VoidCallback? onTap;

  /// Wholly under the message, for one whose lower edge says something (the
  /// time under large emoji).
  final bool under;

  @override
  State<Reacted> createState() => _ReactedState();
}

class _ReactedState extends State<Reacted> {
  /// Reactions that come after the message is on the screen pop in.
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _shown = true);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.reactions;
    final has = r != null && !r.isEmpty;
    return Stack(
      children: [
        AnimatedPadding(
          duration: Duration(milliseconds: !_shown || MediaQuery.disableAnimationsOf(context) ? 0 : 200),
          curve: Motion.easeOut,
          padding: EdgeInsets.only(bottom: !has ? 0 : (widget.under ? 27 : 21)),
          child: widget.child,
        ),
        if (has)
          PositionedDirectional(
            bottom: 0,
            start: widget.start ? 10 : null,
            end: widget.start ? null : 10,
            child: ReactionChip(r, onTap: widget.onTap, arriving: _shown),
          ),
      ],
    );
  }
}

/// The capsule over a held message: six reactions and a plus. A tap chooses;
/// so does sliding the finger along them, the one under it growing.
class ReactionBar extends StatefulWidget {
  const ReactionBar({super.key, required this.arriving, required this.onPick, required this.onMore, this.mine, required this.room});

  /// From 0 to 1 as it comes in: they pop up one after another.
  final Animation<double> arriving;
  final ValueChanged<String> onPick;
  final VoidCallback onMore;

  /// The member's reaction now: shown chosen, and choosing it takes it back.
  final String? mine;

  /// The width there is for it.
  final double room;

  @override
  State<ReactionBar> createState() => _ReactionBarState();
}

class _ReactionBarState extends State<ReactionBar> {
  late final List<String> _all = [
    ...quickReactions,
    // One chosen from the whole list stands here too, to be taken back.
    if (widget.mine != null && !quickReactions.contains(widget.mine)) widget.mine!,
  ];
  int? _over;

  double get _cell => math.min(46, (widget.room - 12) / (_all.length + 1));

  int? _at(Offset p) {
    final cell = _cell, width = cell * (_all.length + 1);
    final x = Directionality.of(context) == TextDirection.rtl ? width - p.dx : p.dx;
    if (x < 0 || x >= width || p.dy < -40 || p.dy > cell + 60) return null;
    return (x / cell).floor();
  }

  void _slide(Offset p) {
    final at = _at(p);
    if (at == _over) return;
    if (at != null) HapticFeedback.selectionClick();
    setState(() => _over = at);
  }

  void _choose(int i) {
    HapticFeedback.lightImpact();
    i == _all.length ? widget.onMore() : widget.onPick(_all[i]);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cell = _cell;
    // Its taps are its own: the keyboard stays as it was (keyboard.dart).
    return GestureDetector(
      onTap: () {},
      excludeFromSemantics: true,
      child: LiquidGlass(
        radius: null,
        backdrop: true,
        native: true,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _slide(e.localPosition),
            onPointerMove: (e) => _slide(e.localPosition),
            onPointerCancel: (_) => setState(() => _over = null),
            onPointerUp: (e) {
              final at = _at(e.localPosition);
              setState(() => _over = null);
              if (at != null) _choose(at);
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i <= _all.length; i++)
                  Semantics(
                    button: true,
                    selected: i < _all.length && _all[i] == widget.mine,
                    label: i == _all.length ? st('messages.moreEmoji') : emojiName(_all[i]),
                    excludeSemantics: true,
                    onTap: () => _choose(i),
                    child: SizedBox.square(
                      dimension: cell,
                      child: AnimatedBuilder(
                        animation: widget.arriving,
                        builder: (context, child) {
                          final from = 0.12 + 0.07 * i;
                          return Transform.scale(
                            scale: Interval(from, math.min(1, from + 0.42), curve: Curves.easeOutBack).transform(widget.arriving.value),
                            child: child,
                          );
                        },
                        child: AnimatedSlide(
                          offset: Offset(0, _over == i ? -0.22 : 0),
                          duration: const Duration(milliseconds: 140),
                          curve: Motion.easeOut,
                          child: AnimatedScale(
                            scale: _over == i ? 1.32 : 1,
                            duration: const Duration(milliseconds: 140),
                            curve: Motion.easeOut,
                            child: Center(
                              child: i == _all.length
                                  ? Container(
                                      width: cell * 0.76,
                                      height: cell * 0.76,
                                      decoration: BoxDecoration(color: c.ink.withValues(alpha: 0.09), shape: BoxShape.circle),
                                      child: Icon(PhBold.plus, size: cell * 0.4, color: c.muted),
                                    )
                                  : Container(
                                      width: cell * 0.92,
                                      height: cell * 0.92,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: _all[i] == widget.mine ? c.accent.withValues(alpha: 0.32) : null,
                                        shape: BoxShape.circle,
                                      ),
                                      child: EmojiGlyph(_all[i], size: cell * 0.72),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The whole list, for a reaction: Al-Malab's own, then the ordinary ones.
/// The emoji chosen, or null.
Future<String?> showEmojiSheet(BuildContext context) => showGlassSheet<String>(
  context,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.62),
    child: EmojiGrid(ordinary: true, onPick: (e) => Navigator.of(context).pop(e)),
  ),
);

/// Who reacted to a message, and with what. A tap on someone opens their
/// page; on oneself, takes the reaction back ([onRemove]).
Future<void> showReactors(BuildContext context, int messageId, {required String? me, required VoidCallback onRemove}) => showGlassSheet<void>(
  context,
  builder: (context) => _Reactors(messageId, me: me, onRemove: onRemove),
);

class _Reactors extends StatefulWidget {
  const _Reactors(this.messageId, {required this.me, required this.onRemove});

  final int messageId;
  final String? me;
  final VoidCallback onRemove;

  @override
  State<_Reactors> createState() => _ReactorsState();
}

class _ReactorsState extends State<_Reactors> {
  late final Future<List<Reactor>> _who = loadReactors(widget.messageId);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _who,
    builder: (context, snap) => ReactorsList(
      who: snap.data,
      error: snap.hasError ? errorText(dbCode(snap.error!)) : null,
      me: widget.me,
      onRemove: () {
        Navigator.of(context).pop();
        widget.onRemove();
      },
      onOpen: (id) {
        Navigator.of(context).pop();
        context.push('/player/$id');
      },
    ),
  );
}

/// The people of a message's reactions (null while they load).
class ReactorsList extends StatelessWidget {
  const ReactorsList({super.key, required this.who, required this.me, required this.onRemove, required this.onOpen, this.error});

  final List<Reactor>? who;
  final String? me, error;
  final VoidCallback onRemove;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final list = who;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: T(
              list == null || list.isEmpty ? st('messages.reactions') : '${st('messages.reactions')} · ${list.length}',
              size: 18,
              weight: FontWeight.w700,
            ),
          ),
          if (error != null)
            Notice(error!)
          else if (list == null)
            for (var i = 0; i < 2; i++) const Padding(padding: EdgeInsets.only(bottom: 10), child: Skeleton(height: 48, radius: 16))
          else
            for (final p in list)
              Tap(
                onTap: p.id == me ? onRemove : () => onOpen(p.id),
                depth: 0.98,
                label: p.id == me ? '${emojiName(p.emoji)}. ${st('messages.reactionRemove')}' : 'صفحة ${p.name}، ${emojiName(p.emoji)}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
                  child: Row(
                    children: [
                      Avatar(name: p.name, url: p.avatarUrl, size: 42),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            T(p.id == me ? st('messages.you') : p.name, size: 16, weight: FontWeight.w600, maxLines: 1),
                            if (p.id == me) T(st('messages.reactionRemove'), size: 13, color: c.muted, maxLines: 1),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      EmojiGlyph(p.emoji, size: 30),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
