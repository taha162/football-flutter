// The opening's drawings, each a painter of one moment `t` (in seconds): the
// logo's player meeting the ball, the pitch drawn in light, the floodlights,
// the logo itself, and what falls or shines over them on an occasion.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../ui/logo.dart';
import 'logo_player.dart';
import 'opening_look.dart';

/// When things happen, in seconds: the hit (its sound and tap in the hand),
/// the logo in place, the way out begins, and the end.
class Beats {
  const Beats(this.hit, this.logo, this.out, this.end);

  final double hit, logo, out, end;

  static Beats of(OpeningScene scene) => switch (scene) {
    OpeningScene.pitch => const Beats(1.3, 1.3, 2.6, 3.1),
    OpeningScene.lights => const Beats(.62, .8, 2.2, 2.7),
    OpeningScene.pulse => const Beats(.28, .08, 1.45, 2),
    _ => const Beats(.95, 1.4, 2.5, 3),
  };
}

double _seg(double t, double a, double b, [Curve curve = Curves.easeInOutCubic]) => curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

double _mix(double a, double b, double t) => a + (b - a) * t;

/// Where the logo ends up on this screen, whatever the scene.
class Place {
  Place(this.size) : unit = math.min(size.width * .6, 250) / LogoMark.width, logo = Offset(size.width / 2, size.height * .4);

  final Size size;

  /// One of the logo's units, in pixels, and the logo's middle.
  final double unit;
  final Offset logo;

  double get half => LogoMark.height / 2 * unit;
  double get reach => size.bottomRight(Offset.zero).distance / 2;
}

/// The logo's badge: its square, band and circle, and the player with the ball.
void paintBadge(Canvas canvas, Offset centre, double unit, Color accent, Color ground) {
  canvas.save();
  canvas.translate(centre.dx, centre.dy);
  canvas.scale(unit);
  canvas.translate(-LogoMark.centre.dx, -LogoMark.centre.dy);
  paintLogoTile(canvas, accent: accent, ground: ground);
  canvas.restore();
}

/// The way into the app: a circle that opens from [from] onto what is behind,
/// with a rim of the accent colour that thins as it grows.
class Door {
  Door(this.place, this.from, this.start, double t, Beats beats) : p = ((t - beats.out) / (beats.end - beats.out)).clamp(0.0, 1.0);

  final Place place;
  final Offset from;
  final double start, p;

  Offset get centre => Offset.lerp(from, place.size.center(Offset.zero), Curves.easeInOut.transform(p))!;
  double get outer => _mix(start, place.reach * 1.12 + 40, Curves.easeInCubic.transform(p));

  /// What is behind shows inside this.
  double get inner => outer * _seg(p, .12, .8, Curves.easeOut) - (p >= 1 ? 0 : 1);
}

/// The player runs in, leaps, and meets the ball: that very moment is the
/// logo, and the view draws back until it is.
class KickPainter extends CustomPainter {
  KickPainter({required this.t, required this.look, required this.beats, required this.picture});

  final double t;
  final OpeningLook look;
  final Beats beats;

  /// The admins' own picture takes the logo's place once the ball is met.
  final bool picture;

  /// The run, the leap and the kick, to [Beats.hit].
  static const _keys = <(double, PlayerPose)>[
    (0, PlayerPose(body: -78, chest: -6, kickThigh: -112, kickShin: -62, standThigh: 58, standShin: 34, arm: 26, dx: 176, dy: 6)),
    (.17, PlayerPose(body: -76, chest: -4, kickThigh: -48, kickShin: -46, standThigh: -4, standShin: 78, arm: -26, dx: 104, dy: -3)),
    (.35, PlayerPose(body: -66, chest: 4, kickThigh: -112, kickShin: -58, standThigh: 36, standShin: 40, arm: 30, dx: 38, dy: 14)),
    (.52, PlayerPose(body: -52, chest: 8, kickThigh: -104, kickShin: -64, standThigh: 46, standShin: 26, arm: -16, dx: 14, dy: -12)),
    (.7, PlayerPose(body: -25, chest: 5, head: -6, kickThigh: -76, kickShin: -62, standThigh: 26, standShin: 14, arm: -12, dx: 3, dy: -22)),
    (.84, PlayerPose(body: -9, chest: 1, head: -3, kickThigh: -36, kickShin: -44, standThigh: 9, standShin: 4, arm: -4, dy: -9)),
    (.95, PlayerPose.kick),
  ];

