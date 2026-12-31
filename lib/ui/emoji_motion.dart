import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'emoji.dart';

/// How an emoji moves once, when it arrives or is tapped.
enum _Move { shake, tremble, beat, jump, tilt, swing, raise, kick, roll, flicker }

_Move _moveOf(OwnEmoji? e) => switch (e) {
  OwnEmoji.joy || OwnEmoji.angry || OwnEmoji.whistle || OwnEmoji.clock => _Move.shake,
  OwnEmoji.cry || OwnEmoji.hurt => _Move.tremble,
  OwnEmoji.love || OwnEmoji.heart || OwnEmoji.clap || OwnEmoji.gloves => _Move.beat,
  OwnEmoji.shock || OwnEmoji.party || OwnEmoji.goal || OwnEmoji.crown || OwnEmoji.pin => _Move.jump,
  OwnEmoji.medal || OwnEmoji.shirt => _Move.swing,
  OwnEmoji.cup || OwnEmoji.yellow || OwnEmoji.red || OwnEmoji.like => _Move.raise,
  OwnEmoji.boot => _Move.kick,
  OwnEmoji.ball => _Move.roll,
  OwnEmoji.fire => _Move.flicker,
  _ => _Move.tilt,
};

/// Where the move is at [t] (0 to 1), for an emoji [size] across; still at both ends.
({double turn, double scaleX, double scaleY, double up, Alignment pivot}) _at(_Move move, double t, double size) {
  const c = Alignment.center;
  final fade = 1 - t;
  double wave(double times) => math.sin(t * math.pi * times);
  return switch (move) {
    _Move.shake => (turn: wave(8) * 0.2 * fade, scaleX: 1, scaleY: 1, up: 0, pivot: c),
    _Move.tremble => (turn: wave(16) * 0.07 * fade, scaleX: 1, scaleY: 1, up: 0, pivot: c),
    _Move.beat => (turn: 0, scaleX: 1 + 0.2 * wave(3).abs() * fade, scaleY: 1 + 0.2 * wave(3).abs() * fade, up: 0, pivot: c),
    _Move.jump => (turn: wave(4) * 0.06 * fade, scaleX: 1, scaleY: 1, up: size * 0.3 * wave(2).abs() * fade, pivot: c),
    _Move.tilt => (turn: wave(3) * 0.16 * fade, scaleX: 1, scaleY: 1, up: size * 0.05 * wave(1), pivot: c),
    _Move.swing => (turn: wave(5) * 0.3 * fade, scaleX: 1, scaleY: 1, up: 0, pivot: Alignment.topCenter),
    _Move.raise => (turn: -0.14 * wave(1), scaleX: 1 + 0.12 * wave(1), scaleY: 1 + 0.12 * wave(1), up: size * 0.2 * wave(1), pivot: Alignment.bottomCenter),
    _Move.kick => (turn: wave(2) * 0.42 * fade, scaleX: 1, scaleY: 1, up: size * 0.08 * wave(1), pivot: Alignment.topRight),
    _Move.roll => (turn: math.pi * 2 * Curves.easeInOutCubic.transform(t), scaleX: 1, scaleY: 1, up: size * 0.24 * wave(2).abs() * fade, pivot: c),
    _Move.flicker => (
      turn: wave(6) * 0.05 * fade,
      scaleX: 1 - 0.06 * wave(5) * fade,
      scaleY: 1 + 0.16 * wave(5).abs() * fade,
      up: 0,
      pivot: Alignment.bottomCenter,
    ),
  };
}

/// A message's one to three emoji, large. They pop in and move once as they
/// arrive ([arriving]), and again when tapped; still for who asked their
/// phone for less motion.
class BigEmoji extends StatefulWidget {
  const BigEmoji(this.emoji, {super.key, this.arriving = false, this.scale = 1});

  final List<EmojiRun> emoji;
  final bool arriving;

  /// The member's text size.
  final double scale;

  /// The size of each among [count]: Al-Malab's own are pictures to look at.
  static double sizeFor(EmojiRun e, int count) => e.own != null ? const [104.0, 72.0, 56.0][count - 1] : const [60.0, 50.0, 42.0][count - 1];

