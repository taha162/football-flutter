// What moves over the app on an occasion, the same show as the site's
// (src/components/season/season-stage.ts): snow that settles on the tab bar,
// fireworks (now and then one opens as a football), confetti, and the edge of
// a page coming in. A short show, not a wallpaper: once what is in the air has
// landed nothing runs until something calls it again, and a phone that can't
// keep up gets less of it, then less again.
//
// Everything of a kind is drawn in one go (an atlas, a mesh), so hundreds of
// sparks cost the phone a handful of drawings.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

import 'season.dart';

enum _Burst { peony, ring, willow, ball }

/// The show's colours: over a dark page and over a light one, where the pale
/// ones would not be seen.
enum _Ink {
  gold(0xFFD166, 0xE08A00),
  lime(0xB8F23F, 0x57B01A),
  white(0xF6FFF2, 0xFFB21A),
  red(0xFF6257, 0xE23B32),
  sky(0x8FD0FF, 0x2E90E0),
  green(0x3FAE63, 0x1F8A4C);

  const _Ink(this.night, this.day);

  final int night, day;
  int on(bool dark) => dark ? night : day;
}

int _argb(int rgb, double alpha) => ((alpha.clamp(0.0, 1.0) * 255).round() << 24) | rgb;

class _Flake {
  double x = 0, y = -20, vx = 0, vy = 0, z = 0, r = 2, phase = 0, sway = 0, spin = 0, angle = 0, age = 1;
  bool crystal = false, loose = false;
}

class _Rocket {
  _Rocket(this.x, this.y, this.vx, this.vy, this.top, this.kind, this.inks);

  double x, y, vy;
  final double vx, top;
  final _Burst kind;
  final (_Ink, _Ink) inks;
}

class _Spark {
  _Spark(this.x, this.y, this.vx, this.vy, this.ink, this.ttl, this.size, this.drag, this.fall, this.twinkle, this.tail);

  double x, y, vx, vy, age = 0;
  final double ttl, size, drag, fall, tail;
  final _Ink ink;
  final bool twinkle;
}

class _Paper {
  _Paper(this.x, this.y, this.vx, this.vy, this.w, this.h, this.angle, this.spin, this.flip, this.turn, this.ink, this.sway);

  double x, y, vx, vy, angle, flip;
  final double w, h, spin, turn, sway;
  final _Ink ink;
}