  static PlayerPose poseAt(double t) {
    if (t <= 0) return _keys.first.$2;
    for (var i = 1; i < _keys.length; i++) {
      final (at, pose) = _keys[i];
      if (t >= at) continue;
      final (before, from) = _keys[i - 1];
      final u = (t - before) / (at - before);
      // Through the airborne poses without stopping; the step onto the ground settles.
      return PlayerPose.lerp(from, pose, i <= 2 ? Curves.easeInOut.transform(u) : u);
    }
    return PlayerPose.kick;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final place = Place(size);
    final accent = look.accent, ground = look.background;
    canvas.drawRect(Offset.zero & size, Paint()..color = ground);

    // The view: close on the pitch, then drawn back onto the whole logo.
    final back = _seg(t, beats.hit + .07, beats.logo + .12, Curves.linear);
    final close = math.min(size.width * 1.5, size.height * .68) / LogoMark.width * (1 + .05 * math.min(t, beats.hit));
    final unit = _mix(close, place.unit, const Cubic(.3, 1.25, .5, 1).transform(back));
    var centre = Offset.lerp(Offset(size.width * .5, size.height * .47), place.logo, Curves.easeOutCubic.transform(back))!;
    // The hit shakes it.
    final since = t - beats.hit;
    if (since > 0 && since < .3) {
      final fade = math.pow(1 - since / .3, 2) * 7;
      centre = centre.translate(math.sin(since * 95) * fade, math.cos(since * 80) * fade * .7);
    }
    Offset at(Offset p) => centre + (p - LogoMark.centre) * unit;

    final gone = picture ? _seg(t, beats.hit + .1, beats.logo, Curves.easeIn) : 0.0;
    final a = Paint()..color = accent.withValues(alpha: 1 - gone), g = Paint()..color = ground;

    if (back > 0 && !picture) {
      final q = Curves.easeOutQuart.transform(back);
      final far = place.reach * 1.1;
      final w = _mix(size.width * 3.2, LogoMark.width * unit, Curves.easeOutCubic.transform(back));
      final h = w * LogoMark.height / LogoMark.width;
      final square = RRect.fromRectAndRadius(
        Rect.fromCenter(center: centre, width: w, height: math.max(h, h * _mix(1.6, 1, q))),
        Radius.circular(LogoMark.corner / LogoMark.width * w),
      );
      canvas.save();
      canvas.clipRRect(square);
      canvas.drawRect(Rect.fromLTRB(0, 0, size.width, at(LogoMark.band.topLeft).dy), a);
      canvas.drawRect(Rect.fromLTRB(0, at(LogoMark.band.bottomLeft).dy, size.width, size.height), a);
      canvas.restore();
      canvas.drawCircle(centre, _mix(far, LogoMark.circle * unit, q), g);
    }

    if (t < beats.hit + .5) _pitchLine(canvas, at, unit, accent);

    // The player, and where the leg has just been.
    final out = _seg(t, beats.out, beats.out + .22, Curves.easeOut);
    final pose = out > 0 ? PlayerPose.lerp(PlayerPose.kick, const PlayerPose(body: 5, kickThigh: 30, kickShin: 5, standThigh: -6), out) : poseAt(t);
    if (since < .16 && t > .45) _swing(canvas, at, unit, accent, since);
    canvas.save();
    canvas.translate(centre.dx, centre.dy);
    canvas.scale(unit);
    canvas.translate(-LogoMark.centre.dx, -LogoMark.centre.dy);
    if (t > .1 && since < 0) {
      for (final (i, alpha) in const [.05, .09, .16].indexed) {
        canvas.drawPath(LogoPlayer.shape(poseAt(t - .075 + i * .025)), Paint()..color = accent.withValues(alpha: alpha));
      }
    }
    if (since >= 0 && out == 0) {
      if (gone < 1) canvas.drawPath(LogoShapes.playerOnly, a);
    } else if (gone < 1) {
      LogoPlayer.paint(canvas, pose, accent: accent, ground: ground);
    }
    canvas.restore();

    if (gone < 1 && t < beats.out) _ball(canvas, size, at, unit, a, since);
    if (since >= 0) _burst(canvas, at, unit, accent, since);
  }

