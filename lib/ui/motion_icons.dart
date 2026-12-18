import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

// Small icon motions: an icon you pick springs up, a bell that gets news
// rings, and an icon that turns into another one spins into it. None of
// them move when the phone asks for less motion.

/// Springs up once when it first appears: the tab you just picked.
class PopIcon extends StatefulWidget {
  const PopIcon({super.key, required this.child});

  final Widget child;

  @override
  State<PopIcon> createState() => _PopIconState();
}

class _PopIconState extends State<PopIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 460));
  bool _started = false;

  static final _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.7, end: 1.16).chain(CurveTween(curve: Curves.easeOut)), weight: 42),
    TweenSequenceItem(tween: Tween(begin: 1.16, end: 0.95).chain(CurveTween(curve: Curves.easeInOut)), weight: 30),
    TweenSequenceItem(tween: Tween(begin: 0.95, end: 1.0).chain(CurveTween(curve: Curves.easeOut)), weight: 28),
  ]);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        // A small tilt that settles as it grows, like a tap that lands.
        final tilt = -0.16 * math.sin(t * math.pi) * (1 - t);
        return Transform.rotate(
          angle: tilt,
          child: Transform.scale(scale: _scale.transform(t), child: child),
        );
      },
    );
  }
}

/// Rings, swinging from its top, each time [count] goes up: the bell when
/// a new notification comes in.
class RingIcon extends StatefulWidget {
  const RingIcon({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  State<RingIcon> createState() => _RingIconState();
}

class _RingIconState extends State<RingIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didUpdateWidget(RingIcon old) {
    super.didUpdateWidget(old);
    if (widget.count > old.count && !MediaQuery.of(context).disableAnimations) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        // Three swings that die away.
        final angle = t == 0 || t == 1 ? 0.0 : 0.38 * math.sin(t * math.pi * 6) * (1 - t);
        return Transform.rotate(angle: angle, alignment: const Alignment(0, -0.8), child: child);
      },
    );
  }
}

/// Spins one icon into the next when [child]'s key changes: the microphone
/// turning into the send arrow as you start typing.
class SwapIcon extends StatelessWidget {
  const SwapIcon({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.of(context).disableAnimations;
    return AnimatedSwitcher(
      duration: reduce ? Duration.zero : const Duration(milliseconds: 240),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          // A little overshoot on the way in; opacity stays within 0..1.
          scale: Tween(begin: 0.5, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)),
          child: RotationTransition(turns: Tween(begin: -0.12, end: 0.0).animate(a), child: child),
        ),
      ),
      child: child,
    );
  }
}
