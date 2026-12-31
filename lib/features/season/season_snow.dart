// The snow on the tab bar, alive: it falls, gathers into the app's name, heaped
// and lit like the snow it is (season_relief.dart), and stays loose enough to
// play with. A tap bursts it, a quick swipe scatters it, a slow finger rolls it
// into a ball that is thrown when let go. Left alone, the wind writes the name
// again, from right to left. On the other tabs the same snow lies deeper along
// the bar.
//
// The name is one picture cut into grains: at rest they are that picture, on
// the move each is a clump of snow of its own. The site's is the same
// (src/components/season/season-snow.ts).
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

import 'season_art.dart';
import 'season_relief.dart';

enum _Is { falling, home, loose, lying, rolled, thrown, gone }

/// What the hand should feel.
enum SnowFeel { grip, burst, land }

class _Grain {
  _Grain(this.piece, math.Random random)
    : size = (3 + random.nextDouble() * 2.2) * (random.nextDouble() < .1 ? 1.4 : 1) * (.4 + .6 * piece.mass),
      clump = SeasonArt.clumps[random.nextInt(SeasonArt.clumps.length)],
      angle = random.nextDouble() * 6.3,
      spin = random.nextDouble() * 6 - 3,
      tone = random.nextDouble(),
      phase = random.nextDouble() * 6.3;

  /// Its place in the name, and in the name's picture.
  final SnowPiece piece;
  final double size, spin, tone, phase;
  final Rect clump;
  double angle;

  /// How much of it is there, 0 to 1, and for how long it has been going home.
  double seen = 1, since = 9;

  /// Seen on its way down; the others gather round where it lands.
  bool flake = false;
  double x = 0, y = 0, vx = 0, vy = 0, hx = 0, hy = 0, wait = 0;
  _Is now = _Is.home;

  double get off => (x - hx).abs() + (y - hy).abs();
  bool get settled => now == _Is.home && wait <= 0 && seen == 1 && x == hx && y == hy;

  /// Loose at first, then a part of the whole.
  double get formed => ((seen - .55) / .45).clamp(0.0, 1.0);
}

/// Powder in the air: a puff that thins out, or ([clump]) a tiny flake the wind takes.
class _Dust {
  _Dust(this.x, this.y, this.vx, this.vy, this.size, this.light, this.ttl, this.clump);

  double x, y, vx, vy, size, age = 0;
  final double light, ttl;
  final Rect? clump;
}

class _Glint {
  _Glint(this.x, this.y, this.ttl);

  final double x, y, ttl;
  double age = 0;
}

