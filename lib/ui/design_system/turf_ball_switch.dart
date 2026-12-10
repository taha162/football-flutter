import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import 'football_painters.dart';

/// The app's on/off switch: a football in a recessed track. On, the track
/// fills with grass and the ball rolls across to the far end. It only shows
/// [value] and reports a tap to [onChanged].
class TurfBallSwitch extends StatelessWidget {
  const TurfBallSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  // The iPhone switch's own size (iOS 26: wider and lower than before).
  static const width = 63.0, height = 28.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = onChanged != null;
    final reduce = MediaQuery.of(context).disableAnimations;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                HapticFeedback.lightImpact();
                onChanged!(!value);
              }
            : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: SizedBox(
            width: width,
            height: height,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: value ? 1 : 0),
              duration: reduce ? Duration.zero : const Duration(milliseconds: 420),
              curve: Curves.easeOutBack,
              builder: (context, t, _) {
                const ball = height - 4;
                final travel = width - ball - 4;
                // On sits at the far end: the left in Arabic.
                final x = 2 + (rtl ? travel * (1 - t) : travel * t);
                return Stack(
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.dark ? const Color(0xFF0E1512) : const Color(0xFFE3E6E1),
                          borderRadius: BorderRadius.circular(height / 2),
                          border: Border.all(color: c.lineStrong),
                          boxShadow: [
                            // Pressed into the surface.
                            BoxShadow(
                              color: Colors.black.withValues(alpha: c.dark ? 0.5 : 0.12),
                              blurRadius: 3,
                              offset: const Offset(0, 1.5),
                              spreadRadius: -1,
                            ),
                          ],
                        ),
                        // A true capsule, as the iPhone's track.
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(height / 2),
                          child: CustomPaint(painter: TurfPainter(reveal: t.clamp(0.0, 1.0))),
                        ),
                      ),
                    ),
                    Positioned(
                      left: x,
                      top: 2,
                      width: ball,
                      height: ball,
                      // The ball turns as it rolls (a full turn across).
                      child: Transform.rotate(
                        angle: (rtl ? -1 : 1) * t * math.pi * 2,
                        child: const CustomPaint(painter: FootballPainter()),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
