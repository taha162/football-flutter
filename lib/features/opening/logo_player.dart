// The player and the ball of the logo, able to move: the logo's own outline
// (public/brand/al-malab-mark.svg on the site), bent at its joints. At
// [PlayerPose.kick] every joint is at rest and the drawing is the logo itself.
import 'dart:math' as math;
import 'dart:ui';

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

/// The logo's measures (its own units: 350 × 346).
abstract final class LogoMark {
  static const width = 350.125, height = 346.066;
  static const corner = 74.965;
  static const centre = Offset(175.0625, 173.0312);
  static const circle = 122.2891;
  static const band = Rect.fromLTRB(0, 148.752, width, 202.725);
  static const ball = Offset(186.6, 114.2);
  static const ballRadius = 14.7;
}

const _hips = Offset(172, 194);

/// One point of the outline, and how much each joint moves it (0 to 1).
class _Vertex {
  _Vertex(this.at, {required bool hole}) {
    final x = at.dx, y = at.dy;
    final kickLeg = x < 198 && y < 186;
    if (kickLeg) {
      thigh = _ease((184 - y) / 24);
      shin = _ease((158 - y) / 18);
      foot = _ease((123 - y) / 9);
    }
    final standLeg = !kickLeg && x < 170;
    if (standLeg) {
      sThigh = _ease((166 - x) / 24);
      if (x < 146) sShin = _ease((y - 200) / 12);
      if (x < 146) sFoot = _ease((y - 226) / 8);
    }
    chest = kickLeg ? 0 : _ease((x - 174) / 26);
    if (x > 203 && y < 188 && !hole) head = _ease((188 - y) / 8);
    // The arm: from the shoulder down to the hand, not the ribs beside it.
    final along = (x - 224) * -.485 + (y - 196) * .874;
    if (x > 190 && !hole && !(x < 207.6 && y < 217.4)) arm = _ease((along - 6) / 22);
  }

  final Offset at;
  double thigh = 0, shin = 0, foot = 0, sThigh = 0, sShin = 0, sFoot = 0, chest = 0, head = 0, arm = 0;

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

abstract final class LogoPlayer {
  static const _hipKick = Offset(176, 184), _kneeKick = Offset(167, 150), _ankleKick = Offset(157, 119);
  static const _hipStand = Offset(166, 200), _kneeStand = Offset(131, 201), _ankleStand = Offset(133, 230);
  static const _spine = Offset(184, 199), _neck = Offset(216, 187), _shoulder = Offset(224, 196);

  static final List<List<_Vertex>> _outline = _read();

  /// The end of the kicking foot, in this pose.
  static Offset foot(PlayerPose p) => _bend(_toe, p);
  static final _toe = _Vertex(const Offset(163, 102), hole: false);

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
    if (v.arm > 0) o = _turn(o, _shoulder, p.arm * v.arm);
    if (v.chest > 0) o = _turn(o, _spine, p.chest * v.chest);
    o = _turn(o, _hips, p.body);
    return o.translate(p.dx, p.dy);
  }

  /// The player in this pose, in the logo's units (the ball apart): the whole
  /// figure, and the gaps cut into it, drawn over it in the ground's colour
  /// (so a leg crossing the other stays whole).
  static ({Path figure, Path gaps}) paths(PlayerPose pose) {
    final figure = Path(), gaps = Path();
    for (final (i, part) in _outline.indexed) {
      (i == 0 ? figure : gaps).addPolygon([for (final v in part) _bend(v, pose)], true);
    }
    return (figure: figure, gaps: gaps);
  }

  /// The logo itself, made once.
  static final atRest = paths(PlayerPose.kick);

  /// The logo's outline as points: its curves cut fine, its long sides too, so they can bend.
  static List<List<_Vertex>> _read() {
    final parts = <List<Offset>>[];
    var p = Offset.zero;
    for (final m in RegExp(r'([MCL])([^MCLZ]*)').allMatches(_d)) {
      final n = [for (final x in m[2]!.trim().split(RegExp(r'\s+'))) double.parse(x)];
      if (m[1] == 'M') {
        p = Offset(n[0], n[1]);
        parts.add([p]);
      } else if (m[1] == 'L') {
        p = Offset(n[0], n[1]);
        parts.last.add(p);
      } else {
        for (var i = 0; i + 5 < n.length; i += 6) {
          final a = Offset(n[i], n[i + 1]), b = Offset(n[i + 2], n[i + 3]), c = Offset(n[i + 4], n[i + 5]);
          final length = (a - p).distance + (b - a).distance + (c - b).distance;
          final cuts = math.sqrt(length * 1.4).ceil().clamp(1, 24);
          for (var k = 1; k <= cuts; k++) {
            final t = k / cuts, u = 1 - t;
            parts.last.add(p * (u * u * u) + a * (3 * u * u * t) + b * (3 * u * t * t) + c * (t * t * t));
          }
          p = c;
        }
      }
    }
    return [
      for (final (i, part) in parts.indexed)
        // The ball is drawn on its own: it flies.
        if (!part.every((o) => (o - LogoMark.ball).distance < 17))
          [
            for (var k = 0; k < part.length; k++) ...[
              _Vertex(part[k], hole: i > 0),
              for (final o in _between(part[k], part[(k + 1) % part.length])) _Vertex(o, hole: i > 0),
            ],
          ],
    ];
  }