double _smooth(double v) {
  final t = v.clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Everything in it is measured from the pill's top left corner; up is less than 0.
class SeasonSnow extends ChangeNotifier {
  SeasonSnow({required TickerProvider vsync, this.onFeel, math.Random? random}) : _random = random ?? math.Random() {
    _ticker = vsync.createTicker(_tick);
  }

  final void Function(SnowFeel)? onFeel;
  final math.Random _random;
  late final Ticker _ticker;

  /// How wide the name is.
  static const nameWidth = 122.0;

  /// From the pill's ends to the screen's.
  static const side = 21.0;

  /// How long the name takes to build up, in seconds.
  static const _builds = 4.2;
  static const _column = 4.0, _biggestBall = 230;

  Size _pill = Size.zero;
  SnowName _name = const SnowName(size: Size.zero, pieces: []);
  SnowDrift? _drift;
  final List<_Grain> _all = [];
  final List<_Dust> _dust = [];
  final List<_Glint> _glints = [];
  List<double> _heap = const [];

  /// How much of the deeper snow lies in each part of the bar, 0 to 1.
  List<double> _full = const [];
  bool _word = true, _gone = false;

  /// Everything lies where it belongs: one picture, nothing to work out.
  bool _calm = false, _bare = false;

  double _clock = 0, _awakeUntil = 0, _busyUntil = 0, _touchedAt = -99, _laidAt = 0;
  Duration? _last;

  // The finger, and the ball under it or in the air.
  Offset? _finger;
  Offset _speed = Offset.zero, _ball = Offset.zero, _ballSpeed = Offset.zero;
  Duration? _fingerAt;
  double _pressedAt = 0, _travelled = 0, _lift = 0, _turned = 0;
  final List<_Grain> _held = [];
  bool _flying = false, _broken = false;

  @visibleForTesting
  ({int home, int held, int astray}) get count => (
    home: _all.where((g) => g.now == _Is.home && g.seen > 0).length,
    held: _held.length,
    astray: _all.where((g) => g.now == _Is.loose || g.now == _Is.lying || g.now == _Is.gone).length,
  );
  bool get running => _ticker.isActive;

  /// How far the name stands above the bar.
  double get tall => _word ? _name.size.height + 4 : 0;

  double _between(double a, double b) => a + _random.nextDouble() * (b - a);

  // ---- The bar under it ------------------------------------------------------
  double _hold(double x) => SnowDrift.hold(_pill, x);

  /// The top of the snow that always lies on it.
  double? _ground(double x) {
    final glass = SnowDrift.glass(_pill, x);
    return glass == null ? null : glass - SnowDrift.thick(x) * _hold(x);
  }

  /// What a grain comes to lie on.
  double? _floor(double x) {
    final ground = _ground(x);
    return ground == null ? null : ground - _full[_columnAt(x)] * SnowDrift.deeper(x) * _hold(x);
  }

  /// [sharp]: the screen's own dots to a pixel.
  void fit(Size pill, {double sharp = 1}) {
    if (pill == _pill || pill.isEmpty) return;
    _pill = pill;
    _heap = List.filled((pill.width / _column).ceil() + 1, 0);
    _full = List.filled(_heap.length, _word ? 0 : 1);
    _settleHomes(at: true);
    unawaited(_lay(pill, math.min(sharp, 3)));
  }

  Future<void> _lay(Size pill, double sharp) async {
    final drift = await SnowDrift.along(pill, sharp);
    if (_gone || pill != _pill) return drift.dispose();
    if (_drift == null) _laidAt = _clock;
    _drift?.dispose();
    _drift = drift;
    _bare = false;
    stir(4);
  }

  void write(SnowName name) {
    _name = name;
    // From right to left, as it is read.
    _all
      ..clear()
      ..addAll([for (final p in name.pieces) _Grain(p, _random)]);
    _settleHomes(at: true);
    _sprites = SeasonSprites(_all.length * 2 + 120);
    _pieces = SeasonSprites(_all.length);
  }

  /// The name (the home page) or a drift along the bar.
  bool get word => _word;
  set word(bool v) {
    if (v == _word) return;
    _word = v;
    if (_all.isEmpty || _pill.isEmpty) return;
    _settleHomes();
    for (final g in _all) {
      if (g.now != _Is.home) continue;
      g
        ..wait = _between(0, .3)
        ..since = .45
        ..seen = math.max(.01, g.seen);
    }
    _busyUntil = _clock + 2;
    stir();
  }

  /// The name's own corner, a little sunk in what lies on the bar.
  Offset get _corner => Offset((_pill.width - _name.size.width) / 2, (_ground(_pill.width / 2) ?? 0) + 1.6 - _name.size.height);

  void _settleHomes({bool at = false}) {
    _calm = false;
    if (_pill.isEmpty || _all.isEmpty) return;
    final corner = _corner, from = _pill.height * .24, long = _pill.width - from * 2;
    for (final (i, g) in _all.indexed) {
      if (_word) {
        g
          ..hx = corner.dx + g.piece.at.dx
          ..hy = corner.dy + g.piece.at.dy;
      } else {
        final x = from + long * (1 - (i + g.tone) / (_all.length + 1));
        g
          ..hx = x
          ..hy = (_ground(x) ?? 0) - (g.phase * 7) % 1 * SnowDrift.deeper(x) * _hold(x);
      }
      if (at && g.now == _Is.home) {
        g
          ..x = g.hx
          ..y = g.hy;
      }
    }
  }

  // ---- What happens to it ----------------------------------------------------
  /// It begins to fall: the name builds up from its foot.
  void arrive() {
    if (_all.isEmpty || _pill.isEmpty) return;
    for (final g in _all) {
      final low = _word ? 1 - g.piece.at.dy / math.max(1, _name.size.height) : _random.nextDouble();
      _drop(g, low * _builds + _between(0, .9));
    }
    _full.fillRange(0, _full.length, 0);
    _busyUntil = _clock + 9;
    stir();
  }

  void _drop(_Grain g, double wait) {
    _calm = false;
    g
      ..flake = _random.nextDouble() < .34
      ..seen = 0
      ..since = 9
      ..vx = 0;
    if (g.flake) {
      g
        ..now = _Is.falling
        ..wait = wait
        ..vy = _between(48, 88)
        ..x = g.hx + _between(-60, 60)
        ..y = g.hy - _between(120, 175);
    } else {
      // It gathers where the others land.
      g
        ..now = _Is.home
        ..wait = wait + _between(1.4, 2.6)
        ..vy = 0
        ..x = g.hx
        ..y = g.hy;
    }
  }

  /// It moves on for a while; then it rests, so a phone left open isn't kept busy.
  void stir([double seconds = 75]) {
    _awakeUntil = math.max(_awakeUntil, _clock + seconds);
    if (_ticker.isActive || _all.isEmpty) return;
    _bare = false;
    _last = null;
    _ticker.start();
  }

  /// Where a touch is the snow's own, never the bar's.
  bool covers(Offset p) {
    if (_all.isEmpty || p.dy >= 0) return false;
    if (p.dy > -13 && p.dx > 8 && p.dx < _pill.width - 8) return true;
    return _word && (p.dx - _pill.width / 2).abs() < _name.size.width / 2 + 12 && p.dy > -_name.size.height - 14;
  }

  /// A finger comes down on it. [lift]: how far over the finger the ball is
  /// held, to be seen.
  void press(Offset at, Duration time, {double lift = 0}) {
    if (_flying) _splash();
    _finger = at;
    _fingerAt = time;
    _lift = lift;
    _speed = Offset.zero;
    _travelled = 0;
    _pressedAt = _touchedAt = _clock;
    _ball = at;
    _turned = 0;
    stir();
  }

  void move(Offset at, Duration time) {
    final from = _finger, before = _fingerAt;
    if (from == null || before == null) return;
    final d = at - from, dt = math.max(.004, (time - before).inMicroseconds / 1e6);
    _travelled += d.distance;
    _speed = Offset.lerp(_speed, d / dt, .5)!;
    _finger = at;
    _fingerAt = time;
    _touchedAt = _clock;
  }

  void release() {
    final at = _finger;
    if (at == null) return;
    _finger = null;
    _touchedAt = _clock;
    if (_held.length >= 10) {
      _flying = true;
      final fast = _speed.distance;
      _ballSpeed = fast > 760 ? _speed * (760 / fast) : _speed;
      for (final g in _held) {
        g.now = _Is.thrown;
      }
      return;
    }
    for (final g in _held) {
      _loosen(g, _between(-20, 20), _between(-40, 0));
    }
    _held.clear();
    if (_clock - _pressedAt < .25 && _travelled < 12) _burst(at);
  }

  void _loosen(_Grain g, double vx, double vy) {
    if (g.now == _Is.lying) {
      final c = _columnAt(g.x);
      _heap[c] = math.max(0, _heap[c] - .9);
    }
    g
      ..now = _Is.loose
      ..wait = 0
      ..seen = 1
      ..vx = vx
      ..vy = vy;
    _broken = true;
    _calm = false;
  }

  /// [size] wide at first. [flake]: of its own shape, not a puff.
  void _powder(double x, double y, double vx, double vy, double size, double light, double ttl, {bool flake = false}) {
    if (_dust.length < 70) _dust.add(_Dust(x, y, vx, vy, size, light, ttl, flake ? SeasonArt.clumps[_random.nextInt(SeasonArt.clumps.length)] : null));
  }

  static bool _still(_Grain g) => (g.now == _Is.home && g.seen > 0) || g.now == _Is.lying || g.now == _Is.loose;

  void _burst(Offset at) {
    var hit = false;
    for (final g in _all) {
      if (!_still(g)) continue;
      final dx = g.x - at.dx, dy = g.y - at.dy, d = math.sqrt(dx * dx + dy * dy);
      if (d > 30) continue;
      hit = true;
      final push = 50 + 190 * (1 - d / 30), from = math.max(d, 1);
      _loosen(g, dx / from * push + _between(-34, 34), dy / from * push - _between(50, 150));
    }
    if (!hit) return;
    for (var i = 0; i < 9; i++) {
      _powder(at.dx + _between(-16, 16), at.dy + _between(-12, 9), _between(-60, 60), _between(-56, -6), _between(9, 22), .4, _between(.5, 1.1));
    }
    onFeel?.call(SnowFeel.burst);
  }

  /// A tab was pressed under it: what lies near hops.
  void knock(double x) {
    if (_ticker.muted) return;
    for (final g in _all) {
      final d = (g.x - x).abs();
      if (g.now != _Is.home || g.seen < 1 || d > 42) continue;
      g
        ..vy -= _between(50, 120) * (1 - d / 42)
        ..y -= .2;
    }
    for (var i = 0; i < 4; i++) {
      _powder(x + _between(-20, 20), _floor(x) ?? 0, _between(-24, 24), _between(-26, -8), _between(1.2, 2.4), .9, _between(.5, 1), flake: true);
    }
    _calm = false;
    _busyUntil = math.max(_busyUntil, _clock + 1);
    stir();
  }

  // ---- The loop ----------------------------------------------------------------
  bool get _busy => !_calm || _flying || _finger != null || _clock < _busyUntil;

  void _tick(Duration elapsed) {
    final last = _last;
    // At rest only the wind and the light play on it: 30 times a second are plenty.
    if (last != null && !_busy && elapsed - last < const Duration(milliseconds: 32)) return;
    _last = elapsed;
    final dt = last == null ? .016 : math.min((elapsed - last).inMicroseconds / 1e6, .05);
    _clock += dt;
    if (!_calm || _finger != null || _flying) _work(dt);
    _weather(dt);
    final quiet = _calm && _dust.isEmpty && _glints.isEmpty && _clock - _laidAt > 2.6;
    if (!_busy && _clock > _awakeUntil && quiet) _ticker.stop();
    // Nothing moves: what is there is right.
    if (!quiet || !_bare) notifyListeners();
    _bare = quiet;
  }

  void _work(double dt) {
    _hand(dt);
    var still = _gather(dt);
    for (final g in _all) {
      _step(g, dt);
      if (!g.settled) still = false;
    }
    if (_broken && _finger == null && !_flying && _clock - _touchedAt > 1.9) {
      _restore();
    } else if (still && _finger == null) {
      _calm = true;
    }
  }

  /// The deeper snow follows the grains that have come to lie along the bar.
  bool _gather(double dt) {
    if (_full.isEmpty) return true;
    final share = List<double>.filled(_full.length, 0);
    if (!_word) {
      for (final g in _all) {
        if (g.now == _Is.home && g.seen == 1 && g.off < 5) share[_columnAt(g.hx)]++;
      }
    }
    final all = math.max(1, _all.length / (_pill.width * .85) * _column);
    var still = true;
    for (var c = 0; c < _full.length; c++) {
      var near = 0.0;
      for (var k = -3; k <= 3; k++) {
        near += share[(c + k).clamp(0, share.length - 1)] / 7;
      }
      final to = math.min(1.0, near / all * 1.15);
      _full[c] += (to - _full[c]) * math.min(1, dt * 3.4);
      if ((to - _full[c]).abs() < .01) {
        _full[c] = to;
      } else {
        still = false;
      }
    }
    return still;
  }

  /// What the air carries, and the snow's own glitter.
  void _weather(double dt) {
    // Every few seconds the wind passes, and takes a little powder off the top.
    final gust = _pill.width * (1.1 - (_clock % 8) / 1.9);
    if (gust > 14 && gust < _pill.width - 14 && _random.nextDouble() < dt * 34) {
      final near = _word && (gust - _pill.width / 2).abs() < _name.size.width / 2;
      if (near) {
        final g = _all[_random.nextInt(_all.length)];
        if (g.settled && (g.hx - gust).abs() < 26 && g.piece.at.dy < 16) _spray(g.x, g.y);
      } else if (_random.nextBool()) {
        _spray(gust, _floor(gust) ?? 0);
      }
    }
    for (final p in _dust) {
      p.age += dt;
      if (p.clump == null) {
        final slowing = math.exp(-dt * 2.4);
        p
          ..vx *= slowing
          ..vy = p.vy * slowing + 9 * dt
          ..size += 15 * dt;
      } else {
        p
          ..vy += 15 * dt
          ..x += math.sin(_clock * 5 + p.ttl * 20) * 9 * dt;
      }
      p
        ..x += p.vx * dt
        ..y += p.vy * dt;
    }
    _dust.removeWhere((p) => p.age >= p.ttl);
    if (_calm && _glints.length < 3 && _random.nextDouble() < dt * 1.1) {
      if (_word) {
        final g = _all[_random.nextInt(_all.length)];
        _glints.add(_Glint(g.x, g.y, _between(.5, .9)));
      } else {
        final x = _between(.12, .88) * _pill.width;
        _glints.add(_Glint(x, (_floor(x) ?? 0) + _between(1.5, 5), _between(.5, .9)));
      }
    }
    for (final s in _glints) {
      s.age += dt;
    }
    _glints.removeWhere((s) => s.age >= s.ttl || !_calm);
  }

  void _spray(double x, double y) => _powder(x, y, -_between(16, 46), -_between(4, 20), _between(1.1, 2.3), .85, _between(.8, 1.7), flake: true);

  void _hand(double dt) {
    final finger = _finger;
    if (finger != null) {
      _touchedAt = _clock;
      _speed *= math.exp(-dt * 9);
      final fast = _speed.distance;
      final rolling = _held.length >= 10;
      if (!rolling && fast > 620) {
        for (final g in _all) {
          if (_still(g) && (g.x - finger.dx).abs() < 20 && (g.y - finger.dy).abs() < 20) {
            final carry = math.min(1, 800 / fast) * _between(.35, .7);
            _loosen(g, _speed.dx * carry + _between(-40, 40), _speed.dy * carry - _between(20, 90));
            if (_random.nextDouble() < .08) _powder(g.x, g.y, _speed.dx * carry * .3, _between(-30, 0), _between(10, 18), .26, _between(.4, .8));
          }
        }
      } else if (rolling || _clock - _pressedAt > .14 || (_travelled > 12 && fast < 450 && _clock - _pressedAt > .06)) {
        final before = _held.length;
        var room = math.min(_biggestBall - before, (900 * dt).ceil());
        final reach = 20 + _radius * .5;
        for (final g in _all) {
          if (room <= 0) break;
          if (!_still(g)) continue;
          final near = (Offset(g.x, g.y) - finger).distance;
          if (near > reach) continue;
          _loosen(g, 0, 0);
          g.now = _Is.rolled;
          _held.add(g);
          room--;
        }
        if (before == 0 && _held.isNotEmpty) onFeel?.call(SnowFeel.grip);
      }
      final to = Offset(finger.dx, finger.dy - _lift * math.min(1, _held.length / 40)), was = _ball;
      _ball = Offset.lerp(_ball, to, math.min(1, dt * 20))!;
      _turned += (_ball.dx - was.dx) / math.max(8, _radius);
    }
    if (_flying) {
      _ballSpeed += Offset(0, 1150 * dt);
      _ball += _ballSpeed * dt;
      _turned += _ballSpeed.dx * dt / math.max(8, _radius);
      final ground = _floor(_ball.dx), r = _radius;
      final landed = _ballSpeed.dy > 0 && ground != null && _ball.dy + r * .8 >= ground;
      // The screen's sides send it back.
      if ((_ball.dx < r - side && _ballSpeed.dx < 0) || (_ball.dx > _pill.width + side - r && _ballSpeed.dx > 0)) {
        _ballSpeed = Offset(_ballSpeed.dx * -.5, _ballSpeed.dy);
      }
      if (landed || _ball.dy > _pill.height) _splash();
    }
    final pull = math.min(1.0, dt * (_flying ? 40 : 17));
    for (final (i, g) in _held.indexed) {
      final to = _ball + _inBall(i);
      g
        ..x += (to.dx - g.x) * pull
        ..y += (to.dy - g.y) * pull;
    }
  }

  double get _radius => 1.42 * math.sqrt(_held.length);

  void _splash() {
    for (var i = 0; i < math.min(12, _held.length / 8); i++) {
      _powder(
        _ball.dx + _between(-14, 14),
        _ball.dy + _between(-4, 8),
        _ballSpeed.dx * .12 + _between(-34, 34),
        _between(-34, -6),
        _between(12, 22),
        .3,
        _between(.5, 1),
      );
    }
    for (final (i, g) in _held.indexed) {
      final out = _inBall(i), wild = _between(4, 9);
      _loosen(g, out.dx * wild + _ballSpeed.dx * .34, out.dy * wild - math.min(_ballSpeed.dy.abs() * .3, 190) - _between(0, 60));
    }
    if (_held.length > 20) onFeel?.call(SnowFeel.land);
    _held.clear();
    _flying = false;
    _touchedAt = _clock;
  }

  /// The place of the [i]th grain in the ball: as seeds in a sunflower, turning.
  Offset _inBall(int i) {
    final a = i * 2.39996 + _turned, r = 1.36 * math.sqrt(i + .5);
    return Offset(math.cos(a) * r, math.sin(a) * r);
  }

  int _columnAt(double x) => (x / _column).round().clamp(0, _heap.length - 1);

  void _step(_Grain g, double dt) {
    switch (g.now) {
      case _Is.falling:
        if (g.wait > 0) {
          g.wait -= dt;
          return;
        }
        g
          ..angle += g.spin * .3 * dt
          ..x += ((g.hx - g.x) * 1.5 + math.sin(g.phase + _clock * 1.7) * 12) * dt
          ..y += g.vy * dt;
        if (g.y < g.hy) return;
        g
          ..now = _Is.home
          ..x = g.hx
          ..y = g.hy
          ..vx = 0
          ..vy = 0;
      case _Is.home:
        if (g.wait > 0) {
          g.wait -= dt;
          return;
        }
        g.seen = math.min(1, g.seen + dt * 2.2);
        if (g.x == g.hx && g.y == g.hy && g.vx == 0 && g.vy == 0) return;
        // The wind lifts it first, then it finds its place.
        g.since += dt;
        final sure = _smooth(g.since / 1.1), hold = 6 + 84 * sure, slow = 3 + 14 * sure, wild = (1 - sure) * 150;
        g
          ..vx += ((g.hx - g.x) * hold - g.vx * slow + math.sin(g.phase + g.since * 7) * wild) * dt
          ..vy += ((g.hy - g.y) * hold - g.vy * slow + math.cos(g.phase * 2 + g.since * 6) * wild) * dt
          ..x += g.vx * dt
          ..y += g.vy * dt
          ..angle += g.spin * (1 - sure) * dt;
        if (sure == 1 && g.off < .12 && g.vx.abs() + g.vy.abs() < 2) {
          g
            ..x = g.hx
            ..y = g.hy
            ..vx = 0
            ..vy = 0;
        }
      case _Is.loose:
        // The smaller it is the more the air holds it.
        final small = ((4.4 - g.size) / 2).clamp(0.0, 1.0);
        g
          ..vx *= math.exp(-dt * (1 + small * 1.4))
          ..vy = math.min(g.vy + 760 * dt, 430 - small * 190)
          ..x += g.vx * dt
          ..y += g.vy * dt
          ..angle += g.spin * 2 * dt;
        if ((g.x < -side && g.vx < 0) || (g.x > _pill.width + side && g.vx > 0)) g.vx *= -.4;
        if (g.y > _pill.height + 30) {
          g.now = _Is.gone;
          return;
        }
        final ground = _floor(g.x);
        if (ground == null || g.vy <= 0) return;
        final floor = ground - _heap[_columnAt(g.x)];
        // Past the edge it falls beside the bar.
        if (g.y < floor || g.y > ground + 16) return;
        g.y = floor;
        if (g.vy > 130) {
          g
            ..vy *= -.16
            ..vx *= .5;
          return;
        }
        _lie(g);
      // The ball carries its own ([_hand]).
      case _Is.rolled || _Is.thrown || _Is.lying || _Is.gone:
        break;
    }
  }

  /// It comes to rest, down the side of a heap that is too steep.
  void _lie(_Grain g) {
    var c = _columnAt(g.x);
    for (var i = 0; i < 6; i++) {
      final left = c > 0 ? _heap[c - 1] : 99.0, right = c < _heap.length - 1 ? _heap[c + 1] : 99.0;
      final next = left < right ? c - 1 : c + 1;
      if (_heap[c] - math.min(left, right) < 1.7 || _ground(next * _column) == null) break;
      c = next;
    }
    g
      ..x = c * _column + _between(-1.8, 1.8)
      ..y = (_floor(c * _column) ?? 0) - _heap[c]
      ..now = _Is.lying;
    _heap[c] = math.min(15, _heap[c] + .9);
  }

  /// The wind writes it again.
  void _restore() {
    for (final g in _all) {
      if (g.now == _Is.home || g.now == _Is.falling) continue;
      // Right to left.
      final wait = (1 - g.hx / _pill.width) * 1.3 + _between(0, .4);
      if (g.now == _Is.gone) {
        _drop(g, wait + _between(0, .6));
      } else {
        g
          ..now = _Is.home
          ..wait = wait
          ..since = 0
          ..vx = _between(-60, 6)
          ..vy = -_between(30, 120);
      }
    }
    _heap.fillRange(0, _heap.length, 0);
    _broken = false;
    _busyUntil = _clock + 4;
    stir(45);
  }

  @override
  void dispose() {
    _gone = true;
    _drift?.dispose();
    _ticker.dispose();
    super.dispose();
  }

  // ---- Drawing -----------------------------------------------------------------
  final _fog = SeasonSprites(32);
  SeasonSprites _sprites = SeasonSprites(0), _pieces = SeasonSprites(0);

  /// Drawn with the pill's top left corner at the canvas's own. [ground]: the
  /// page's own colour, a breath of it behind the letters keeps them readable
  /// over whatever the page shows there.
  void paint(Canvas canvas, {required bool dark, required Color ground}) {
    if (_pill.isEmpty) return;
    // White is not seen on a white page: there every flake is in a cold shade.
    final (lit, shade) = dark ? (0xFFFFFF, 0xA3C0D6) : (0xE2ECF3, 0x9AB7CB);
    if (_word && !_broken) _paintFog(canvas, ground.toARGB32() & 0xFFFFFF);
    _paintDrift(canvas, dark);
    for (final p in _dust) {
      if (p.clump != null) continue;
      final t = p.age / p.ttl;
      _sprites.add(SeasonArt.cloud, p.x, p.y, p.size, seasonInk(lit, p.light * (1 - t) * math.min(1, t * 9)));
    }
    final art = _name.art?.on(dark);
    if (_calm && _word && art != null) {
      final whole = Rect.fromLTWH(0, 0, art.width.toDouble(), art.height.toDouble());
      canvas.drawImageRect(art, whole, (_corner - _name.corner / _name.sharp) & (whole.size / _name.sharp), Paint()..filterQuality = FilterQuality.medium);
    } else if (!_calm || (_word && art == null)) {
      _paintGrains(canvas, dark, lit, shade);
    }
    for (final p in _dust) {
      final clump = p.clump;
      if (clump != null) _sprites.add(clump, p.x, p.y, p.size, seasonInk(lit, p.light * math.min(1, p.age * 6) * (1 - p.age / p.ttl)), p.age * 3);
    }
    _sprites.draw(canvas, SeasonArt.atlas);
    for (final s in _glints) {
      final up = math.sin(s.age / s.ttl * math.pi), long = 2.5 * up, at = Offset(s.x, s.y);
      final ray = Paint()
        ..strokeWidth = .5
        ..color = Color(seasonInk(0xFFFFFF, up * .9));
      canvas
        ..drawLine(at - Offset(long, 0), at + Offset(long, 0), ray)
        ..drawLine(at - Offset(0, long), at + Offset(0, long), ray);
      _sprites.add(SeasonArt.halo, s.x, s.y, 7, seasonInk(0xFFFFFF, up * .9));
    }
    _sprites.draw(canvas, SeasonArt.atlas);
  }

  void _paintFog(Canvas canvas, int page) {
    final seen = _smooth((_clock - 3) / 3), wide = _name.size.width, tall = _name.size.height;
    if (seen == 0) return;
    // Clouds of it side by side: as long as the name, and as low.
    for (var i = 0; i < 9; i++) {
      _fog.add(SeasonArt.halo, _pill.width / 2 + wide * (i - 4) / 8, -tall * .5, tall * 2.1, seasonInk(page, .3 * seen));
    }
    _fog.draw(canvas, SeasonArt.atlas);
  }

  void _paintDrift(Canvas canvas, bool dark) {
    final drift = _drift;
    if (drift == null) return;
    final lain = _smooth((_clock - _laidAt) / 2.4), sharp = drift.sharp, thin = drift.thin.on(dark), deep = drift.deep.on(dark), tall = thin.height.toDouble();
    void lay(ui.Image art, double from, double to, double down, double light) {
      final a = math.max(0.0, (from * sharp).roundToDouble()), b = math.min(art.width.toDouble(), (to * sharp).roundToDouble());
      if (b <= a) return;
      canvas.drawImageRect(
        art,
        Rect.fromLTRB(a, 0, b, tall),
        Rect.fromLTWH(a / sharp, down - SnowDrift.over, (b - a) / sharp, tall / sharp),
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color(seasonInk(0xFFFFFF, light)),
      );
    }

    // What lies on the bar comes up slowly at first.
    lay(thin, 0, _pill.width, (1 - lain) * 4, lain);
    if (_full.every((f) => f == 1)) return lay(deep, 0, _pill.width, 0, 1);
    for (final (c, f) in _full.indexed) {
      if (f <= 0) continue;
      final x = c * _column;
      lay(deep, x - _column / 2, x + _column / 2, (1 - f) * SnowDrift.deeper(x) * _hold(x), math.min(1, f * 3));
    }
  }

  /// Where a part of the name is missing it ends in clumps, not in a cut.
  bool _atGap(_Grain g) => g.piece.beside.any((i) {
    final o = _all[i];
    return o.now != _Is.home || o.seen < 1 || o.wait > 0 || o.off > 1.5;
  });

  void _paintGrains(Canvas canvas, bool dark, int lit, int shade) {
    final art = _word ? _name.art?.on(dark) : null;
    // What is in its place first: the name itself.
    if (art != null) {
      for (final g in _all) {
        if (g.now != _Is.home || g.seen <= 0) continue;
        final own = g.formed * (1 - (g.off - .5) / 4).clamp(0.0, 1.0);
        if (own > 0 && !_atGap(g)) _pieces.add(g.piece.from, g.x, g.y, g.piece.from.width / _name.sharp, seasonInk(0xFFFFFF, own));
      }
      _pieces.draw(canvas, art);
    }
    _sprites.draw(canvas, SeasonArt.atlas);
    final r = math.max(1.0, _radius), packed = _held.length > 24, ball = _name.ball?.on(dark);
    if (packed && ball != null) {
      // Pressed together it is a ball; its grains only roughen it.
      final wide = (r + 1.5) * (SnowName.ballBox / SnowName.ballRadius) * _smooth((_held.length - 24) / 50);
      canvas.drawImageRect(
        ball,
        Rect.fromLTWH(0, 0, ball.width.toDouble(), ball.height.toDouble()),
        Rect.fromCenter(center: _ball, width: wide, height: wide),
        Paint()..filterQuality = FilterQuality.medium,
      );
    }
    for (final g in _all) {
      var x = g.x, y = g.y, size = g.size, light = 1.0, dim = g.tone * .3 + .08;
      switch (g.now) {
        case _Is.gone:
          continue;
        case _Is.falling:
          if (g.wait > 0) continue;
          light = ((y - g.hy + 175) / 40).clamp(0.0, 1.0) * .95;
          dim = 0;
        case _Is.home:
          final loose = _word && (art == null || _atGap(g)) ? 1.0 : math.max(((g.off - .5) / 4).clamp(0.0, 1.0), 1 - g.formed);
          // A flake that has just landed is all there, what gathers round it grows.
          light = loose * (g.flake && g.wait <= 0 ? 1 : math.min(1, g.seen * 3));
          if (!g.flake) size *= .5 + .5 * g.seen;
          // Beside their places, not in the rows the picture was cut in.
          x += math.cos(g.phase);
          y += math.sin(g.phase);
        case _Is.rolled || _Is.thrown:
          // Round: lit from above, in its own shade below.
          final from = Offset(x, y) - _ball;
          dim = ((from.dx * .3 + from.dy) / r * .5 + .42).clamp(0.0, 1.0);
          size *= .95;
          if (packed && ball != null) light = .35 + .5 * (from.distance / r).clamp(0.0, 1.0);
        case _Is.loose || _Is.lying:
          dim = g.tone * .45 + .05;
      }
      if (light > 0) _sprites.add(g.clump, x, y, size, seasonInk(_mix(lit, shade, dim), light), g.angle);
    }
  }

  static int _mix(int a, int b, double t) {
    int part(int shift) {
      final from = a >> shift & 0xFF, to = b >> shift & 0xFF;
      return (from + (to - from) * t).round() << shift;
    }

    return part(16) | part(8) | part(0);
  }
}