double _smooth(double v) {
  final t = v.clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// The curves a page comes in with: easing out from where it was touched, and
/// in and out along the wind.
double seasonOpenCurve(double p) => 1 - (1 - p) * (1 - p);
double seasonWindCurve(double p) => p < .5 ? 4 * p * p * p : 1 - math.pow(-2 * p + 2, 3) / 2;

/// Where the wind's edge is at [p] over a screen [width] wide: its middle; it
/// leans [seasonLean] either way from top to bottom.
double seasonWindEdge(double p, double width) => -125 + seasonWindCurve(p) * (width + 250);
const seasonLean = 35.0;

/// A football seen from the front, as points on a disc: the rim, the patch in
/// the middle, the seams between them.
final List<(double, double)> _ball = [
  for (var i = 0; i < 30; i++) (math.cos(i / 15 * math.pi), math.sin(i / 15 * math.pi)),
  for (var i = 0; i < 5; i++) ...[
    for (var k = 0; k < 4; k++)
      (_corner(i, .4).$1 * (1 - k / 4) + _corner(i + 1, .4).$1 * k / 4, _corner(i, .4).$2 * (1 - k / 4) + _corner(i + 1, .4).$2 * k / 4),
    _corner(i, .58),
    _corner(i, .78),
  ],
];
(double, double) _corner(int i, double r) {
  final a = -math.pi / 2 + i / 5 * math.pi * 2;
  return (math.cos(a) * r, math.sin(a) * r);
}

class SeasonStage extends ChangeNotifier {
  SeasonStage({required TickerProvider vsync, required this.look, this.shelf, math.Random? random}) : _random = random ?? math.Random() {
    _ticker = vsync.createTicker(_tick);
  }

  final SeasonLook look;

  /// The tab bar's pill on the screen while it is there: snow lies on it.
  final Rect? Function()? shelf;

  final math.Random _random;
  late final Ticker _ticker;
  final _art = _Art();

  Size _size = Size.zero;
  Size get size => _size;
  set size(Size v) {
    if (v == _size) return;
    _size = v;
    _measure();
  }

  /// 1, then less on a phone that can't keep up.
  double quality = 1;

  double _clock = 0, _snowUntil = 0, _owed = 0, _wind = 0, _dusted = 1, _bulbsUntil = 0;
  Duration? _last;
  double _slow = 0;
  int _measured = 0;

  List<_Flake> _flakes = [];
  List<_Rocket> _rockets = [];
  List<_Spark> _sparks = [];
  List<_Paper> _papers = [];
  List<({double x, double y, double at, _Ink ink, double size})> _glows = [];
  List<({double at, VoidCallback run})> _events = [];
  ({double Function() progress, Offset at, double reach})? _opening;
  double Function()? _sweep;

  /// What is in the air, for the tests.
  @visibleForTesting
  ({int flakes, int sparks, int papers, int rockets}) get air =>
      (flakes: _flakes.length, sparks: _sparks.length, papers: _papers.length, rockets: _rockets.length);
  bool get running => _ticker.isActive;

  /// The show stands still (a sheet is open over it), then goes on from there.
  set waiting(bool v) => _ticker.muted = v;

  double _between(double a, double b) => a + _random.nextDouble() * (b - a);
  T _pick<T>(List<T> list) => list[_random.nextInt(list.length)];

  // ---- The tab bar, and the snow on it ------------------------------------
  static const _column = 9.0;
  Rect? _bar;
  final snowOnBar = SeasonCap._();

  /// Rockets start here, and what falls ends here.
  double get _floor => _bar?.top ?? _size.height + 12;

  void _measure() {
    _bar = shelf?.call();
    if (_bar != null) snowOnBar._fit(_bar!.size);
  }

  // ---- Snow ------------------------------------------------------------------
  int get _flakeCount => ((_size.width * _size.height / 5600).clamp(40, 130) * quality).round();
  static double _speed(double z) => 34 + z * 74;

  _Flake _addFlake() {
    final z = math.pow(_random.nextDouble(), 1.5).toDouble(), kind = _random.nextDouble();
    // One in twenty passes close by, large and out of focus.
    final crystal = kind < .09, near = kind > .95;
    final f = _Flake()
      ..x = _between(-.05, 1.05) * _size.width
      ..vy = near ? _between(120, 165) : _speed(z)
      ..z = near ? 1.6 : z
      ..r = crystal
          ? _between(6.5, 10.5)
          : near
          ? _between(8, 14)
          : 1.2 + z * 3.4
      ..phase = _between(0, 6.3)
      ..sway = _between(8, 26)
      ..spin = _between(-.9, .9)
      ..angle = _between(0, 6.3)
      ..crystal = crystal;
    _flakes.add(f);
    return f;
  }

  void _snow(double dt) {
    final calm = _clock > _snowUntil;
    if (!calm && look.has(SeasonEffect.snow)) {
      // They come in one after another, never a curtain.
      _owed += dt * _flakeCount / 9;
      while (_owed >= 1) {
        _owed -= 1;
        if (_flakes.length < _flakeCount) _addFlake();
      }
    }
    // What already lay on the bar as the page opened.
    if (_bar != null && _dusted < 1) {
      _dusted = math.min(1, _dusted + dt / 1.8);
      snowOnBar._dust(seasonOpenCurve(_dusted));
    }
    _wind *= math.exp(-dt * 2.4);
    final breeze = 9 * math.sin(_clock * .23) + _wind;
    final bar = _bar;
    _flakes = [
      for (final f in _flakes)
        if (_fall(f, dt, breeze, bar, calm)) f,
    ];
  }

  bool _fall(_Flake f, double dt, double breeze, Rect? bar, bool calm) {
    f
      ..age += dt
      ..phase += dt * 1.5
      ..angle += f.spin * dt;
    if (f.loose) {
      // Thrown up off the bar, or carried by the gust: the air slows it, then it falls like the rest.
      f.vx *= math.exp(-dt * 1.8);
      f.vy += (_speed(f.z) - f.vy) * math.min(1, dt * 2.2);
    }
    f
      ..x += (f.vx + breeze * (.4 + f.z * .8) + math.sin(f.phase) * f.sway) * dt
      ..y += f.vy * dt;
    if (bar != null && f.vy > 0 && f.y < bar.center.dy && f.y > bar.top - 20) {
      final top = snowOnBar._topAt(f.x - bar.left);
      if (top != null && f.y > bar.top + top) {
        snowOnBar._settle(f.x - bar.left, math.min(f.r, 4));
        return false;
      }
    }
    if (f.y > _size.height + 14) return false;
    if (!calm && !f.loose) {
      if (f.x < -24) {
        f.x = _size.width + 20;
      } else if (f.x > _size.width + 24) {
        f.x = -20;
      }
    }
    return f.x > -60 && f.x < _size.width + 60;
  }

  // ---- Fireworks ---------------------------------------------------------------
  void _addSpark(
    double x,
    double y,
    double vx,
    double vy,
    _Ink ink, {
    double? ttl,
    double? size,
    double drag = 2.4,
    double fall = 90,
    bool twinkle = false,
    double tail = .085,
  }) {
    if (_sparks.length > 760 * quality) return;
    _sparks.add(_Spark(x, y, vx, vy, ink, ttl ?? _between(.9, 1.4), size ?? _between(1.1, 1.9), drag, fall, twinkle, tail));
  }

  void _rocket(_Burst kind) {
    final h = _size.height, top = _between(.13, .4) * h, start = _bar?.top ?? h;
    // Enough to come to rest at `top` under its own weight.
    _rockets.add(
      _Rocket(
        _between(.16, .84) * _size.width,
        start,
        _between(-26, 26),
        -math.sqrt(2 * 620 * math.max(40, start - top)),
        top,
        kind,
        _pick(const [(_Ink.lime, _Ink.white), (_Ink.gold, _Ink.white), (_Ink.lime, _Ink.gold), (_Ink.gold, _Ink.red), (_Ink.white, _Ink.sky)]),
      ),
    );
  }

  void _explode(_Rocket r) {
    final (a, b) = r.inks;
    final size = (_size.shortestSide * .33).clamp(112.0, 210.0);
    _glows.add((x: r.x, y: r.y, at: _clock, ink: a, size: size * 2));
    switch (r.kind) {
      case _Burst.ball:
        // The points of a ball fly out together, hold their shape, then fall.
        final lean = _between(-.4, .4), c = math.cos(lean), s = math.sin(lean);
        for (final (bx, by) in _ball) {
          final rim = bx * bx + by * by > .9;
          _addSpark(
            r.x,
            r.y,
            (bx * c - by * s) * size * 3.4,
            (bx * s + by * c) * size * 3.4,
            rim ? a : b,
            ttl: _between(1.7, 2),
            drag: 3.4,
            fall: 26,
            size: rim ? 2 : 2.3,
          );
        }
      case _Burst.ring:
        // Two hoops, tilted as if seen from below.
        final tilt = _between(.62, 1), lean = _between(-.5, .5), c = math.cos(lean), s = math.sin(lean);
        for (final (n, speed, ink) in [(44, 2.9, a), (22, 1.5, b)]) {
          final count = n * quality;
          for (var i = 0; i < count; i++) {
            final angle = i / count * math.pi * 2, x = math.cos(angle), y = math.sin(angle) * tilt;
            _addSpark(r.x, r.y, (x * c - y * s) * size * speed, (x * s + y * c) * size * speed, ink, ttl: _between(1, 1.35));
          }
        }
      case _Burst.willow:
        _shell(r, 74, size * 2.2, _Ink.gold, drag: 1.75, fall: 150, ttl: (1.7, 2.3), twinkle: true, tail: .16);
      case _Burst.peony:
        _shell(r, 78, size * 2.95, a);
        _shell(r, 30, size * 1.45, b, ttl: (.8, 1.1));
    }
  }

  /// A ball of sparks: directions over a sphere, seen flat, so the rim is the densest.
  void _shell(
    _Rocket r,
    int n,
    double speed,
    _Ink ink, {
    (double, double) ttl = (.9, 1.4),
    double drag = 2.4,
    double fall = 90,
    bool twinkle = false,
    double tail = .085,
  }) {
    for (var i = 0; i < n * quality; i++) {
      final z = _between(-1, 1), flat = math.sqrt(1 - z * z), angle = _between(0, math.pi * 2), v = speed * _between(.9, 1.06);
      _addSpark(
        r.x,
        r.y,
        math.cos(angle) * flat * v,
        math.sin(angle) * flat * v,
        ink,
        ttl: _between(ttl.$1, ttl.$2),
        drag: drag,
        fall: fall,
        twinkle: twinkle || _random.nextDouble() < .3,
        tail: tail,
      );
    }
  }

  void _flyRockets(double dt) {
    final flying = <_Rocket>[];
    for (final r in _rockets) {
      r
        ..vy += 620 * dt
        ..x += r.vx * dt
        ..y += r.vy * dt;
      if (_random.nextDouble() < .8 * quality) {
        _addSpark(r.x, r.y, _between(-16, 16), _between(10, 70), _Ink.gold, ttl: _between(.25, .6), size: 1, drag: 1, tail: .03);
      }
      if (r.vy < -30 && r.y > r.top) {
        flying.add(r);
      } else {
        _explode(r);
      }
    }
    _rockets = flying;
  }

  void _flySparks(double dt) {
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
    _glows.removeWhere((g) => _clock - g.at >= .35);
  }

  // ---- Confetti ------------------------------------------------------------------
  void _cannon(int side, int n) {
    final reach = _size.width.clamp(340.0, 900.0), lift = _size.height.clamp(560.0, 900.0);
    for (var i = 0; i < n * quality; i++) {
      final ribbon = _random.nextDouble() < .28;
      _papers.add(
        _Paper(
          side < 0 ? -8 : _size.width + 8,
          (_bar?.top ?? _size.height) - _between(0, 40),
          -side * _between(.55, 1.75) * reach,
          -_between(1.05, 1.9) * lift,
          ribbon ? _between(3, 4) : _between(6, 9),
          ribbon ? _between(13, 19) : _between(7, 11),
          _between(0, 6.3),
          _between(-5, 5),
          _between(0, 6.3),
          _between(5, 12),
          _pick(const [_Ink.lime, _Ink.gold, _Ink.white, _Ink.lime, _Ink.gold, _Ink.red, _Ink.green]),
          _between(18, 46),
        ),
      );
    }
  }

  void _flyPapers(double dt) {
    final slowing = math.exp(-2.1 * dt), end = (_bar?.top ?? _size.height) + 20;
    for (final p in _papers) {
      p
        ..vx *= slowing
        // Thrown hard, then it flutters down no faster than paper does.
        ..vy = math.min(p.vy * slowing + 760 * dt, 210)
        ..angle += p.spin * dt
        ..flip += p.turn * dt
        ..x += (p.vx + math.sin(p.flip * .6) * p.sway) * dt
        ..y += p.vy * dt;
    }
    _papers.removeWhere((p) => p.y >= end);
  }

  // ---- A page changing -----------------------------------------------------------
  void _turnPage(double dt) {
    final sweep = _sweep;
    if (sweep != null) {
      final p = sweep();
      if (p >= 1) {
        _sweep = null;
      } else if (p > 0) {
        final x = seasonWindEdge(p, _size.width);
        for (var n = 190 * quality * dt; _random.nextDouble() < n; n--) {
          _addFlake()
            ..x = x + _between(-60, 40)
            ..y = _random.nextDouble() * _size.height
            ..vx = _between(120, 520)
            ..vy = _between(-40, 60)
            ..z = _between(.3, 1)
            ..loose = true;
        }
      }
    }
    final opening = _opening;
    if (opening != null) {
      final p = opening.progress();
      if (p >= 1) {
        _opening = null;
      } else if (p > 0) {
        final r = seasonOpenCurve(p) * opening.reach;
        for (var n = 1500 * quality * dt; _random.nextDouble() < n; n--) {
          // Most of the ring may be off the screen: a few tries at a place on it.
          for (var i = 0; i < 4; i++) {
            final a = _between(0, math.pi * 2), c = math.cos(a), s = math.sin(a);
            final x = opening.at.dx + c * r, y = opening.at.dy + s * r;
            if (x < 0 || x > _size.width || y < 0 || y > _size.height) continue;
            final speed = _between(40, 420);
            _addSpark(
              x,
              y,
              c * speed,
              s * speed,
              _pick(const [_Ink.gold, _Ink.gold, _Ink.lime, _Ink.white]),
              ttl: _between(.22, .7),
              size: _between(.9, 1.7),
              drag: 3,
              fall: 180,
              twinkle: _random.nextDouble() < .4,
            );
            break;
          }
        }
      }
    }
  }

  // ---- The loop --------------------------------------------------------------------
  bool get _busy =>
      _events.isNotEmpty ||
      _flakes.isNotEmpty ||
      _rockets.isNotEmpty ||
      _sparks.isNotEmpty ||
      _papers.isNotEmpty ||
      _sweep != null ||
      _opening != null ||
      (look.has(SeasonEffect.snow) && _clock <= _snowUntil) ||
      (look.has(SeasonEffect.lights) && _clock <= _bulbsUntil + SeasonBulbs.settle);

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
    _flyRockets(dt);
    _turnPage(dt);
    _flySparks(dt);
    _flyPapers(dt);
    if (look.has(SeasonEffect.lights)) SeasonBulbs.at(_clock, _bulbsUntil);
    // Nothing in the air: it rests; what lies on the bar stays.
    if (!_busy) _ticker.stop();
    notifyListeners();
  }

  void _wake() {
    if (_ticker.isActive) return;
    _last = null;
    _measure();
    _ticker.start();
  }

  void _after(double seconds, VoidCallback run) {
    _events.add((at: _clock + seconds, run: run));
    _wake();
  }

  void _volley(List<_Burst> kinds, double first, double apart) {
    for (final (i, k) in kinds.indexed) {
      _after(first + i * apart + _between(0, .22), () => _rocket(k));
    }
  }

  void _twinkle(double seconds) {
    if (!look.has(SeasonEffect.lights)) return;
    _bulbsUntil = math.max(_bulbsUntil, _clock + seconds);
    _wake();
  }

  /// The show as the app opens.
  void arrive() {
    if (look.has(SeasonEffect.snow)) {
      // It was falling already: flakes show in their places, not from the top one by one.
      _snowUntil = _clock + 32;
      _dusted = 0;
      _wake();
      for (var i = 0; i < _flakeCount * .75; i++) {
        _addFlake()
          ..y = _between(0, .96) * _floor
          ..age = _between(-.5, .2);
      }
    }
    if (look.has(SeasonEffect.fireworks)) _volley(const [_Burst.peony, _Burst.ring, _Burst.ball, _Burst.willow, _Burst.peony], .2, 1.05);
    if (look.has(SeasonEffect.confetti)) {
      _after(look.has(SeasonEffect.fireworks) ? 2.6 : .3, () {
        _cannon(-1, 34);
        _cannon(1, 34);
      });
    }
    _twinkle(32);
  }

  /// Snow and lights go on for this many seconds; 0: nothing new, only what is
  /// in the air lands.
  void linger(double seconds) {
    _measure();
    if (seconds <= 0) {
      _events = [];
      _snowUntil = math.min(_snowUntil, _clock);
      _bulbsUntil = math.min(_bulbsUntil, _clock);
      return;
    }
    if (look.has(SeasonEffect.snow)) {
      _snowUntil = math.max(_snowUntil, _clock + seconds);
      _wake();
    }
    _twinkle(seconds);
  }

  /// A page comes in, from where the screen was touched. [progress] (0 to 1)
  /// is the page's own, so the sparks and the snow stay on its edge.
  void turn(Offset at, double Function() progress) {
    if (!look.transition || _size.isEmpty) return;
    if (look.occasion == Occasion.christmas) {
      _sweep = progress;
      _wind = 420;
      // What lay on the bar is blown off it.
      final bar = _bar;
      if (bar != null) {
        for (final (x, y) in snowOnBar._blow(() => _random.nextDouble() < .8 * quality)) {
          _addFlake()
            ..x = bar.left + x
            ..y = bar.top + y
            ..vx = _between(60, 260)
            ..vy = -_between(50, 170)
            ..z = _between(.2, .7)
            ..r = _between(1, 2.4)
            ..crystal = false
            ..loose = true;
        }
      }
    } else {
      _opening = (progress: progress, at: at, reach: seasonReach(at, _size));
    }
    _wake();
  }

  /// A few more rockets (coming back to the home page).
  void salute() {
    if (!look.has(SeasonEffect.fireworks)) return;
    _volley([_random.nextBool() ? _Burst.ball : _Burst.ring, _Burst.peony], .5, .8);
  }

  /// The new year begins.
  void midnight() {
    if (look.has(SeasonEffect.snow)) _snowUntil = _clock + 40;
    if (look.has(SeasonEffect.fireworks) || !look.has(SeasonEffect.snow)) {
      const b = _Burst.ball, p = _Burst.peony, r = _Burst.ring, w = _Burst.willow;
      _volley(const [b, p, r, w, p, b, r, p, w, r, p, b, w, p, r, b], 0, .62);
    }
    if (look.has(SeasonEffect.confetti)) {
      for (final at in const [.4, 4.2, 8.0]) {
        _after(at, () {
          _cannon(-1, 44);
          _cannon(1, 44);
        });
      }
    }
    _twinkle(24);
  }

  /// Put away at once (a conversation has the screen to itself).
  void clear() {
    _flakes = [];
    _rockets = [];
    _sparks = [];
    _papers = [];
    _glows = [];
    _events = [];
    _sweep = null;
    _opening = null;
    _snowUntil = math.min(_snowUntil, _clock);
    _bulbsUntil = math.min(_bulbsUntil, _clock);
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    snowOnBar.dispose();
    _art.dispose();
    SeasonBulbs.rest();
    super.dispose();
  }

  // ---- Drawing -----------------------------------------------------------------------
  void paint(Canvas canvas, {required bool dark}) {
    if (_size.isEmpty) return;
    _paintFireworks(canvas, dark);
    _paintPapers(canvas, dark);
    _paintSnow(canvas, dark);
    _paintTurn(canvas, dark);
  }

  final _sprites = _Sprites(1900);
  final _mesh = Float32List(6 * 800), _meshInk = Int32List(3 * 800);

  void _paintSnow(Canvas canvas, bool dark) {
    // White is not seen on a white page: there it falls in a cold blue.
    final tint = dark ? 0xFFFFFF : 0x86A9C4;
    for (final f in _flakes) {
      final light = (f.crystal ? (dark ? .8 : .9) : (f.z > 1 ? .2 : .45 + f.z * .5)) * f.age.clamp(0.0, 1.0);
      if (light <= 0) continue;
      if (f.crystal) {
        _sprites.add(_Art.crystal, f.x, f.y, f.r * 2, _argb(tint, light), f.angle);
      } else {
        _sprites.add(f.z > .82 ? _Art.far : (f.z > .45 ? _Art.mid : _Art.sharp), f.x, f.y, f.r * 2.4, _argb(tint, light));
      }
    }
    _sprites.draw(canvas, _art.atlas, Paint()..filterQuality = FilterQuality.low);
  }

  static double _lightOf(_Spark s) {
    final left = 1 - s.age / s.ttl;
    final light = left > .5 ? 1.0 : left / .5;
    return s.twinkle && left < .55 ? light * (.35 + .65 * math.sin(s.age * 24 + s.x).abs()) : light;
  }

  void _paintFireworks(Canvas canvas, bool dark) {
    if (_sparks.isEmpty && _rockets.isEmpty && _glows.isEmpty) return;
    // Light adds up in the dark; on a light page it is colour.
    final paint = Paint()
      ..filterQuality = FilterQuality.low
      ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver;
    for (final g in _glows) {
      _sprites.add(_Art.halo, g.x, g.y, g.size, _argb(g.ink.on(dark), .2 * (1 - (_clock - g.at) / .35)));
    }
    var n = 0;
    void comet(double x, double y, double nx, double ny, double tx, double ty, int ink) {
      if (n >= 800) return;
      _mesh
        ..[n * 6] = x - nx
        ..[n * 6 + 1] = y - ny
        ..[n * 6 + 2] = x + nx
        ..[n * 6 + 3] = y + ny
        ..[n * 6 + 4] = tx
        ..[n * 6 + 5] = ty;
      _meshInk
        ..[n * 3] = ink
        ..[n * 3 + 1] = ink
        ..[n * 3 + 2] = ink & 0xFFFFFF;
      n++;
    }

    for (final s in _sparks) {
      final light = _lightOf(s), half = s.size * (.4 + (1 - s.age / s.ttl) * .35), speed = math.sqrt(s.vx * s.vx + s.vy * s.vy);
      // A comet: round at its head, thinning out over the way it has just come.
      final reach = math.min(speed * s.tail, speed * s.age);
      if (reach > half * 2) {
        final ux = s.vx / speed, uy = s.vy / speed;
        comet(s.x, s.y, uy * half, -ux * half, s.x - ux * reach, s.y - uy * reach, _argb(s.ink.on(dark), light * .75));
      }
      _sprites.add(_Art.halo, s.x, s.y, s.size * 6.5, _argb(s.ink.on(dark), light * (dark ? .85 : .5)));
    }
    for (final r in _rockets) {
      comet(r.x, r.y, .9, 0, r.x - r.vx * .075, r.y + math.min(-r.vy * .075, 60), _argb(dark ? 0xFFE2A0 : _Ink.gold.day, .9));
      _sprites.add(_Art.halo, r.x, r.y, 18, _argb(_Ink.gold.on(dark), 1));
    }
    if (n > 0) {
      final tails = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_mesh, 0, n * 6), colors: Int32List.sublistView(_meshInk, 0, n * 3));
      canvas.drawVertices(tails, BlendMode.dst, Paint()..blendMode = paint.blendMode);
      tails.dispose();
    }
    for (final s in _sparks) {
      // White-hot as it leaves the shell.
      final ink = dark && s.age < .3 ? 0xFFFFFF : s.ink.on(dark);
      _sprites.add(_Art.dot, s.x, s.y, s.size * (.8 + (1 - s.age / s.ttl) * .7), _argb(ink, _lightOf(s)));
    }
    _sprites.draw(canvas, _art.atlas, paint);
  }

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
      ink.fillRange(i * 4, i * 4 + 4, _argb(p.ink.on(dark), face > 0 ? 1 : .62));
      order.setAll(i * 6, [i * 4, i * 4 + 1, i * 4 + 2, i * 4, i * 4 + 2, i * 4 + 3]);
    }
    final papers = ui.Vertices.raw(ui.VertexMode.triangles, at, colors: ink, indices: order);
    canvas.drawVertices(papers, BlendMode.dst, Paint());
    papers.dispose();
  }

  void _paintTurn(Canvas canvas, bool dark) {
    final sweep = _sweep;
    if (sweep != null) {
      final p = sweep();
      if (p > 0 && p < 1) {
        // The page's own edge ([SeasonReveal]): it leans with the wind.
        canvas.save();
        canvas.transform(
          Float64List.fromList([1, 0, 0, 0, -2 * seasonLean / _size.height, 1, 0, 0, 0, 0, 1, 0, seasonWindEdge(p, _size.width) + seasonLean, 0, 0, 1]),
        );
        final loose = Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color.fromRGBO(255, 255, 255, math.min(1, math.sin(p * math.pi) * 1.6))
          ..colorFilter = dark ? null : const ColorFilter.mode(Color(0xFF9DBBD2), BlendMode.modulate);
        final powder = _art.powder;
        for (var y = 0.0; y < _size.height; y += _Art.powderSize.height) {
          canvas.drawImageRect(
            powder,
            Offset.zero & Size(powder.width.toDouble(), powder.height.toDouble()),
            Offset(-_Art.powderSize.width / 2, y) & _Art.powderSize,
            loose,
          );
        }
        canvas.restore();
      }
    }
    final opening = _opening;
    if (opening != null) {
      final p = opening.progress();
      if (p > 0 && p < 1) {
        for (final (width, alpha) in const [(16.0, .1), (6.0, .22), (1.6, .9)]) {
          canvas.drawCircle(
            opening.at,
            seasonOpenCurve(p) * opening.reach,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = width
              ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver
              ..color = Color(_argb(_Ink.gold.on(dark), alpha * (1 - p * .7))),
          );
        }
      }
    }
  }
}

