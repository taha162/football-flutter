// Snow as it lies: any shape turned into a heap of it. Its edges are soft and
// uneven, more of it sits on whatever faces up, and the light comes from above:
// white where it falls, blue in the snow's own shade. The name on the tab bar
// ([SnowName]) and what lies along it are made here.
//
// The site's is the same (src/components/season/season-relief.ts).
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// The same number between 0 and 1 for the same place, every time.
double _chance(int x, int y) {
  var n = (x * 374761393 + y * 668265263) & 0xFFFFFFFF;
  n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF;
  return (n ^ (n >> 16)) / 4294967296;
}

/// Soft hills between -1 and 1.
double hills(double x, double y) {
  final ix = x.floor(), iy = y.floor(), fx = x - ix, fy = y - iy;
  final u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy);
  final a = _chance(ix, iy), c = _chance(ix, iy + 1);
  final top = a + (_chance(ix + 1, iy) - a) * u, low = c + (_chance(ix + 1, iy + 1) - c) * u;
  return (top + (low - top) * v) * 2 - 1;
}

typedef SnowDots = ({Uint8List night, Uint8List day});

/// The shape [inside], [w] by [h] dots, [sharp] of them to a pixel. [round]:
/// how far in from its edge a heap still rises; [cap]: how much more lies on
/// what faces up; [rough]: how uneven its outline is. As RGBA, its colours
/// already thinned by their own transparency: for a dark page, and for a light
/// one, where white is seen by the shade round its edges alone.
SnowDots snowRelief(bool Function(double x, double y) inside, int w, int h, double sharp, {required double round, required double rough, double cap = 0}) {
  final at = 1 / sharp, shape = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final cx = x * at, cy = y * at;
      final wx = x + hills(cx * .6, cy * .6) * rough * sharp + hills(cx * 1.9 + 40, cy * 1.9) * rough * .3 * sharp;
      if (inside(wx, y + hills(cx * .6 + 90, cy * .6) * rough * sharp)) shape[y * w + x] = 1;
    }
  }
  // What faces up carries more, heaped in the middle and less towards its ends.
  if (cap > 0) {
    final bare = Uint8List.fromList(shape), wide = (round * sharp).ceil();
    for (var x = 0; x < w; x++) {
      for (var y = h - 1; y > 0; y--) {
        if (bare[y * w + x] == 0 || bare[(y - 1) * w + x] != 0) continue;
        final row = math.min(h - 1, y + sharp.round()) * w;
        var a = 0, b = 0;
        while (a < wide && x - a - 1 >= 0 && bare[row + x - a - 1] != 0) {
          a++;
        }
        while (b < wide && x + b + 1 < w && bare[row + x + b + 1] != 0) {
          b++;
        }
        final t = 1 - math.min(1, (math.min(a, b) + 1) / wide);
        // A small opening over it stays open.
        var free = 1;
        while (free < wide * 2 && y - free > 0 && bare[(y - free - 1) * w + x] == 0) {
          free++;
        }
        final heaped = cap * (.85 + .35 * hills(x * at * .2, 7)) * math.sqrt(1 - t * t) * sharp;
        final more = free < wide * 2 && y - free > 0 ? math.min(heaped, free * .16) : heaped;
        for (var k = 1; k <= more && y - k >= 0; k++) {
          shape[(y - k) * w + x] = 1;
        }
      }
    }
  }
  // How far each dot is from the outside, in pixels.
  final far = Float32List(w * h), slant = at * 1.41;
  double read(int x, int y) => x < 0 || y < 0 || x >= w || y >= h ? 0 : far[y * w + x];
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (shape[y * w + x] == 0) continue;
      far[y * w + x] = math.min(math.min(read(x - 1, y), read(x, y - 1)) + at, math.min(read(x - 1, y - 1), read(x + 1, y - 1)) + slant);
    }
  }
  for (var y = h - 1; y >= 0; y--) {
    for (var x = w - 1; x >= 0; x--) {
      final i = y * w + x;
      if (shape[i] == 0) continue;
      final near = math.min(math.min(read(x + 1, y), read(x, y + 1)) + at, math.min(read(x + 1, y + 1), read(x - 1, y + 1)) + slant);
      if (near < far[i]) far[i] = near;
    }
  }
  // How high it stands there: round over the edge, uneven on top.
  final high = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (shape[i] == 0) continue;
      final cx = x * at, cy = y * at, t = 1 - math.min(far[i] / round, 1);
      high[i] =
          round * .95 * math.sqrt(1 - t * t) +
          (.5 * hills(cx * .4, cy * .4 + 20) + .16 * hills(cx * 1.1, cy * 1.1) + .05 * hills(cx * 2.6, cy * 2.6)) * math.min(1, far[i]);
    }
  }
  double tall(int x, int y) => high[y.clamp(0, h - 1) * w + x.clamp(0, w - 1)];
  final night = Uint8List(w * h * 4), day = Uint8List(w * h * 4), reach = math.max(1, (sharp * .67).round());
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (shape[i] == 0) continue;
      final nx = (tall(x - reach, y) - tall(x + reach, y)) / (2 * reach * at), ny = (tall(x, y - reach) - tall(x, y + reach)) / (2 * reach * at);
      final light = (-.3 * nx - .68 * ny + .67) / math.sqrt(nx * nx + ny * ny + 1);
      final lit = (.1 + 1.02 * light + (_chance(x, y + 500) - .5) * .1).clamp(0.0, 1.0);
      final e = (far[i] / .85 + (_chance(x + 900, y) - .5) * .35).clamp(0.0, 1.0), seen = e * e * (3 - 2 * e);
      _ink(night, i * 4, lit, seen);
      _ink(day, i * 4, lit * (.42 + .58 * math.min(1, far[i] / 1.7)), seen);
    }
  }
  return (night: night, day: day);
}

