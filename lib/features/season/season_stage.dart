// What moves over the pages on New Year's days, the same as the site's
// (src/components/season/season-stage.ts), and kept quiet: a light snow for
// some seconds as the app opens, and at midnight itself a few small fireworks
// (one opens as a football) and a little confetti. Then nothing runs. The snow
// that stays, and is played with, is the tab bar's (season_snow.dart).
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

import 'season.dart';
import 'season_art.dart';

/// The show's colours: over a dark page and over a light one, where the pale
/// ones would not be seen.
enum _Ink {
  gold(0xFFD166, 0xE08A00),
  lime(0xB8F23F, 0x57B01A),
  white(0xF6FFF2, 0xFFB21A);

  const _Ink(this.night, this.day);

  final int night, day;
  int on(bool dark) => dark ? night : day;
}

class _Flake {
  double x = 0, y = -10, v = 0, r = 1, light = .5, phase = 0, sway = 0, age = 1;
}

class _Rocket {
  _Rocket(this.x, this.y, this.vx, this.vy, this.top, this.ball, this.ink);

  double x, y, vy;
  final double vx, top;
  final bool ball;
  final _Ink ink;
}

class _Spark {
  _Spark(this.x, this.y, this.vx, this.vy, this.ink, this.ttl, this.size, this.drag, this.fall);

  double x, y, vx, vy, age = 0;
  final double ttl, size, drag, fall;
  final _Ink ink;
}

class _Paper {
  _Paper(this.x, this.y, this.vx, this.vy, this.w, this.h, this.angle, this.spin, this.flip, this.turn, this.ink, this.sway);

  double x, y, vx, vy, angle, flip;
  final double w, h, spin, turn, sway;
  final _Ink ink;
}

/// A football seen from the front, as points on a disc: the rim, the patch in
/// the middle, the seams between them.
final List<(double, double)> _ball = [
  for (var i = 0; i < 26; i++) (math.cos(i / 13 * math.pi), math.sin(i / 13 * math.pi)),
  for (var i = 0; i < 5; i++) ...[
    for (var k = 0; k < 3; k++)
      (_corner(i, .4).$1 * (1 - k / 3) + _corner(i + 1, .4).$1 * k / 3, _corner(i, .4).$2 * (1 - k / 3) + _corner(i + 1, .4).$2 * k / 3),
    _corner(i, .58),
    _corner(i, .78),
  ],
];
(double, double) _corner(int i, double r) {
  final a = -math.pi / 2 + i / 5 * math.pi * 2;
  return (math.cos(a) * r, math.sin(a) * r);
}

class SeasonStage extends ChangeNotifier {
  SeasonStage({required TickerProvider vsync, required this.look, math.Random? random}) : _random = random ?? math.Random() {
    _ticker = vsync.createTicker(_tick);
  }

  final SeasonLook look;
  final math.Random _random;
  late final Ticker _ticker;

  Size size = Size.zero;

  /// 1, then less on a phone that can't keep up.
  double quality = 1;

  double _clock = 0, _snowUntil = 0, _owed = 0;
  Duration? _last;
  double _slow = 0;
  int _measured = 0;

  List<_Flake> _flakes = [];
  List<_Rocket> _rockets = [];
  List<_Spark> _sparks = [];
  List<_Paper> _papers = [];
  List<({double at, VoidCallback run})> _events = [];

  /// What is in the air, for the tests.
  @visibleForTesting
  ({int flakes, int sparks, int papers, int rockets}) get air =>
      (flakes: _flakes.length, sparks: _sparks.length, papers: _papers.length, rockets: _rockets.length);
  bool get running => _ticker.isActive;

  /// The show stands still (a sheet is open over it), then goes on from there.
  set waiting(bool v) => _ticker.muted = v;

  double _between(double a, double b) => a + _random.nextDouble() * (b - a);

  // ---- Snow ------------------------------------------------------------------
  int get _most => ((size.width * size.height / 15000).clamp(14, 44) * quality).round();

  _Flake _addFlake() {
    final near = _random.nextDouble();
    final f = _Flake()
      ..x = _between(-.03, 1.03) * size.width
      ..v = 17 + near * 23
      ..r = .9 + near * 1.6
      ..light = .24 + near * .32
      ..phase = _between(0, 6.3)
      ..sway = _between(5, 13);
    _flakes.add(f);
    return f;
  }

  void _snow(double dt) {
    if (_clock <= _snowUntil) {
      // They come in one after another, never a curtain.
      _owed += dt * _most / 20;
      while (_owed >= 1) {
        _owed -= 1;
        if (_flakes.length < _most) _addFlake();
      }
    }
    for (final f in _flakes) {
      f
        ..age += dt
        ..phase += dt * .9
        ..x += (4 * math.sin(_clock * .2) + math.sin(f.phase) * f.sway) * dt
        ..y += f.v * dt;
      // Once its time is up what is left melts where it is.
      if (_clock > _snowUntil) f.light -= dt * .16;
    }
    _flakes.removeWhere((f) => f.y > size.height || f.light <= 0);
  }