  /// The ball waits in the middle of the screen (where the phone's own launch
  /// screen has it), goes up, and comes down onto the foot.
  void _ball(Canvas canvas, Size size, Offset Function(Offset) at, double unit, Paint paint, double since) {
    const waits = .06;
    if (since >= 0) {
      // Flattened by the foot, then round again.
      final squash = since < .22 ? math.sin(since / .22 * math.pi) * .26 : 0.0;
      canvas.save();
      final o = at(LogoMark.ball);
      canvas.translate(o.dx + squash * 10 * unit, o.dy);
      canvas.scale(1 - squash, 1 + squash * .6);
      _ballArt(canvas, LogoMark.ballRadius * unit, paint);
      canvas.restore();
      return;
    }
    final from = size.center(Offset.zero), to = at(LogoMark.ball);
    final p = ((t - waits) / (beats.hit - waits)).clamp(0.0, 1.0);
    // Thrown up and across: the top of the way is well above the player.
    final over = Offset(size.width * .86, to.dy - size.height * .46);
    Offset way(double p) => from * ((1 - p) * (1 - p)) + over * (2 * p * (1 - p)) + to * (p * p);
    double wide(double p) => _mix(launchBall, LogoMark.ballRadius * unit, Curves.easeIn.transform(p));
    for (var i = 5; i >= 1; i--) {
      final q = p - i * .035;
      if (q <= 0) continue;
      canvas.drawCircle(way(q), wide(q) * (1 - i * .13), Paint()..color = look.accent.withValues(alpha: .22 - i * .035));
    }
    canvas.save();
    canvas.translate(way(p).dx, way(p).dy);
    // The launch screen's plain ball turns into the logo's as it goes up, and
    // spins until the foot meets it, there as the logo has it.
    canvas.drawCircle(Offset.zero, wide(p), Paint()..color = look.background);
    canvas.drawCircle(Offset.zero, wide(p), Paint()..color = look.accent.withValues(alpha: 1 - _seg(p, .04, .3)));
    canvas.rotate((p - 1) * 9);
    _ballArt(canvas, wide(p), paint);
    canvas.restore();
  }

  /// The logo's ball about the canvas's origin.
  static void _ballArt(Canvas canvas, double radius, Paint paint) {
    canvas.scale(radius / LogoMark.ballRadius);
    canvas.translate(-LogoMark.ball.dx, -LogoMark.ball.dy);
    canvas.drawPath(LogoShapes.ball, paint);
  }

  /// The ball on the phone's launch screen (android launch_ball.xml, the iPhone's LaunchImage).
  static const launchBall = 12.0;

  /// The ground he runs on, and the dust where he leaves it.
  void _pitchLine(Canvas canvas, Offset Function(Offset) at, double unit, Color accent) {
    final seen = _seg(t, 0, .22, Curves.easeOut) * (1 - _seg(t, .5, .85));
    if (seen > 0) {
      final y = at(const Offset(0, 286)).dy, x = at(const Offset(190, 0)).dx;
      final long = 250 * unit * _seg(t, 0, .35, Curves.easeOut);
      canvas.drawLine(
        Offset(x - long, y),
        Offset(x + long, y),
        Paint()
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..shader = ui.Gradient.linear(
            Offset(x - long, y),
            Offset(x + long, y),
            [accent.withValues(alpha: 0), accent.withValues(alpha: .5 * seen), accent.withValues(alpha: 0)],
            [0, .5, 1],
          ),
      );
    }
    final dust = _seg(t, .4, .8, Curves.easeOut);
    if (dust > 0 && dust < 1) {
      for (var i = 0; i < 7; i++) {
        final side = (i - 3) / 3;
        final o = at(Offset(150 + side * (16 + 46 * dust), 283 - (10 + 9.0 * (i % 3)) * dust));
        canvas.drawCircle(o, (4.5 - (i % 3)) * unit * (1 - dust), Paint()..color = accent.withValues(alpha: .5 * (1 - dust)));
      }
    }
  }