/// From the snow's own shade through a pale blue to white.
void _ink(Uint8List out, int at, double lit, double seen) {
  final low = math.min(1, lit / .55), up = ((lit - .55) / .35).clamp(0.0, 1.0);
  out[at] = ((104 + 94 * low + 57 * up) * seen).round();
  out[at + 1] = ((142 + 77 * low + 36 * up) * seen).round();
  out[at + 2] = ((176 + 60 * low + 19 * up) * seen).round();
  out[at + 3] = (255 * seen).round();
}

/// A picture for a dark page and for a light one.
class SnowPicture {
  const SnowPicture(this.night, this.day);

  final ui.Image night, day;
  ui.Image on(bool dark) => dark ? night : day;

  static Future<SnowPicture> _of(SnowDots px, int w, int h) async => SnowPicture(await _image(px.night, w, h), await _image(px.day, w, h));

  void dispose() {
    night.dispose();
    day.dispose();
  }
}

Future<ui.Image> _image(Uint8List px, int w, int h) {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

/// One grain of a [SnowName]: its piece of the picture ([from]), that piece's
/// middle in the name, how much of it is snow (0 to 1), and the grains beside it.
typedef SnowPiece = ({Rect from, Offset at, double mass, List<int> beside});

/// A name written in snow: one picture, and the grains it is cut into, from
/// right to left as it is read.
class SnowName {
  const SnowName({required this.size, required this.pieces, this.art, this.corner = Offset.zero, this.sharp = 1, this.ball});

  final Size size;
  final List<SnowPiece> pieces;

  /// Null in the tests, where every grain is a clump of its own.
  final SnowPicture? art;

  /// The name's own corner in [art], in its dots, [sharp] of them to a pixel.
  final Offset corner;
  final double sharp;

  /// A ball of the same snow.
  final SnowPicture? ball;

  /// How wide a grain is, and a ball's picture, and the ball in it.
  static const cell = 2.2, ballBox = 48.0, ballRadius = 21.5;

  static Future<SnowName> write(String text, {required double width, required double sharp, String? font, List<String>? fallback}) async {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontFamily: font, fontFamilyFallback: fallback, fontSize: 100, fontWeight: FontWeight.w900, color: const Color(0xFFFFFFFF)),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    final scale = width / painter.width * sharp, room = (5 * sharp).ceil();
    final w = (width * sharp).ceil() + room * 2, h = (painter.height * scale).ceil() + room * 2;
    final recorder = ui.PictureRecorder();
    painter.paint(
      Canvas(recorder)
        ..translate(room.toDouble(), room.toDouble())
        ..scale(scale),
      Offset.zero,
    );
    painter.dispose();
    final picture = recorder.endRecording(), letters = await picture.toImage(w, h);
    picture.dispose();
    final ink = await letters.toByteData(format: ui.ImageByteFormat.rawRgba);
    letters.dispose();
    if (ink == null) return const SnowName(size: Size.zero, pieces: []);
    final made = await compute(_write, (ink: ink.buffer.asUint8List(), w: w, h: h, sharp: sharp));
    if (made.pieces.isEmpty) return const SnowName(size: Size.zero, pieces: []);
    return SnowName(
      size: made.size,
      pieces: made.pieces,
      corner: made.corner,
      sharp: sharp,
      art: await SnowPicture._of(made.art, w, h),
      ball: await SnowPicture._of(made.ball, made.ballWide, made.ballWide),
    );
  }

  static ({SnowDots art, SnowDots ball, int ballWide, Offset corner, Size size, List<SnowPiece> pieces}) _write(
    ({Uint8List ink, int w, int h, double sharp}) of,
  ) {
    final (:ink, :w, :h, :sharp) = of;
    bool inked(double x, double y) {
      final cx = x.round(), cy = y.round();
      return cx >= 0 && cy >= 0 && cx < w && cy < h && ink[(cy * w + cx) * 4 + 3] > 120;
    }

    final art = snowRelief(inked, w, h, sharp, round: 3.6, cap: 2.2, rough: .5);
    int there(int x, int y) => x < w && y < h ? art.night[(y * w + x) * 4 + 3] : 0;
    var left = w, right = 0, top = h, bottom = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (there(x, y) == 0) continue;
        left = math.min(left, x);
        right = math.max(right, x + 1);
        top = math.min(top, y);
        bottom = math.max(bottom, y + 1);
      }
    }
    final wide = math.max(2, (cell * sharp).round()), found = <({int x, int y, double mass})>[];
    for (var y = top; y < bottom; y += wide) {
      for (var x = left; x < right; x += wide) {
        var some = 0;
        for (var j = y; j < y + wide; j++) {
          for (var i = x; i < x + wide; i++) {
            some += there(i, j);
          }
        }
        if (some > 0) found.add((x: x, y: y, mass: some / (255 * wide * wide)));
      }
    }
    found.sort((a, b) => b.x.compareTo(a.x));
    final places = {for (final (i, c) in found.indexed) (c.x, c.y): i};
    final ballWide = (ballBox * sharp).round(), middle = ballWide / 2, r = ballRadius * sharp;
    return (
      art: art,
      ball: snowRelief((x, y) => (x - middle) * (x - middle) + (y - middle) * (y - middle) < r * r, ballWide, ballWide, sharp, round: 21, rough: .7),
      ballWide: ballWide,
      corner: Offset(left.toDouble(), top.toDouble()),
      size: Size(math.max(0, right - left) / sharp, math.max(0, bottom - top) / sharp),
      pieces: [
        for (final c in found)
          (
            from: Rect.fromLTWH(c.x.toDouble(), c.y.toDouble(), wide.toDouble(), wide.toDouble()),
            at: Offset((c.x - left + wide / 2) / sharp, (c.y - top + wide / 2) / sharp),
            mass: c.mass,
            beside: [
              for (final (x, y) in [(wide, 0), (-wide, 0), (0, wide), (0, -wide)]) ?places[(c.x + x, c.y + y)],
            ],
          ),
      ],
    );
  }
}