/// How far a circle from [at] goes to cover the whole of [size].
double seasonReach(Offset at, Size size) => Offset(math.max(at.dx, size.width - at.dx), math.max(at.dy, size.height - at.dy)).distance;

/// The snow lying on the tab bar's pill, column by column.
class SeasonCap extends ChangeNotifier {
  SeasonCap._();

  Size _pill = Size.zero;
  Float64List _lying = Float64List(0);

  static const _step = SeasonStage._column;

  void _fit(Size pill) {
    if (pill == _pill) return;
    _pill = pill;
    _lying = Float64List((pill.width / _step).ceil() + 1);
  }

  /// How much of a drift a place holds, from the pill's sloping ends (none) in.
  double _hold(double x) => _smooth((math.min(x, _pill.width - x) - _pill.height * .14) / (_pill.height * .5));

  /// The glass itself at [x], from the pill's top; null where it is too steep to lie on.
  double? _glass(double x) {
    final r = _pill.height / 2, from = math.min(x, _pill.width - x);
    if (from < r * .28) return null;
    return from >= r ? 0 : r - math.sqrt(r * r - (r - from) * (r - from));
  }

  double? _topAt(double x) {
    final glass = _glass(x);
    return glass == null ? null : glass - _lying[(x / _step).round().clamp(0, _lying.length - 1)];
  }