  /// The arc the foot leaves behind it.
  void _swing(Canvas canvas, Offset Function(Offset) at, double unit, Color accent, double since) {
    final head = math.min(t, beats.hit);
    final tail = math.max(.5, head - .22 + math.max(0, since) * 1.35);
    if (tail >= head) return;
    const steps = 16;
    final outer = <Offset>[], inner = <Offset>[];
    for (var i = 0; i <= steps; i++) {
      final u = i / steps, now = _mix(tail, head, u);
      final o = at(LogoPlayer.foot(poseAt(now))), hips = at(const Offset(172, 194));
      final wide = 13 * unit * u;
      final toHips = (hips - o) / math.max(1, (hips - o).distance);
      outer.add(o - toHips * wide * .4);
      inner.add(o + toHips * wide);
    }
    final path = Path()..addPolygon([...outer, ...inner.reversed], true);
    canvas.drawPath(path, Paint()..color = accent.withValues(alpha: .38 * (1 - math.max(0, since) / .16)));
  }

  /// Where the ball was met: a ring, and lines thrown outwards.
  void _burst(Canvas canvas, Offset Function(Offset) at, double unit, Color accent, double since) {
    final p = since / .42;
    if (p >= 1) return;
    final o = at(const Offset(176, 112));
    final e = Curves.easeOutCubic.transform(p);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3 * (1 - p) + .5
      ..color = accent.withValues(alpha: 1 - p);
    canvas.drawCircle(o, (16 + 92 * e) * unit, line);
    for (var i = 0; i < 12; i++) {
      final way = Offset.fromDirection(i * math.pi / 6 + .2);
      canvas.drawLine(o + way * unit * (30 + 74 * e), o + way * unit * (30 + 74 * e + 26 * (1 - p)), line);
    }
  }

  @override
  bool shouldRepaint(KickPainter old) => old.t != t || old.look != look;
}

/// The pitch seen from above, drawn in light; a ball's run ends where the logo opens.
class PitchPainter extends CustomPainter {
  PitchPainter({required this.t, required this.look, required this.beats});

