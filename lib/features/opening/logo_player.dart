// The player and the ball of the logo, able to move: the logo's own lines
// (ui/logo.dart), bent at the joints. At [PlayerPose.kick] every joint is at
// rest and the drawing is the logo itself.
import 'dart:math' as math;
import 'dart:ui';

import '../../ui/logo.dart';

/// The joints' turns, in degrees (clockwise), from where the logo has them.
class PlayerPose {
  const PlayerPose({
    this.body = 0,
    this.chest = 0,
    this.head = 0,
    this.arm = 0,
    this.kickThigh = 0,
    this.kickShin = 0,
    this.kickFoot = 0,
    this.standThigh = 0,
    this.standShin = 0,
    this.standFoot = 0,
    this.dx = 0,
    this.dy = 0,
  });

  /// The logo: the ball just met.
  static const kick = PlayerPose();

  /// The whole player, turned about the hips; [dx] and [dy] move them (in the logo's units).
  final double body, dx, dy;
  final double chest, head, arm;
  final double kickThigh, kickShin, kickFoot;
  final double standThigh, standShin, standFoot;

  static PlayerPose lerp(PlayerPose a, PlayerPose b, double t) {
    double l(double x, double y) => x + (y - x) * t;
    return PlayerPose(
      body: l(a.body, b.body),
      chest: l(a.chest, b.chest),
      head: l(a.head, b.head),
      arm: l(a.arm, b.arm),
      kickThigh: l(a.kickThigh, b.kickThigh),
      kickShin: l(a.kickShin, b.kickShin),
      kickFoot: l(a.kickFoot, b.kickFoot),
      standThigh: l(a.standThigh, b.standThigh),
      standShin: l(a.standShin, b.standShin),
      standFoot: l(a.standFoot, b.standFoot),
      dx: l(a.dx, b.dx),
      dy: l(a.dy, b.dy),
    );
  }
}

const _hips = Offset(172, 194);

/// What a line of the drawing belongs to.
enum _Limb { farArm, kickLeg, standLeg, shorts, torso, head, nearArm }

/// One point of a line, and how much each joint moves it (0 to 1).
class _Vertex {
  _Vertex(this.at, _Limb limb) {
    final x = at.dx, y = at.dy;
    if (limb == _Limb.kickLeg || (limb == _Limb.shorts && y < 184)) {
      thigh = _ease((184 - y) / 24);
      shin = _ease((158 - y) / 18);
      foot = _ease((123 - y) / 9);
    } else if (limb == _Limb.standLeg || limb == _Limb.shorts) {
      sThigh = _ease((166 - x) / 24);
      if (x < 146) {
        sShin = _ease((y - 200) / 12);
        sFoot = _ease((y - 226) / 8);
      }
    }
    chest = switch (limb) {
      _Limb.torso || _Limb.head => _ease((x - 174) / 26),
      _Limb.farArm => 1,
      _ => 0,
    };
    if (limb == _Limb.head) head = _ease((188 - y) / 8);
    if (limb == _Limb.farArm) far = 1;
    if (limb == _Limb.nearArm) near = 1;
  }

  final Offset at;
  double thigh = 0, shin = 0, foot = 0, sThigh = 0, sShin = 0, sFoot = 0, chest = 0, head = 0, far = 0, near = 0;

  static double _ease(double t) {
    final c = t.clamp(0.0, 1.0);
    return c * c * (3 - 2 * c);
  }
}

Offset _turn(Offset p, Offset about, double degrees) {
  if (degrees == 0) return p;
  final a = degrees * math.pi / 180, c = math.cos(a), s = math.sin(a);
  final d = p - about;
  return Offset(about.dx + d.dx * c - d.dy * s, about.dy + d.dx * s + d.dy * c);
}

/// A patch of the player closed by the logo's lines (a shoe, a sleeve…), with
/// the strokes drawn on it. Painted from the far side to the near one, each
/// covers what is behind it, so limbs cross without showing through.
class _Patch {
  _Patch(_Limb limb, int edge, [List<List<int>> marks = const []]) : edge = _Bent(limb, [edge]), marks = [for (final m in marks) _Bent(limb, m)];

  final _Bent edge;
  final List<_Bent> marks;
}

/// Lines that move with a limb, as one shape.
class _Bent {
  _Bent(_Limb limb, List<int> lines)
    : lines = [
        for (final i in lines) (LogoShapes.playerLines[i], [for (final o in LogoShapes.playerLines[i].points) _Vertex(o, limb)]),
      ];