  /// Not a ruler's line: every column has a height of its own it won't pass.
  double _most(int c) => (7 + 2.8 * math.sin(c * .55) + 1.6 * math.sin(c * 1.7 + 1)) * _hold(c * _step);

  void _settle(double x, double r) {
    final i = (x / _step).round();
    for (var k = -2; k <= 2; k++) {
      final c = i + k;
      if (c < 0 || c >= _lying.length) continue;
      _lying[c] = math.min(_most(c), _lying[c] + r * (.34 - k.abs() * .1));
    }
    notifyListeners();
  }

  void _dust(double p) {
    for (var c = 0; c < _lying.length; c++) {
      _lying[c] = math.max(_lying[c], _most(c) * .42 * p);
    }
    notifyListeners();
  }

  /// The wind takes it: where the flakes it lifts start from.
  List<(double, double)> _blow(bool Function() lifts) {
    final up = [
      for (var c = 0; c < _lying.length; c += 2)
        if (_lying[c] > 1.5 && lifts()) (c * _step, (_glass(c * _step) ?? 0) - _lying[c]),
    ];
    for (var c = 0; c < _lying.length; c++) {
      _lying[c] *= .25;
    }
    notifyListeners();
    return up;
  }

  /// Drawn with the pill's top left corner at the canvas's own.
  void paint(Canvas canvas, {required bool dark}) {
    if (!_lying.any((h) => h > .4)) return;
    final top = <Offset>[], under = <Offset>[];
    for (var c = 0; c < _lying.length; c++) {
      final x = math.min(c * _step, _pill.width), glass = _glass(x);
      if (glass == null) continue;
      top.add(Offset(x, glass - _lying[c]));
      under.add(Offset(x, glass + .8));
    }
    if (top.length < 3) return;
    final edge = Path()..moveTo(top.first.dx, top.first.dy);
    for (var i = 1; i < top.length - 1; i++) {
      final mid = (top[i] + top[i + 1]) / 2;
      edge.quadraticBezierTo(top[i].dx, top[i].dy, mid.dx, mid.dy);
    }
    edge.lineTo(top.last.dx, top.last.dy);
    final snow = Path.from(edge);
    for (final u in under.reversed) {
      snow.lineTo(u.dx, u.dy);
    }
    snow.close();
    canvas.drawPath(
      snow,
      Paint()
        ..shader = ui.Gradient.linear(const Offset(0, -10), const Offset(0, 6), [
          const Color(0xFFFFFFFF),
          dark ? const Color(0xFFC9DEEC) : const Color(0xFFB4CFE2),
        ]),
    );
    // White on a white page needs an edge.
    if (!dark) {
      canvas.drawPath(
        edge,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8
          ..color = const Color(0xFFA9C4D8),
      );
    }
  }
}