/// What lies along the tab bar's pill, thin and deep: the line of its top, and
/// a little of it hanging over the glass.
class SnowDrift {
  SnowDrift._(this.thin, this.deep, this.sharp);

  final SnowPicture thin, deep;
  final double sharp;

  /// The room over the pill's top line in the pictures, and under it.
  static const over = 15.0, under = 16.0;

  /// The pill's own line at [x], from its top; null where it is too steep to lie on.
  static double? glass(Size pill, double x) {
    final r = pill.height / 2, from = math.min(x, pill.width - x);
    if (from < r * .28) return null;
    return from >= r ? 0 : r - math.sqrt(r * r - (r - from) * (r - from));
  }

  /// Less lies towards the ends.
  static double hold(Size pill, double x) {
    final t = ((math.min(x, pill.width - x) - pill.height * .14) / (pill.height * .5)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// How thick the snow is that always lies there, and how much more there is
  /// where the name's own has come to lie.
  static double thick(double x) => 4.6 + 1.4 * math.sin(x * .061) + .7 * math.sin(x * .19 + 1) + .5 * hills(x * .3, 3);
  static double deeper(double x) => 3.6 + 1.3 * math.sin(x * .043 + 2) + .8 * hills(x * .16, 11);

  static Future<SnowDrift> along(Size pill, double sharp) async {
    final made = await compute(_along, (pill: pill, sharp: sharp));
    return SnowDrift._(await SnowPicture._of(made.thin, made.w, made.h), await SnowPicture._of(made.deep, made.w, made.h), sharp);
  }

  static ({SnowDots thin, SnowDots deep, int w, int h}) _along(({Size pill, double sharp}) of) {
    final (:pill, :sharp) = of;
    final w = (pill.width * sharp).ceil(), h = ((over + under) * sharp).ceil();
    // Worked out once for each column: the line changes little from dot to dot.
    final tops = Float64List(w), lows = Float64List(w), more = Float64List(w);
    for (var i = 0; i < w; i++) {
      final x = i / sharp, line = glass(pill, x), holds = hold(pill, x);
      tops[i] = line == null ? double.infinity : line - thick(x) * holds;
      more[i] = deeper(x) * holds;
      lows[i] = line == null ? 0 : line + (2 + 1.7 * hills(x * .11, 9) + .7 * hills(x * .33, 4)) * (.35 + .65 * holds);
    }
    SnowDots draw(double depth) => snowRelief(
      (x, y) {
        final i = x.round().clamp(0, w - 1), cy = y / sharp - over;
        return cy > tops[i] - more[i] * depth && cy < lows[i];
      },
      w,
      h,
      sharp,
      round: 4,
      rough: .3,
    );
    return (thin: draw(0), deep: draw(1), w: w, h: h);
  }

  void dispose() {
    thin.dispose();
    deep.dispose();
  }
}