  final double t;
  final OpeningLook look;
  final Beats beats;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, lime = look.accent;
    final end = Place(size).logo;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = ui.Gradient.radial(end, size.longestSide * .6, [Color.alphaBlend(lime.withValues(alpha: .14), look.background), look.background]),
    );
    final lines = _seg(t, 0, 1), run = _seg(t, .4, beats.hit), fade = 1 - _seg(t, beats.logo - .1, beats.logo + .3);
    final faint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = lime.withValues(alpha: .2 * fade + .07);
    final r = Rect.fromLTRB(w * .08, end.dy - h * .32, w * .92, end.dy + h * .32);
    final pitch = Path()
      ..addRect(r)
      ..moveTo(r.left, r.center.dy)
      ..lineTo(r.right, r.center.dy)
      ..addOval(Rect.fromCircle(center: r.center, radius: w * .17))
      ..addRect(Rect.fromLTRB(r.left + r.width * .22, r.top, r.right - r.width * .22, r.top + r.height * .14))
      ..addRect(Rect.fromLTRB(r.left + r.width * .22, r.bottom - r.height * .14, r.right - r.width * .22, r.bottom));
    for (final m in pitch.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * lines), faint);
    }
    // The ball's run: from low on the wing, curving to the centre spot.
    final path = Path()
      ..moveTo(w * .5, h * .5)
      ..cubicTo(w * .98, h * .72, w * .95, h * .3, w * .3, end.dy + h * .06)
      ..cubicTo(w * .1, end.dy - h * .02, w * .3, end.dy - h * .1, end.dx, end.dy);
    final m = path.computeMetrics().first;
    if (run > 0 && fade > 0) {
      final drawn = m.extractPath(m.length * math.max(0, run - .55), m.length * run);
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      for (final (wide, alpha) in const [(12.0, .1), (7.0, .2), (3.2, 1.0)]) {
        canvas.drawPath(
          drawn,
          line
            ..strokeWidth = wide
            ..color = lime.withValues(alpha: alpha * fade),
        );
      }
    }
    if (fade > 0) {
      final tip = m.getTangentForOffset(m.length * run)!.position;
      canvas.drawCircle(tip, _mix(KickPainter.launchBall, 9, run), Paint()..color = lime.withValues(alpha: fade));
    }
    for (var i = 0; i < 2; i++) {
      final p = _seg(t, beats.hit + i * .14, beats.hit + .6 + i * .14, Curves.easeOut);
      if (p <= 0 || p >= 1) continue;
      canvas.drawCircle(
        end,
        12 + w * .42 * p,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = lime.withValues(alpha: (1 - p) * .8),
      );
    }
  }

  @override
  bool shouldRepaint(PitchPainter old) => old.t != t || old.look != look;
}

/// A dark ground: the floodlights come on, bank by bank, and find the logo.
class LightsPainter extends CustomPainter {
  LightsPainter({required this.t, required this.look, required this.beats});

  final double t;
  final OpeningLook look;
  final Beats beats;

  /// How lit a bank is: it flickers before it holds.
  static double _on(double t, double at) {
    final s = t - at;
    if (s < 0) return 0;
    if (s < .05) return .8;
    if (s < .1) return .15;
    if (s < .14) return .9;
    if (s < .18) return .4;
    return 1;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, lime = look.accent;
    final logo = Place(size).logo;
    canvas.drawRect(Offset.zero & size, Paint()..color = look.background);
    final left = _on(t, .18), right = _on(t, .4), all = _on(t, beats.hit);
    // The ball waits in the middle until the first lights.
    final ball = 1 - _seg(t, .08, .22);
    if (ball > 0) canvas.drawCircle(size.center(Offset.zero), KickPainter.launchBall * ball, Paint()..color = lime);

    for (final (x, lit) in [(w * .13, left), (w * .87, right)]) {
      if (lit <= 0) continue;
      final top = Offset(x, h * .115), aim = (logo - top) / (logo - top).distance;
      final across = Offset(-aim.dy, aim.dx);
      final far = top + aim * h * .62;
      final beam = Path()..addPolygon([top + across * 26, top - across * 26, far - across * w * .42, far + across * w * .42], true);
      canvas.drawPath(
        beam,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(top, far, [Color.lerp(lime, const Color(0xFFFFFFFF), .55)!.withValues(alpha: .3 * lit), lime.withValues(alpha: 0)]),
      );
      canvas.drawLine(
        top.translate(0, 30),
        Offset(x, h * .32),
        Paint()
          ..strokeWidth = 3
          ..color = const Color(0xFFFFFFFF).withValues(alpha: .1),
      );
      for (var row = 0; row < 3; row++) {
        for (var col = 0; col < 4; col++) {
          final o = top.translate((col - 1.5) * 15, (row - 1) * 15);
          canvas.drawCircle(o, 9, Paint()..color = lime.withValues(alpha: .22 * lit));
          canvas.drawCircle(o, 4.6, Paint()..color = Color.lerp(lime, const Color(0xFFFFFFFF), .75)!.withValues(alpha: lit));
        }
      }
    }
    if (all > 0) {
      canvas.drawCircle(logo, w * .75, Paint()..shader = ui.Gradient.radial(logo, w * .75, [lime.withValues(alpha: .2 * all), lime.withValues(alpha: 0)]));
      // The pitch under the lights.
      final lines = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = lime.withValues(alpha: .24 * all);
      final y = h * .8;
      canvas.drawLine(Offset(0, y), Offset(w, y), lines);
      canvas.drawOval(Rect.fromCenter(center: Offset(w / 2, h * .93), width: w * .9, height: h * .13), lines);
      canvas.drawLine(Offset(w / 2, y), Offset(w / 2, h), lines);
    }
  }