  static Iterable<Offset> _between(Offset a, Offset b) sync* {
    final cuts = (b - a).distance ~/ 3;
    for (var k = 1; k <= cuts; k++) {
      yield Offset.lerp(a, b, k / (cuts + 1))!;
    }
  }

  static const _d =
      'M117.8 245.9C112.8 243.6 114 235.5 120 231.7C125.3 228.3 125 228.9 125 220.1C125.1 197.2 125.5 196.4 142.1 190.9C147.3 189.1 162 183.2 162.6 '
      '182.6C164.2 181.0 162.1 169.0 157.7 153.5C155.2 144.9 152.4 135.0 151.5 131.7C150 125.9 149.8 125.5 148.2 124.5C143.8 121.9 143.1 111.5 147.2 '
      '108.8C147.9 108.3 149 107.1 149.7 106.1C153 101.1 157.1 98.9 162.4 99.1C165.8 99.3 165.8 99.3 166 102.9C166.1 105.8 165.9 107.0 164.8 109.6C161.4 '
      '117.9 161.1 116.2 170.7 140.4C177 156.2 179.5 162.0 180.1 162.0C181.3 162.0 182.4 163.5 182.8 165.5C183.3 167.8 186.4 176.2 187.9 179.1C189.2 '
      '181.9 194.3 183.1 200.9 182.2C204.3 181.8 204.3 181.8 204.1 178.7C203.9 173.0 207.7 167.5 214.1 164.2C215.5 163.6 216.6 162.8 216.6 162.5C216.6 '
      '159.8 224.3 158.2 226.3 160.5C226.8 161.1 227.8 161.5 228.6 161.5C234 161.5 238.4 176.2 234.3 181.0C233.6 181.8 232.8 183.2 232.5 184.0C232.1 '
      '185.1 231.4 185.8 230.2 186.3C228.7 186.9 228.5 187.2 228.8 188.4C228.9 189.2 229.3 191.0 229.6 192.5C230.9 198.8 228.6 210.1 225.3 213.5C224.4 '
      '214.5 223.1 216.4 222.4 217.8C220.3 222.0 213.3 231.0 207.7 236.6C206.6 237.6 205.5 238.8 205.2 239.3C204.2 240.5 199.4 240.3 197.5 239.0C194.5 '
      '236.8 193.7 232.0 195.8 228.3C197.1 226.2 197.7 225.7 201.1 224.4C202.9 223.7 205.7 220.8 207.7 217.5C208.7 216.0 208.7 216.0 207.3 216.4C203.7 '
      '217.4 191.6 216.7 183.1 215.1C177.2 214.0 173.4 213.5 169.7 213.5C165.2 213.5 164.4 213.4 163.6 212.5C162.6 211.6 162.1 211.6 155.4 211.9C151.4 '
      '212.0 147.9 212.0 147.4 211.7C147 211.5 145.4 211.4 143.9 211.5C141.3 211.6 141.3 211.6 140.4 220.5C139.7 227.2 139.6 229.6 140 230.7C142 235.7 '
      '140.1 240.7 136 241.6C134.8 241.9 132 243.0 129.8 244.1C125.2 246.5 120.6 247.1 117.8 245.9ZM133.1 224.9C133.1 222.6 133.3 219.5 133.5 '
      '217.9C133.9 215.0 133.9 215.0 132.2 215.0C130.3 215.0 129.7 217.0 130.3 222.7C131 230.1 133 231.7 133.1 224.9ZM206.8 210.0C208.5 209.3 209.9 '
      '208.4 210 208.0C210 207.6 212.1 205.2 214.5 202.8C220.7 196.4 220.9 196.0 217.2 196.0C214.9 196.0 213.8 195.8 212.5 194.9C209.5 192.9 209.6 192.9 '
      '209.6 194.5C209.6 195.6 209.8 196.0 210.4 196.0C211.1 196.0 211.2 196.6 211 199.7C210.8 204.2 209.1 207.0 206.6 207.0C205.8 207.0 205.1 207.4 '
      '204.9 207.8C204.5 208.9 202.6 209.9 199.6 210.8C196.8 211.6 196.8 211.6 200.3 211.4C202.5 211.3 205 210.7 206.8 210.0ZM134 208.0C134 206.9 134.3 '
      '206.4 135 206.2C135.8 206.0 136 205.5 136 204.2C136 202.6 137.2 200.2 138.3 199.4C139.4 198.6 137.9 199.1 135.6 200.3C131.2 202.5 129.1 209.5 '
      '132.8 209.5C133.9 209.5 134 209.3 134 208.0ZM165.1 205.5C169.6 205.0 173.6 204.6 173.9 204.5C174.3 204.5 174.6 204.1 174.6 203.5C174.6 202.1 '
      '168.5 202.4 159.3 204.3C156 205.0 152.4 205.5 151.3 205.6C149.6 205.6 149.5 205.7 150.6 206.0C152.6 206.7 156.4 206.6 165.1 205.5ZM191.5 '
      '203.7C196.2 202.9 198.3 202.0 199.2 200.5C199.6 199.8 200.4 199.5 201.7 199.5C204.1 199.5 204.2 199.3 203.8 193.9C203.5 189.3 203.5 189.3 200.3 '
      '189.8C197.1 190.2 197.1 190.2 197.1 192.1C197.1 194.6 189.2 198.6 181.9 199.8C179.9 200.1 179.8 200.5 180.4 203.5C180.7 205.3 182.4 205.4 191.5 '
      '203.7ZM157.3 198.5C159 198.2 160.8 197.9 161.4 197.8C162.1 197.6 162.9 196.6 163.8 194.9C164.5 193.5 165.4 191.8 165.9 191.1C166.7 190.0 165.9 '
      '190.2 157.4 193.5C156.6 193.8 155.1 194.0 154 194.0C151.9 194.0 151.9 194.0 152.3 196.1C152.8 199.4 152.6 199.3 157.3 198.5ZM174.6 196.1C174.6 '
      '195.3 175.3 195.0 178.5 194.4C182.9 193.5 190.4 190.6 189.7 190.1C188.8 189.2 181.6 187.4 180.5 187.7C179 188.1 172.5 193.4 171.1 195.5C170 197.0 '
      '170 197.0 172.3 197.0C174.2 197.0 174.6 196.9 174.6 196.1ZM216.4 187.4C215.4 185.2 215.2 185.0 213.6 185.0C211.8 185.1 211.8 185.1 214.5 '
      '187.6C217.6 190.6 217.9 190.6 216.4 187.4ZM176.8 181.8C177.9 181.1 179.3 180.5 179.9 180.5C181.1 180.5 181.3 180.2 180.8 178.9C180.5 178.2 180.3 '
      '178.2 178.7 178.9C176.3 179.9 172.4 179.6 172.1 178.3C172 177.8 171.5 176.7 171 175.8C170.1 174.3 170.1 174.3 170.1 177.3C170.1 183.1 172.3 184.5 '
      '176.8 181.8ZM173 163.8C173.2 163.6 167.1 148.4 166.6 147.9C166 147.3 163.1 148.9 163.1 149.7C163.1 150.3 167.2 164.8 167.8 166.4C168 167.0 169.8 '
      '166.1 173 163.8ZM164.4 141.8C164.4 141.8 163.1 138.5 161.5 134.5C159.9 130.5 158.6 127.5 158.6 127.7C158.6 127.9 159.2 130.3 160.1 133.1C160.9 '
      '135.9 161.6 139.1 161.6 140.4C161.6 142.4 162.7 143.0 164.4 141.8ZM179.3 127.3C169.3 122.6 169.3 106.1 179.2 100.9C182.2 99.3 190.8 99.3 193.9 '
      '100.9C203.6 105.9 203.7 122.4 194 127.2C190.3 129.1 183.1 129.1 179.3 127.3ZM153.4 117.3C153.4 117.3 153.6 116.5 153.7 115.6C154.1 113.9 153.6 '
      '113.5 152.6 114.8C152.2 115.2 151.5 115.5 151 115.5C149.9 115.5 149.9 115.7 150.6 117.1C151 117.9 152.7 118.1 153.4 117.3Z ';
}