  final List<(LogoLine, List<_Vertex>)> lines;

  Path in_(PlayerPose pose) {
    final path = Path();
    for (final (line, points) in lines) {
      line.addTo(path, [for (final v in points) LogoPlayer._bend(v, pose)]);
    }
    return path;
  }
}

abstract final class LogoPlayer {
  static const _hipKick = Offset(176, 184), _kneeKick = Offset(167, 150), _ankleKick = Offset(157, 119);
  static const _hipStand = Offset(166, 200), _kneeStand = Offset(131, 201), _ankleStand = Offset(133, 230);
  static const _spine = Offset(184, 199), _neck = Offset(216, 187), _farSleeve = Offset(219.5, 211.5), _nearSleeve = Offset(177.5, 204);

  /// How thick the logo's lines are, in its units.
  static const _thick = 1.15;

  static final List<_Patch> _patches = [
    for (final i in const [16, 12, 13, 14, 15]) _Patch(_Limb.farArm, i),
    _Patch(_Limb.kickLeg, 3),
    _Patch(_Limb.kickLeg, 2, [
      [40],
    ]),
    _Patch(_Limb.kickLeg, 4, [
      [42],
    ]),
    _Patch(_Limb.kickLeg, 5),
    _Patch(_Limb.standLeg, 7),
    _Patch(_Limb.standLeg, 8, [
      [48],
    ]),
    _Patch(_Limb.standLeg, 9, [
      [46],
    ]),
    _Patch(_Limb.standLeg, 10),
    _Patch(_Limb.shorts, 6, [
      [20, 21, 22],
      [24, 25],
      [50],
      [52],
    ]),
    _Patch(_Limb.torso, 17, [
      [54],
      [56],
      [58],
      [60],
      [62],
    ]),
    _Patch(_Limb.head, 1),
    _Patch(_Limb.head, 18, [
      [64],
      [66],
      [68],
      [70],
      [72],
      [74],
    ]),
    _Patch(_Limb.nearArm, 11),
  ];

  /// The end of the kicking foot, in this pose.
  static Offset foot(PlayerPose p) => _bend(_toe, p);
  static final _toe = _Vertex(const Offset(163, 102), _Limb.kickLeg);

  static Offset _bend(_Vertex v, PlayerPose p) {
    var o = v.at;
    // From the ends of the limbs inwards, each about its joint where the logo has it.
    if (v.foot > 0) o = _turn(o, _ankleKick, p.kickFoot * v.foot);
    if (v.shin > 0) o = _turn(o, _kneeKick, p.kickShin * v.shin);
    if (v.thigh > 0) o = _turn(o, _hipKick, p.kickThigh * v.thigh);
    if (v.sFoot > 0) o = _turn(o, _ankleStand, p.standFoot * v.sFoot);
    if (v.sShin > 0) o = _turn(o, _kneeStand, p.standShin * v.sShin);
    if (v.sThigh > 0) o = _turn(o, _hipStand, p.standThigh * v.sThigh);
    if (v.head > 0) o = _turn(o, _neck, p.head * v.head);
    if (v.far > 0) o = _turn(o, _farSleeve, p.arm);
    // The arms go opposite ways, as in a run.
    if (v.near > 0) o = _turn(o, _nearSleeve, p.arm * -.8);
    if (v.chest > 0) o = _turn(o, _spine, p.chest * v.chest);
    o = _turn(o, _hips, p.body);
    return o.translate(p.dx, p.dy);
  }

  /// The player in this pose, in the logo's units (the ball apart): his lines,
  /// and the ground's colour between them.
  static void paint(Canvas canvas, PlayerPose pose, {required Color accent, required Color ground}) {
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = _thick * 2
      ..color = accent;
    final inside = Paint()..color = ground, mark = Paint()..color = accent;
    for (final patch in _patches) {
      final path = patch.edge.in_(pose);
      canvas.drawPath(path, edge);
      canvas.drawPath(path, inside);
      for (final m in patch.marks) {
        canvas.drawPath(m.in_(pose), mark);
      }
    }
  }

  /// Only his shape, for the trail behind him.
  static Path shape(PlayerPose pose) {
    final path = Path();
    for (final patch in _patches) {
      path.addPath(patch.edge.in_(pose), Offset.zero);
    }
    return path;
  }
}