/// How bright the two halves of the string of lights are: they take turns
/// while the show goes on, and both stay lit once it rests.
abstract final class SeasonBulbs {
  static final ValueNotifier<(double, double)> light = ValueNotifier(_lit);
  static const _lit = (1.0, 1.0);

  /// How long they take to come to rest, in seconds.
  static const settle = .7;

  static double _of(double t) {
    final p = t % 3.2 / 3.2;
    final dim = p < .35
        ? 0.0
        : p < .5
        ? _smooth((p - .35) / .15)
        : p < .85
        ? 1.0
        : 1 - _smooth((p - .85) / .15);
    return 1 - .88 * dim;
  }

  static void at(double clock, double until) {
    final rest = ((clock - until) / settle).clamp(0.0, 1.0);
    light.value = rest >= 1 ? _lit : (math.max(rest, _of(clock)), math.max(rest, _of(clock + 1.6)));
  }

  static void rest() => light.value = _lit;
}

/// Pieces of the atlas, gathered and drawn in one go.
class _Sprites {
  _Sprites(this.most) : _place = Float32List(4 * most), _from = Float32List(4 * most), _tint = Int32List(most);

  final int most;
  final Float32List _place, _from;
  final Int32List _tint;
  int _n = 0;

  /// [piece] in the middle of ([x], [y]), [size] wide, turned by [angle].
  void add(Rect piece, double x, double y, double size, int tint, [double angle = 0]) {
    if (_n >= most) return;
    final scale = size / piece.width, c = scale * math.cos(angle), s = scale * math.sin(angle), half = piece.width / 2, i = _n * 4;
    _place
      ..[i] = c
      ..[i + 1] = s
      ..[i + 2] = x - c * half + s * half
      ..[i + 3] = y - s * half - c * half;
    _from
      ..[i] = piece.left
      ..[i + 1] = piece.top
      ..[i + 2] = piece.right
      ..[i + 3] = piece.bottom;
    _tint[_n++] = tint;
  }