  // ---- Fireworks ---------------------------------------------------------------
  void _spark(double x, double y, double vx, double vy, _Ink ink, {required double ttl, double size = 1.3, double drag = 2.6, double fall = 60}) {
    if (_sparks.length < 260 * quality) _sparks.add(_Spark(x, y, vx, vy, ink, ttl, size, drag, fall));
  }

  void _rocket(int i) {
    final h = size.height, top = _between(.14, .32) * h, start = h * .86;
    _rockets.add(
      // Enough to come to rest at `top` under its own weight; side by side, never one over another.
      _Rocket(
        (i.isEven ? _between(.18, .44) : _between(.56, .82)) * size.width,
        start,
        _between(-14, 14),
        -math.sqrt(2 * 520 * math.max(40, start - top)),
        top,
        i % 3 == 0,
        [_Ink.lime, _Ink.gold, _Ink.white][i % 3],
      ),
    );
  }

  void _open(_Rocket r) {
    final wide = (size.shortestSide * .2).clamp(68.0, 120.0);
    if (r.ball) {
      // The points of a ball fly out together, hold their shape, then fall.
      final lean = _between(-.4, .4), c = math.cos(lean), s = math.sin(lean);
      for (final (x, y) in _ball) {
        _spark(r.x, r.y, (x * c - y * s) * wide * 3.6, (x * s + y * c) * wide * 3.6, r.ink, ttl: _between(1.5, 1.8), drag: 3.6, fall: 20, size: 1.5);
      }
      return;
    }
    // A shell: directions over a sphere, seen flat.
    for (var i = 0; i < 42 * quality; i++) {
      final z = _between(-1, 1), flat = math.sqrt(1 - z * z), angle = _between(0, math.pi * 2), v = wide * 2.8 * _between(.86, 1.04);
      _spark(r.x, r.y, math.cos(angle) * flat * v, math.sin(angle) * flat * v, r.ink, ttl: _between(1, 1.5));
    }
  }

  void _fly(double dt) {
    final flying = <_Rocket>[];
    for (final r in _rockets) {
      r
        ..vy += 520 * dt
        ..x += r.vx * dt
        ..y += r.vy * dt;
      if (r.vy < -30 && r.y > r.top) {
        flying.add(r);
      } else {
        _open(r);
      }
    }
    _rockets = flying;
    for (final s in _sparks) {
      final slowing = math.exp(-s.drag * dt);
      s
        ..age += dt
        ..vx *= slowing
        ..vy = s.vy * slowing + s.fall * dt
        ..x += s.vx * dt
        ..y += s.vy * dt;
    }
    _sparks.removeWhere((s) => s.age >= s.ttl);
  }

  // ---- Confetti ------------------------------------------------------------------
  void _throwPapers() {
    final reach = size.width.clamp(340.0, 760.0), lift = size.height.clamp(560.0, 900.0);
    for (final side in const [-1, 1]) {
      for (var i = 0; i < 15 * quality; i++) {
        _papers.add(
          _Paper(
            side < 0 ? -8 : size.width + 8,
            size.height * .8 - _between(0, 40),
            -side * _between(.5, 1.5) * reach,
            -_between(.8, 1.4) * lift,
            _between(5, 7),
            _between(6, 10),
            _between(0, 6.3),
            _between(-3, 3),
            _between(0, 6.3),
            _between(3, 7),
            _Ink.values[_random.nextInt(3)],
            _between(14, 34),
          ),
        );
      }
    }
  }

  void _flyPapers(double dt) {
    final slowing = math.exp(-2.1 * dt);
    for (final p in _papers) {
      p
        ..vx *= slowing
        // Thrown hard, then it flutters down no faster than paper does.
        ..vy = math.min(p.vy * slowing + 700 * dt, 170)
        ..angle += p.spin * dt
        ..flip += p.turn * dt
        ..x += (p.vx + math.sin(p.flip * .6) * p.sway) * dt
        ..y += p.vy * dt;
    }
    _papers.removeWhere((p) => p.y >= size.height + 20);
  }

  // ---- The loop --------------------------------------------------------------------
  bool get _busy => _events.isNotEmpty || _flakes.isNotEmpty || _rockets.isNotEmpty || _sparks.isNotEmpty || _papers.isNotEmpty || _clock <= _snowUntil;

