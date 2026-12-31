// The few pictures an occasion's look is drawn with, and many of them drawn in
// one go: hundreds of grains cost the phone one drawing.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

int seasonInk(int rgb, double alpha) => ((alpha.clamp(0.0, 1.0) * 255).round() << 24) | rgb;

/// Pieces of [SeasonArt.atlas], gathered and drawn together.
class SeasonSprites {
  SeasonSprites(this.most) : _place = Float32List(4 * most), _from = Float32List(4 * most), _tint = Int32List(most);

  final int most;
  final Float32List _place, _from;
  final Int32List _tint;
  int _n = 0;

  /// [piece] in the middle of ([x], [y]), [size] wide, turned by [angle].
  void add(Rect piece, double x, double y, double size, int tint, [double angle = 0]) {
    if (_n >= most) return;
    final scale = size / piece.width, half = piece.width / 2, i = _n * 4;
    final c = angle == 0 ? scale : scale * math.cos(angle), s = angle == 0 ? 0.0 : scale * math.sin(angle);
    _place
      ..[i] = c
      ..[i + 1] = s
      ..[i + 2] = x - (c - s) * half
      ..[i + 3] = y - (s + c) * half;
    _from
      ..[i] = piece.left
      ..[i + 1] = piece.top
      ..[i + 2] = piece.right
      ..[i + 3] = piece.bottom;
    _tint[_n++] = tint;
  }

  void draw(Canvas canvas, ui.Image atlas, {BlendMode? blend}) {
    if (_n > 0) {
      canvas.drawRawAtlas(
        atlas,
        Float32List.sublistView(_place, 0, _n * 4),
        Float32List.sublistView(_from, 0, _n * 4),
        Int32List.sublistView(_tint, 0, _n),
        BlendMode.modulate,
        null,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = blend ?? BlendMode.srcOver,
      );
    }
    _n = 0;
  }
}

/// [halo]: light thinning out. [dot]: a disc. [clumps]: flakes as they are,
/// small clumps of crystals no two of which look alike. [cloud]: powder thrown
/// up, thick in some places and thin in others.
abstract final class SeasonArt {
  static const halo = Rect.fromLTWH(0, 0, 64, 64), dot = Rect.fromLTWH(68, 0, 32, 32), cloud = Rect.fromLTWH(104, 0, 48, 48);
  static const clumps = [
    Rect.fromLTWH(0, 68, _clump, _clump),
    Rect.fromLTWH(40, 68, _clump, _clump),
    Rect.fromLTWH(80, 68, _clump, _clump),
    Rect.fromLTWH(120, 68, _clump, _clump),
    Rect.fromLTWH(160, 68, _clump, _clump),
    Rect.fromLTWH(200, 68, _clump, _clump),
  ];
  static const _clump = 36.0;

  static final ui.Image atlas = _draw();

  static ui.Image _draw() {
    final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
    canvas.drawRect(halo, Paint()..shader = _soft(halo.center, halo.width / 2, 0x66));
    canvas.drawCircle(dot.center, 15, Paint()..color = const Color(0xFFFFFFFF));
    final random = math.Random(4);
    for (var i = 0; i < 22; i++) {
      final a = random.nextDouble() * 6.3, far = math.sqrt(random.nextDouble()) * cloud.width * .3, r = cloud.width * (.06 + random.nextDouble() * .12);
      final at = cloud.center + Offset(math.cos(a), math.sin(a)) * far;
      canvas.drawCircle(at, r, Paint()..shader = _soft(at, r, 0x73, light: .16 + random.nextDouble() * .34));
    }
    for (final (i, place) in clumps.indexed) {
      _drawClump(canvas, place, i);
    }
    final picture = recorder.endRecording();
    final image = picture.toImageSync(240, 108);
    picture.dispose();
    return image;
  }

  static ui.Shader _soft(Offset at, double r, int middle, {double light = 1, double heart = .35}) =>
      ui.Gradient.radial(at, r, [Color(seasonInk(0xFFFFFF, light)), Color(seasonInk(0xFFFFFF, middle / 255 * light)), const Color(0x00FFFFFF)], [0, heart, 1]);

  static void _drawClump(Canvas canvas, Rect place, int seed) {
    // The same clumps every time, and the site's (season-flakes.ts).
    var n = seed * 7919 + 17;
    double next() => (n = n * 48271 % 2147483647) / 2147483647;
    canvas
      ..save()
      ..clipRect(place)
      ..saveLayer(place, Paint())
      ..translate(place.center.dx, place.center.dy)
      ..scale(place.width / 2);
    final lean = next() * math.pi, long = .72 + next() * .25;
    final arm = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = .045;
    for (var i = 0; i < 15; i++) {
      final a = i * 2.4 + next(), far = math.sqrt(i / 15) * .62;
      final u = math.cos(a) * far, v = math.sin(a) * far * long;
      final at = Offset(u * math.cos(lean) - v * math.sin(lean), u * math.sin(lean) + v * math.cos(lean));
      final r = .2 + next() * .16;
      canvas.drawCircle(at, r, Paint()..shader = _soft(at, r, 0xA5, light: .85, heart: .5));
      // A crystal of its own, some of its arms seen.
      arm.color = Color(seasonInk(0xFFFFFF, .35 + next() * .45));
      final turn = next() * math.pi;
      for (var k = 0; k < 3; k++) {
        final b = turn + k * math.pi / 3, reach = Offset(math.cos(b), math.sin(b)) * (r * (.75 + next() * .5));
        canvas.drawLine(at - reach, at + reach, arm);
      }
    }
    // Lit on top, in its own shade underneath.
    canvas
      ..drawRect(
        const Rect.fromLTRB(-1, -1, 1, 1),
        Paint()
          ..blendMode = BlendMode.srcIn
          ..shader = ui.Gradient.linear(const Offset(0, -.7), const Offset(0, .8), const [Color(0xFFFFFFFF), Color(0xFFCFDEEB)]),
      )
      ..restore()
      ..restore();
  }
}
