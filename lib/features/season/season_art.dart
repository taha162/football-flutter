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

  /// [piece] in the middle of ([x], [y]), [size] wide.
  void add(Rect piece, double x, double y, double size, int tint) {
    if (_n >= most) return;
    final scale = size / piece.width, half = size / 2, i = _n * 4;
    _place
      ..[i] = scale
      ..[i + 1] = 0
      ..[i + 2] = x - half
      ..[i + 3] = y - half;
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

/// [flake]: a soft round flake. [halo]: light thinning out. [dot]: a disc.
abstract final class SeasonArt {
  static const flake = Rect.fromLTWH(0, 0, 48, 48), halo = Rect.fromLTWH(52, 0, 64, 64), dot = Rect.fromLTWH(120, 0, 32, 32);

  static final ui.Image atlas = _draw();

  static ui.Image _draw() {
    final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
    canvas.drawRect(
      flake,
      Paint()..shader = ui.Gradient.radial(flake.center, flake.width / 2, const [Color(0xFFFFFFFF), Color(0xEBFFFFFF), Color(0x00FFFFFF)], const [0, .55, 1]),
    );
    canvas.drawRect(
      halo,
      Paint()..shader = ui.Gradient.radial(halo.center, halo.width / 2, const [Color(0xFFFFFFFF), Color(0x66FFFFFF), Color(0x00FFFFFF)], const [0, .35, 1]),
    );
    canvas.drawCircle(dot.center, 15, Paint()..color = const Color(0xFFFFFFFF));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(152, 64);
    picture.dispose();
    return image;
  }
}

/// [text] as points of its letters, at most [most] of them, in a box of the
/// returned size ([width] wide), and how far apart they stand.
Future<({List<Offset> points, Size size, double step})> letterPoints(
  String text, {
  required double width,
  required int most,
  String? font,
  List<String>? fallback,
}) async {
  const sharp = 3.0;
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(fontFamily: font, fontFamilyFallback: fallback, fontSize: 100, fontWeight: FontWeight.w900, color: const Color(0xFFFFFFFF)),
    ),
    textDirection: TextDirection.rtl,
  )..layout();
  final scale = width / painter.width * sharp;
  final w = (width * sharp).ceil(), h = (painter.height * scale).ceil();
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder)..scale(scale), Offset.zero);
  painter.dispose();
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  picture.dispose();
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  if (bytes == null) return (points: const <Offset>[], size: Size.zero, step: 2.0);
  bool inked(int x, int y) => x >= 0 && y >= 0 && x < w && y < h && bytes.getUint8((y * w + x) * 4 + 3) > 120;
  // Only the letters' own box: a font leaves room above and below.
  var left = w, right = 0, top = h, bottom = 0, ink = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (!inked(x, y)) continue;
      ink++;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
    }
  }
  if (ink == 0) return (points: const <Offset>[], size: Size.zero, step: 2.0);
  final step = math.max(1.5, math.sqrt(ink / (sharp * sharp) / (most * .95)));
  final points = <Offset>[
    for (var row = 0, y = top + step * sharp / 2; y <= bottom; row++, y += step * sharp)
      for (var x = left + step * sharp * (row.isOdd ? .75 : .25); x <= right; x += step * sharp)
        if (inked(x.round(), y.round())) Offset((x - left) / sharp, (y - top) / sharp),
  ];
  return (points: points.length > most ? points.sublist(points.length - most) : points, size: Size((right - left) / sharp, (bottom - top) / sharp), step: step);
}