  void draw(Canvas canvas, ui.Image atlas, Paint paint) {
    if (_n > 0) {
      canvas.drawRawAtlas(
        atlas,
        Float32List.sublistView(_place, 0, _n * 4),
        Float32List.sublistView(_from, 0, _n * 4),
        Int32List.sublistView(_tint, 0, _n),
        BlendMode.modulate,
        null,
        paint,
      );
    }
    _n = 0;
  }
}

/// The few pictures everything is made of, drawn once.
class _Art {
  static const sharp = Rect.fromLTWH(0, 0, 96, 96), mid = Rect.fromLTWH(104, 0, 96, 96), far = Rect.fromLTWH(208, 0, 96, 96);
  static const crystal = Rect.fromLTWH(312, 0, 144, 144), halo = Rect.fromLTWH(464, 0, 128, 128), dot = Rect.fromLTWH(600, 0, 64, 64);
  static const powderSize = Size(260, 420);

  late final ui.Image atlas = _draw(const Size(664, 144), (canvas) {
    for (final (piece, soft) in const [(sharp, 0.0), (mid, .18), (far, .4)]) {
      canvas.drawRect(
        piece,
        Paint()
          ..shader = ui.Gradient.radial(piece.center, piece.width / 2, const [Color(0xFFFFFFFF), Color(0xEBF4FAFF), Color(0x00E2F0FF)], [0, .62 - soft, 1]),
      );
    }
    _drawCrystal(canvas, crystal.center, crystal.width / 2);
    canvas.drawRect(
      halo,
      Paint()..shader = ui.Gradient.radial(halo.center, halo.width / 2, const [Color(0xFFFFFFFF), Color(0x88FFFFFF), Color(0x00FFFFFF)], const [0, .25, 1]),
    );
    canvas.drawCircle(dot.center, 30, Paint()..color = const Color(0xFFFFFFFF));
  });