  void _tick(Duration elapsed) {
    final spent = _last == null ? 16.0 : (elapsed - _last!).inMicroseconds / 1000;
    _last = elapsed;
    if (spent < 250) {
      _slow += spent;
      if (++_measured == 45) {
        if (_slow / _measured > 25 && quality > .35) quality *= .55;
        _measured = 0;
        _slow = 0;
      }
    }
    final dt = math.min(spent, 50) / 1000;
    _clock += dt;
    final due = _events.where((e) => e.at <= _clock).toList();
    if (due.isNotEmpty) {
      _events = _events.where((e) => e.at > _clock).toList();
      for (final e in due) {
        e.run();
      }
    }
    _snow(dt);
    _fly(dt);
    _flyPapers(dt);
    if (!_busy) _ticker.stop();
    notifyListeners();
  }

  void _wake() {
    if (_ticker.isActive) return;
    _last = null;
    _ticker.start();
  }

  void _after(double seconds, VoidCallback run) {
    _events.add((at: _clock + seconds, run: run));
    _wake();
  }

  /// As the app opens: a light snow that thins out by itself.
  void arrive() {
    if (!look.has(SeasonEffect.snow)) return;
    _snowUntil = _clock + 14;
    _wake();
    for (var i = 0; i < _most * .7; i++) {
      // It was falling already: flakes show in their places, not from the top one by one.
      _addFlake()
        ..y = _between(0, .8) * size.height
        ..age = _between(-1.5, 0);
    }
  }

  /// Nothing new; what is in the air lands or melts.
  void quiet() {
    _events = [];
    _snowUntil = math.min(_snowUntil, _clock);
  }

  /// The new year begins.
  void midnight() {
    if (look.has(SeasonEffect.snow)) {
      _snowUntil = _clock + 14;
      _wake();
    }
    if (look.has(SeasonEffect.fireworks)) {
      for (var i = 0; i < 6; i++) {
        _after(i * 1.15 + _between(0, .2), () => _rocket(i));
      }
    }
    if (look.has(SeasonEffect.confetti)) _after(1.2, _throwPapers);
  }

  /// Put away at once (a conversation has the screen to itself).
  void clear() {
    _flakes = [];
    _rockets = [];
    _sparks = [];
    _papers = [];
    quiet();
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  // ---- Drawing -----------------------------------------------------------------------
  final _sprites = SeasonSprites(620);

  void paint(Canvas canvas, {required bool dark}) {
    if (size.isEmpty) return;
    // Light adds up in the dark; on a light page it is colour.
    for (final s in _sparks) {
      final left = 1 - s.age / s.ttl, light = _easeOut(left) * .85;
      _sprites
        ..add(SeasonArt.halo, s.x, s.y, s.size * 6, seasonInk(s.ink.on(dark), light * (dark ? .5 : .32)))
        ..add(SeasonArt.dot, s.x, s.y, s.size * (.9 + left * .9), seasonInk(s.ink.on(dark), light));
    }
    for (final r in _rockets) {
      _sprites.add(SeasonArt.halo, r.x, r.y, 11, seasonInk(_Ink.gold.on(dark), .7));
    }
    _sprites.draw(canvas, SeasonArt.atlas, blend: dark ? BlendMode.plus : null);
    _paintPapers(canvas, dark);
    // White is not seen on a white page: there it falls in a cold blue.
    final tint = dark ? 0xFFFFFF : 0x86A9C4;
    for (final f in _flakes) {
      if (f.age > 0) _sprites.add(SeasonArt.flake, f.x, f.y, f.r * 2.6, seasonInk(tint, f.light * math.min(1, f.age)));
    }
    _sprites.draw(canvas, SeasonArt.atlas);
  }

  static double _easeOut(double p) => 1 - (1 - p) * (1 - p);

  void _paintPapers(Canvas canvas, bool dark) {
    if (_papers.isEmpty) return;
    final count = _papers.length;
    final at = Float32List(count * 8), ink = Int32List(count * 4), order = Uint16List(count * 6);
    for (final (i, p) in _papers.indexed) {
      final face = math.cos(p.flip), tall = p.h / 2 * math.max(.12, face.abs()), wide = p.w / 2;
      final c = math.cos(p.angle), s = math.sin(p.angle);
      var v = i * 8;
      for (final (x, y) in [(-wide, -tall), (wide, -tall), (wide, tall), (-wide, tall)]) {
        at[v++] = p.x + x * c - y * s;
        at[v++] = p.y + x * s + y * c;
      }
      // Its back is in the shade.
      ink.fillRange(i * 4, i * 4 + 4, seasonInk(p.ink.on(dark), face > 0 ? .85 : .5));
      order.setAll(i * 6, [i * 4, i * 4 + 1, i * 4 + 2, i * 4, i * 4 + 2, i * 4 + 3]);
    }
    final papers = ui.Vertices.raw(ui.VertexMode.triangles, at, colors: ink, indices: order);
    canvas.drawVertices(papers, BlendMode.dst, Paint());
    papers.dispose();
  }
}