  @override
  bool shouldRepaint(LightsPainter old) => old.t != t || old.look != look;
}

/// Only the ground, and a ring as the logo lands.
class PulsePainter extends CustomPainter {
  PulsePainter({required this.t, required this.look, required this.beats});

  final double t;
  final OpeningLook look;
  final Beats beats;

  @override
  void paint(Canvas canvas, Size size) {
    final place = Place(size);
    canvas.drawRect(Offset.zero & size, Paint()..color = look.background);
    final p = _seg(t, beats.hit, beats.hit + .6, Curves.easeOut);
    if (p <= 0 || p >= 1) return;
    final grow = 1 + .5 * p;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: place.logo, width: LogoMark.width * place.unit * grow, height: LogoMark.height * place.unit * grow),
        Radius.circular(LogoMark.corner * place.unit * grow),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * (1 - p) + .5
        ..color = look.accent.withValues(alpha: 1 - p),
    );
  }

  @override
  bool shouldRepaint(PulsePainter old) => old.t != t || old.look != look;
}

/// Over the scene from when the logo lands: an occasion's colours and lights.
class EffectPainter extends CustomPainter {
  EffectPainter({required this.t, required this.look, required this.from});

  final double t, from;
  final OpeningLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final s = t - from;
    if (s <= 0) return;
    switch (look.effect) {
      case OpeningEffect.none:
        break;
      case OpeningEffect.confetti:
        _paper(canvas, size, s, [look.accent, const Color(0xFFFFFFFF), const Color(0xFFFFC83D), const Color(0xFF37C6FF), const Color(0xFFFF5D8F)]);
      case OpeningEffect.iraq:
        _paper(canvas, size, s, const [Color(0xFFCE1126), Color(0xFFFFFFFF), Color(0xFF007A3D), Color(0xFFCE1126), Color(0xFF2A2A2A)]);
      case OpeningEffect.fireworks:
        _fireworks(canvas, size, s);
      case OpeningEffect.ramadan:
        _ramadan(canvas, size, s);
    }
  }

  void _paper(Canvas canvas, Size size, double s, List<Color> colours) {
    final random = math.Random(7);
    final place = Place(size);
    for (var i = 0; i < 90; i++) {
      final way = -math.pi / 2 + (random.nextDouble() - .5) * 2.7;
      final speed = size.height * (.55 + random.nextDouble() * .75);
      final slow = (1 - math.exp(-2.2 * s)) / 2.2; // the air holds it back
      final x = place.logo.dx + math.cos(way) * speed * slow + math.sin(s * 5 + i) * 7;
      final y = place.logo.dy + math.sin(way) * speed * slow + size.height * .34 * s * s;
      final turn = s * (4 + random.nextDouble() * 7) + i;
      final wide = 5.5 + random.nextDouble() * 5, tall = 8 + random.nextDouble() * 6;
      if (y > size.height + 20) continue;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(turn * .6);
      canvas.scale(1, math.cos(turn).abs() * .85 + .15); // turning over as it falls
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: wide, height: tall), const Radius.circular(1.6)),
        Paint()..color = colours[i % colours.length],
      );
      canvas.restore();
    }
  }

  void _fireworks(Canvas canvas, Size size, double s) {
    const bursts = [(.0, .2, .17, 1.0), (.22, .8, .13, .85), (.45, .5, .08, .7), (.7, .15, .66, .8), (.86, .86, .62, .95), (1.1, .3, .1, .9)];
    for (final (b, (at, x, y, big)) in bursts.indexed) {
      final p = (s - at) / .95;
      if (p <= 0 || p >= 1) continue;
      final o = Offset(size.width * x, size.height * y);
      final colour = [look.accent, const Color(0xFFFFC83D), const Color(0xFFFFFFFF), const Color(0xFFFF6B8B)][b % 4];
      final e = Curves.easeOutCubic.transform(p), long = size.width * .3 * big;
      for (var i = 0; i < 20; i++) {
        final way = Offset.fromDirection(i * math.pi / 10 + b, long * (i.isEven ? 1 : .68));
        final fall = Offset(0, 34 * p * p);
        canvas.drawLine(
          o + way * math.max(0, e - .22) + fall,
          o + way * e + fall,
          Paint()
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 2.6 * (1 - p) + .4
            ..color = colour.withValues(alpha: 1 - p * p),
        );
      }
    }
  }

  void _ramadan(Canvas canvas, Size size, double s) {
    final seen = _seg(s, 0, .5, Curves.easeOut), w = size.width, h = size.height;
    final random = math.Random(3);
    for (var i = 0; i < 34; i++) {
      final o = Offset(random.nextDouble() * w, random.nextDouble() * h * .94);
      final glow = .35 + .65 * (.5 + .5 * math.sin(s * (2 + random.nextDouble() * 3) + i));
      final r = 1.2 + random.nextDouble() * 2.6;
      final star = Path()
        ..moveTo(o.dx, o.dy - r * 2)
        ..quadraticBezierTo(o.dx, o.dy, o.dx + r * 2, o.dy)
        ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy + r * 2)
        ..quadraticBezierTo(o.dx, o.dy, o.dx - r * 2, o.dy)
        ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy - r * 2);
      canvas.drawPath(star, Paint()..color = look.accent.withValues(alpha: glow * seen * .8));
    }
    // The crescent.
    final moon = Offset(w * .76, h * .13 - 24 * (1 - seen)), r = w * .085;
    final crescent = Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: moon, radius: r)),
      Path()..addOval(Rect.fromCircle(center: moon.translate(-r * .42, -r * .18), radius: r * .84)),
    );
    canvas.drawPath(crescent, Paint()..color = look.accent.withValues(alpha: seen));
    for (final (i, (x, long)) in const [(.14, .2), (.3, .12)].indexed) {
      _lantern(canvas, Offset(w * x, 0), h * long * seen, w * .062, math.sin(s * 2 + i * 1.7) * .06);
    }
  }

  /// A lantern on its chain, swinging.
  void _lantern(Canvas canvas, Offset from, double chain, double r, double swing) {
    canvas.save();
    canvas.translate(from.dx, from.dy);
    canvas.rotate(swing);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeJoin = StrokeJoin.round
      ..color = look.accent;
    canvas.drawLine(Offset.zero, Offset(0, chain), line);
    canvas.translate(0, chain + r * 1.6);
    canvas.drawCircle(
      Offset.zero,
      r * 2.6,
      Paint()..shader = ui.Gradient.radial(Offset.zero, r * 2.6, [look.accent.withValues(alpha: .34), look.accent.withValues(alpha: 0)]),
    );
    final body = Path()
      ..moveTo(-r * .55, -r)
      ..lineTo(r * .55, -r)
      ..lineTo(r, 0)
      ..lineTo(r * .55, r * 1.15)
      ..lineTo(-r * .55, r * 1.15)
      ..lineTo(-r, 0)
      ..close();
    canvas.drawPath(body, Paint()..color = look.accent.withValues(alpha: .28));
    canvas.drawPath(body, line);
    canvas.drawLine(Offset(0, -r), Offset(0, r * 1.15), line);
    canvas.drawPath(
      Path()
        ..moveTo(-r * .62, -r)
        ..quadraticBezierTo(0, -r * 2.1, r * .62, -r)
        ..close(),
      Paint()..color = look.accent,
    );
    canvas.drawLine(Offset(-r * .4, r * 1.4), Offset(r * .4, r * 1.4), line..strokeWidth = 3);
    canvas.restore();
  }

  @override
  bool shouldRepaint(EffectPainter old) => old.t != t || old.look != look;
}