  @override
  State<BigEmoji> createState() => _BigEmojiState();
}

class _BigEmojiState extends State<BigEmoji> with SingleTickerProviderStateMixin {
  late final AnimationController _time = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: widget.arriving ? 0 : 1);
  late bool _popping = widget.arriving;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.arriving) return;
    MediaQuery.disableAnimationsOf(context) ? _time.value = 1 : _time.forward();
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  void _again() {
    if (MediaQuery.disableAnimationsOf(context)) return;
    HapticFeedback.selectionClick();
    _popping = false;
    _time.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.emoji.length;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _again,
      child: AnimatedBuilder(
        animation: _time,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, e) in widget.emoji.indexed)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: n == 1 ? 0 : 1),
                child: _one(e, BigEmoji.sizeFor(e, n) * widget.scale, i),
              ),
          ],
        ),
      ),
    );
  }

  Widget _one(EmojiRun e, double size, int i) {
    final glyph = EmojiGlyph(e.text, size: size);
    // Each a moment after the one before it.
    final t = ((_time.value * 1.2) - 0.1 * i).clamp(0.0, 1.0);
    if (_time.isCompleted) return glyph;
    final pop = _popping ? 0.3 + 0.7 * Curves.easeOutBack.transform((t / 0.38).clamp(0.0, 1.0)) : 1.0;
    final m = _at(_moveOf(e.own), _popping ? ((t - 0.2) / 0.8).clamp(0.0, 1.0) : t, size);
    return Transform.translate(
      offset: Offset(0, -m.up),
      child: Transform.rotate(
        angle: m.turn,
        alignment: m.pivot,
        child: Transform.scale(scaleX: m.scaleX * pop, scaleY: m.scaleY * pop, alignment: m.pivot, child: glyph),
      ),
    );
  }
}

/// A handful of [emoji] flying up from [from] (a place on the screen) and
/// fading: a reaction just given. Nothing for who asked for less motion.
void burstEmoji(BuildContext context, String emoji, Offset from) {
  if (MediaQuery.disableAnimationsOf(context)) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Burst(
      emoji: emoji,
      from: from,
      onDone: () => entry
        ..remove()
        ..dispose(),
    ),
  );
  overlay.insert(entry);
}

class _Burst extends StatefulWidget {
  const _Burst({required this.emoji, required this.from, required this.onDone});

  final String emoji;
  final Offset from;
  final VoidCallback onDone;

  @override
  State<_Burst> createState() => _BurstState();
}

class _BurstState extends State<_Burst> with SingleTickerProviderStateMixin {
  late final AnimationController _time = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
    ..forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  static final _random = math.Random();
  final _bits = [
    for (var i = 0; i < 7; i++)
      (
        side: (i - 3) * 13.0 + _random.nextDouble() * 10 - 5,
        rise: 62 + _random.nextDouble() * 54,
        size: 15 + _random.nextDouble() * 12,
        turn: _random.nextDouble() * 1.2 - 0.6,
        late: _random.nextDouble() * 0.18,
      ),
  ];

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: _time,
      builder: (context, _) => Stack(
        children: [
          for (final b in _bits)
            if (((_time.value - b.late) / (1 - b.late)).clamp(0.0, 1.0) case final t)
              Positioned(
                left: widget.from.dx + b.side * Curves.easeOut.transform(t) - b.size / 2,
                top: widget.from.dy - b.rise * Curves.easeOutCubic.transform(t) - b.size / 2,
                child: Opacity(
                  opacity: t == 0 ? 0 : (1 - Curves.easeInQuad.transform(t)).clamp(0.0, 1.0),
                  child: Transform.rotate(
                    angle: b.turn * t,
                    child: Transform.scale(
                      scale: 0.4 + 0.6 * Curves.easeOut.transform((t * 3).clamp(0.0, 1.0)),
                      child: EmojiGlyph(widget.emoji, size: b.size),
                    ),
                  ),
                ),
              ),
        ],
      ),
    ),
  );
}
