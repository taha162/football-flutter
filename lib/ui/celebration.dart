import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'icons.dart';
import 'kit.dart';

/// The moment a member joins a match: over the whole screen, a lime disc
/// pops a ball out with a burst of flecks, the outcome underneath. Goes by
/// itself after a moment, or at a tap. With reduced motion: a plain fade.
Future<void> showCelebration(BuildContext context, {required String title, String? body, bool big = true}) {
  HapticFeedback.heavyImpact();
  Future<void>.delayed(const Duration(milliseconds: 180), HapticFeedback.mediumImpact);
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => Material(
        type: MaterialType.transparency,
        child: _Celebration(title: title, body: body, big: big),
      ),
      transitionsBuilder: (_, _, secondary, child) => child,
    ),
  );
}

class _Celebration extends StatefulWidget {
  const _Celebration({required this.title, this.body, required this.big});

  final String title;
  final String? body;
  final bool big;

  @override
  State<_Celebration> createState() => _CelebrationState();
}

class _CelebrationState extends State<_Celebration> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
  final _flecks = List.generate(28, (i) => _Fleck(Random(i * 7919)));
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _c.forward().whenComplete(_close);
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reduce = MediaQuery.of(context).disableAnimations;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _close,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value;
          // In over the first fifth, out over the last fifth.
          final shade = (t < 0.15 ? t / 0.15 : (t > 0.82 ? (1 - t) / 0.18 : 1.0)).clamp(0.0, 1.0);
          final pop = reduce ? 1.0 : Curves.elasticOut.transform((t / 0.45).clamp(0.0, 1.0));
          final burst = Curves.easeOutCubic.transform((t / 0.7).clamp(0.0, 1.0));
          return Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.55 * shade)),
              ),
              if (!reduce) Positioned.fill(child: CustomPaint(painter: _BurstPainter(_flecks, burst, shade, c.accent))),
              Center(
                child: Opacity(
                  opacity: shade,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.scale(
                        scale: 0.4 + 0.6 * pop,
                        child: Container(
                          width: 132,
                          height: 132,
                          decoration: BoxDecoration(
                            color: c.accent,
                            shape: BoxShape.circle,
                            boxShadow: [BoxShadow(color: c.accent.withValues(alpha: 0.45), blurRadius: 40)],
                          ),
                          child: Transform.rotate(
                            angle: reduce ? 0 : (1 - pop) * -pi,
                            child: Icon(widget.big ? PhFill.soccerBall : PhFill.clock, size: 72, color: c.accentInk),
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: T(widget.title, size: 24, weight: FontWeight.w700, color: Colors.white, align: TextAlign.center),
                      ),
                      if (widget.body != null) ...[
                        const SizedBox(height: 6),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 40),
                          child: T(widget.body!, size: 15, color: Colors.white70, align: TextAlign.center),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One fleck of the burst: where it flies, how far, how big, which colour.
class _Fleck {
  _Fleck(Random r)
    : angle = r.nextDouble() * 2 * pi,
      reach = 120 + r.nextDouble() * 170,
      size = 4 + r.nextDouble() * 6,
      spin = r.nextDouble() * 6,
      white = r.nextBool();

  final double angle, reach, size, spin;
  final bool white;
}

class _BurstPainter extends CustomPainter {
  _BurstPainter(this.flecks, this.t, this.shade, this.accent);

  final List<_Fleck> flecks;
  final double t, shade;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero).translate(0, -30);
    final paint = Paint();
    for (final f in flecks) {
      final d = f.reach * t;
      // A little gravity: they fall as they fly.
      final at = centre + Offset(cos(f.angle) * d, sin(f.angle) * d + 60 * t * t);
      paint.color = (f.white ? Colors.white : accent).withValues(alpha: shade * (1 - t * 0.6));
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(f.spin * t * pi);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: f.size, height: f.size * 1.6), Radius.circular(f.size / 2)), paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t || old.shade != shade;
}
