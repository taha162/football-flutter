import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A football drawn in code: a white ball shaded from the top-left, a black
/// pentagon in the middle and the edges of five more around it.
class FootballPainter extends CustomPainter {
  const FootballPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final c = Offset(size.width / 2, size.height / 2);
    final ball = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c.translate(0, r * 0.08),
      r,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.28)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.18),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.45),
          radius: 1.05,
          colors: [Colors.white, Color(0xFFE9ECEA), Color(0xFFB9C0BC)],
          stops: [0, 0.62, 1],
        ).createShader(ball),
    );
    canvas.save();
    canvas.clipPath(Path()..addOval(ball));
    final ink = Paint()..color = const Color(0xFF16201B);
    Path pentagon(Offset at, double radius, double turn) {
      final p = Path();
      for (var i = 0; i < 5; i++) {
        final a = turn + i * 2 * math.pi / 5 - math.pi / 2;
        final pt = at + Offset(math.cos(a), math.sin(a)) * radius;
        i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
      }
      return p..close();
    }

    canvas.drawPath(pentagon(c, r * 0.34, 0), ink);
    final seam = Paint()
      ..color = const Color(0xFF16201B).withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.06;
    for (var i = 0; i < 5; i++) {
      final a = i * 2 * math.pi / 5 - math.pi / 2;
      final corner = c + Offset(math.cos(a), math.sin(a)) * r * 0.34;
      final outer = c + Offset(math.cos(a), math.sin(a)) * r * 0.72;
      canvas.drawLine(corner, outer, seam);
      // The neighbouring patches, half hidden over the ball's edge.
      final b = a + math.pi / 5;
      canvas.drawPath(pentagon(c + Offset(math.cos(b), math.sin(b)) * r * 1.02, r * 0.3, math.pi / 5 + b), ink);
    }
    canvas.restore();
    // A highlight where the light falls.
    canvas.drawCircle(
      c + Offset(-r * 0.38, -r * 0.42),
      r * 0.22,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.55)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.12),
    );
  }

  @override
  bool shouldRepaint(FootballPainter oldDelegate) => false;
}

/// Grass: mown stripes and short blades, the same every time it is drawn.
class TurfPainter extends CustomPainter {
  const TurfPainter({this.reveal = 1});

  /// How much of the grass shows (0 to 1), as a switch turns on.
  final double reveal;

  @override
  void paint(Canvas canvas, Size size) {
    if (reveal <= 0) return;
    final rect = Offset.zero & size;
    canvas.saveLayer(rect, Paint()..color = Colors.white.withValues(alpha: reveal.clamp(0, 1)));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF4FAE3A), Color(0xFF2E7D2A)],
        ).createShader(rect),
    );
    final stripe = Paint()..color = Colors.white.withValues(alpha: 0.07);
    final w = size.width / 6;
    for (var i = 0; i < 6; i += 2) {
      canvas.drawRect(Rect.fromLTWH(i * w, 0, w, size.height), stripe);
    }
    final rnd = math.Random(7);
    final blade = Paint()
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < (size.width * size.height / 14).round(); i++) {
      final x = rnd.nextDouble() * size.width, y = rnd.nextDouble() * size.height;
      final h = 2 + rnd.nextDouble() * 3;
      blade.color = (rnd.nextBool() ? const Color(0xFF8FD65E) : const Color(0xFF1F5E1E)).withValues(alpha: 0.55);
      canvas.drawLine(Offset(x, y), Offset(x + (rnd.nextDouble() - 0.5) * 1.6, y - h), blade);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(TurfPainter oldDelegate) => oldDelegate.reveal != reveal;
}
