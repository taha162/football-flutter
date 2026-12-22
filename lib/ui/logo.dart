// The owner's logo, exactly as they drew it (logo_art.dart): the tile with the
// player, the name, the slogan and the web address.
import 'package:material_ui/material_ui.dart';

import 'logo_art.dart';

/// The logo's colours.
const logoLime = Color(0xFFBAFF1B), logoInk = Color(0xFF0C0E0B);

/// The logo's measures (its own units: the tile is 350 × 346).
abstract final class LogoMark {
  static const width = 350.125, height = 346.066;
  static const corner = 74.965;
  static const centre = Offset(175.0625, 173.0312);
  static const circle = 122.2891;
  static const band = Rect.fromLTRB(0, 143.917, width, 207.738);
  static const ball = Offset(186.509, 114.26);
  static const ballRadius = 12.433;

  /// The whole logo, down to the web address.
  static const wholeHeight = 484.0;
  static const whole = Size(width, wholeHeight);

  /// The name, and where the slogan starts and ends under it.
  static const name = Rect.fromLTRB(19.2, 366.44, 330.97, 431.4);
  static const sloganTop = 434.0, sloganBottom = 463.5;

  /// Which lines of the player's drawing are the ball's.
  static bool ofBall(int line) => (line >= 27 && line <= 39) || line == 44 || line == 45;
}

/// One closed line of a drawing: its start, then for each step the points it
/// takes (one for a straight line, three for a curve).
class LogoLine {
  final points = <Offset>[];
  final steps = <int>[];

  void addTo(Path path, List<Offset> at) {
    path.moveTo(at[0].dx, at[0].dy);
    var i = 1;
    for (final step in steps) {
      if (step == 1) {
        path.lineTo(at[i].dx, at[i].dy);
      } else {
        path.cubicTo(at[i].dx, at[i].dy, at[i + 1].dx, at[i + 1].dy, at[i + 2].dx, at[i + 2].dy);
      }
      i += step;
    }
    path.close();
  }
}

/// Reads a drawing: «M», then curves «c», straight lines «l» and «z», each from where the last one ended.
List<LogoLine> readLogoLines(String d) {
  final lines = <LogoLine>[];
  final number = RegExp(r'-?(?:\d+\.?\d*|\.\d+)');
  var at = Offset.zero;
  for (final m in RegExp(r'([Mmclz])([^Mmclz]*)').allMatches(d)) {
    final n = [for (final x in number.allMatches(m[2]!)) double.parse(x[0]!)];
    switch (m[1]) {
      case 'M' || 'm':
        at += Offset(n[0], n[1]);
        lines.add(LogoLine()..points.add(at));
      case 'z':
        at = lines.last.points.first;
      case final kind:
        final step = kind == 'l' ? 1 : 3;
        for (var i = 0; i + 1 < n.length; i += step * 2) {
          for (var k = 0; k < step; k++) {
            lines.last.points.add(at + Offset(n[i + k * 2], n[i + k * 2 + 1]));
          }
          lines.last.steps.add(step);
          at = lines.last.points.last;
        }
    }
  }
  return lines;
}

/// The logo's shapes, read once.
abstract final class LogoShapes {
  static final List<LogoLine> playerLines = readLogoLines(logoPlayerArt);

  /// The player with the ball, and each apart.
  static final Path player = _join(playerLines);
  static final Path playerOnly = _join([
    for (final (i, l) in playerLines.indexed)
      if (!LogoMark.ofBall(i)) l,
  ]);
  static final Path ball = _join([
    for (final (i, l) in playerLines.indexed)
      if (LogoMark.ofBall(i)) l,
  ]);

  static final Path name = _join(readLogoLines(logoNameArt));
  static final Path slogan = _join(readLogoLines(logoSloganArt));
  static final Path address = _join(readLogoLines(logoAddressArt));