  /// Loose snow in the air, thick in the middle: the edge of a page swept in.
  late final ui.Image powder = _draw(powderSize * 2, (canvas) {
    final random = math.Random(5);
    canvas.scale(2);
    canvas.drawRect(
      Offset.zero & powderSize,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(powderSize.width, 0),
          const [Color(0x00EBF5FF), Color(0x80F0F8FF), Color(0x00EBF5FF)],
          const [0, .5, 1],
        ),
    );
    for (var i = 0; i < 460; i++) {
      // Two dice: most of it near the middle.
      final x = (random.nextDouble() + random.nextDouble()) / 2;
      canvas.drawCircle(
        Offset(x * powderSize.width, random.nextDouble() * powderSize.height),
        (.6 + random.nextDouble() * 2.6) * (1.2 - (x - .5).abs()),
        Paint()..color = Color.fromRGBO(250, 253, 255, .35 + random.nextDouble() * .6),
      );
    }
  });

  static void _drawCrystal(Canvas canvas, Offset at, double m) {
    final arm = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xF2F0F9FF);
    canvas.save();
    canvas.translate(at.dx, at.dy);
    for (var i = 0; i < 6; i++) {
      canvas.drawLine(Offset.zero, Offset(0, -m + 10), arm..strokeWidth = 6);
      arm.strokeWidth = 4.8;
      for (final (where, reach) in const [(.42, 16.0), (.68, 13.0)]) {
        final y = -m * where;
        canvas.drawPath(
          Path()
            ..moveTo(-reach, y - reach * .75)
            ..lineTo(0, y)
            ..lineTo(reach, y - reach * .75),
          arm,
        );
      }
      canvas.rotate(math.pi / 3);
    }
    canvas.restore();
  }

  ui.Image _draw(Size size, void Function(Canvas) draw) {
    final recorder = ui.PictureRecorder();
    draw(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(size.width.ceil(), size.height.ceil());
    picture.dispose();
    _made.add(image);
    return image;
  }

  final _made = <ui.Image>[];

  void dispose() {
    for (final i in _made) {
      i.dispose();
    }
  }
}