  /// The lime of the tile, over and under the band.
  static final Path tile = Path.combine(
    PathOperation.difference,
    Path()..addRRect(RRect.fromLTRBR(0, 0, LogoMark.width, LogoMark.height, const Radius.circular(LogoMark.corner))),
    Path.combine(
      PathOperation.union,
      Path()..addRect(Rect.fromLTRB(-9, LogoMark.band.top, LogoMark.width + 9, LogoMark.band.bottom)),
      Path()..addOval(Rect.fromCircle(center: LogoMark.centre, radius: LogoMark.circle)),
    ),
  );

  static Path _join(List<LogoLine> lines) {
    final path = Path();
    for (final line in lines) {
      line.addTo(path, line.points);
    }
    return path;
  }
}

/// The tile, its top left at the canvas's origin and in the logo's units.
void paintLogoTile(Canvas canvas, {Color accent = logoLime, Color ground = logoInk}) {
  final g = Paint()..color = ground, a = Paint()..color = accent;
  // The black goes a hair under the lime, so no light shows between them.
  canvas.drawRect(Rect.fromLTRB(0, LogoMark.band.top - 1, LogoMark.width, LogoMark.band.bottom + 1), g);
  canvas.drawCircle(LogoMark.centre, LogoMark.circle + .7, g);
  canvas.drawPath(LogoShapes.tile, a);
  canvas.drawPath(LogoShapes.player, a);
}

/// The name, the slogan and the address, where the logo has them under the
/// tile, each as strong as the logo draws it. [seen] (0 to 1) brings each in,
/// rising [from] below its place.
void paintLogoWords(Canvas canvas, {Color accent = logoLime, List<double> seen = const [1, 1, 1], double from = 0}) {
  final words = [(LogoShapes.name, 1.0), (LogoShapes.slogan, .65), (LogoShapes.address, .7)];
  for (final (i, (path, shade)) in words.indexed) {
    if (seen[i] <= 0) continue;
    canvas.save();
    canvas.translate(0, from * (1 - seen[i]));
    canvas.drawPath(path, Paint()..color = accent.withValues(alpha: shade * seen[i]));
    canvas.restore();
  }
}

/// The logo on a page: whole, as the owner drew it, or [BrandLogo.row] with the
/// name beside the tile for a page's top. It is lime on black, so on a light
/// page it brings its black with it.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, required this.height}) : _row = false;
  const BrandLogo.row({super.key, required this.height}) : _row = true;

  final double height;
  final bool _row;

  /// The name's height beside the tile.
  static const _nameHeight = .66;

  @override
  Widget build(BuildContext context) {
    final unit = height / (_row ? LogoMark.height : LogoMark.whole.height);
    final size = _row
        ? Size(height * (LogoMark.width / LogoMark.height + .25) + LogoMark.name.width * (height * _nameHeight / LogoMark.name.height), height)
        : LogoMark.whole * unit;
    final logo = Semantics(
      label: 'الملعب · احنا الاسسنا الملعب واحنا النلعب بي',
      image: true,
      child: RepaintBoundary(
        child: CustomPaint(size: size, painter: _LogoPainter(_row, Directionality.of(context) == TextDirection.rtl)),
      ),
    );
    if (Theme.of(context).brightness == Brightness.dark) return logo;
    final edge = _row ? height * .24 : height * .1;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: logoInk,
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(_row ? height * .45 : height * .16)),
      ),
      child: Padding(padding: EdgeInsets.all(edge), child: logo),
    );
  }
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.row, this.rtl);

  final bool row, rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (!row) {
      canvas.scale(size.height / LogoMark.whole.height);
      paintLogoTile(canvas);
      paintLogoWords(canvas);
      return;
    }
    final unit = size.height / LogoMark.height, name = LogoMark.name, scale = size.height * BrandLogo._nameHeight / name.height;
    canvas.save();
    canvas.translate(rtl ? size.width - LogoMark.width * unit : 0, 0);
    canvas.scale(unit);
    paintLogoTile(canvas);
    canvas.restore();
    canvas.translate(rtl ? 0 : size.width - name.width * scale, size.height * (1 - BrandLogo._nameHeight) / 2);
    canvas.scale(scale);
    canvas.translate(-name.left, -name.top);
    paintLogoWords(canvas, seen: const [1, 0, 0]);
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.row != row || old.rtl != rtl;
}
