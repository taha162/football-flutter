// The snow on the tab bar, alive: it falls, gathers into the app's name and
// stays loose enough to play with. A tap bursts it, a quick swipe scatters it,
// a slow finger rolls it into a ball that is thrown when let go. Left alone,
// the wind writes the name again, from right to left. On the other tabs the
// same grains lie along the bar.
//
// The site's is the same (src/components/season/season-snow.ts).
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

import 'season_art.dart';

enum _Is { falling, home, loose, lying, rolled, thrown, gone }

/// What the hand should feel.
enum SnowFeel { grip, burst, land }

class _Grain {
  _Grain(this.letter, this.r, this.tone, this.phase);

  /// Its place in the name.
  final Offset letter;
  final double r, tone, phase;
  double x = 0, y = 0, vx = 0, vy = 0, hx = 0, hy = 0, wait = 0;
  _Is now = _Is.falling;
}

class _Air {
  double x = 0, y = 0, v = 0, r = 1, phase = 0;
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

  /// The most grains there are, and how wide the name is.
  static const grains = 440, nameWidth = 122.0;

  /// From the pill's ends to the screen's.
  static const side = 21.0;

  static const _column = 4.0, _biggestBall = 230;

  Size _pill = Size.zero, _name = Size.zero;
  final List<_Grain> _all = [];
  final List<_Air> _air = [];
  List<double> _heap = const [];
  Path? _bank;
  bool _word = true;

  double _clock = 0, _awakeUntil = 0, _busyUntil = 0, _touchedAt = -99;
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
    home: _all.where((g) => g.now == _Is.home).length,
    held: _held.length,
    astray: _all.where((g) => g.now == _Is.loose || g.now == _Is.lying || g.now == _Is.gone).length,
  );
  bool get running => _ticker.isActive;

  /// How far the name stands above the bar.
  double get tall => _word ? _name.height + 4 : 0;

  double _between(double a, double b) => a + _random.nextDouble() * (b - a);

  // ---- The bar under it ------------------------------------------------------
  double _hold(double x) => _smooth((math.min(x, _pill.width - x) - _pill.height * .14) / (_pill.height * .5));

  /// The glass itself at [x]; null where it is too steep to lie on.
  double? _glass(double x) {
    final r = _pill.height / 2, from = math.min(x, _pill.width - x);
    if (from < r * .28) return null;
    return from >= r ? 0 : r - math.sqrt(r * r - (r - from) * (r - from));
  }

  /// The top of the snow that always lies on it.
  double? _ground(double x) {
    final glass = _glass(x);
    return glass == null ? null : glass - (2.7 + 1.1 * math.sin(x * .061) + .6 * math.sin(x * .19 + 1)) * _hold(x);
  }

  void fit(Size pill) {
    if (pill == _pill || pill.isEmpty) return;
    _pill = pill;
    _heap = List.filled((pill.width / _column).ceil() + 1, 0);
    _bank = null;
    _settleHomes(at: true);
  }

  /// The name's letters as points ([letterPoints]).
  void write(({List<Offset> points, Size size, double step}) name) {
    _name = name.size;
    // Written from right to left, as it is read.
    final letters = [...name.points]..sort((a, b) => b.dx.compareTo(a.dx));
    _all
      ..clear()
      ..addAll([for (final l in letters) _Grain(l, name.step * _between(.56, .7), _between(.8, 1), _between(0, 6.3))]);
    _settleHomes(at: true);
  }

  /// The name (the home page) or a drift along the bar.
  bool get word => _word;
  set word(bool v) {
    if (v == _word) return;
    _word = v;
    if (_all.isEmpty || _pill.isEmpty) return;
    _settleHomes();
    for (final g in _all) {
      if (g.now == _Is.home) g.wait = _between(0, .22);
    }
    _busyUntil = _clock + 1.6;
    stir();
  }

  void _settleHomes({bool at = false}) {
    if (_pill.isEmpty || _all.isEmpty) return;
    final left = (_pill.width - _name.width) / 2, base = _ground(_pill.width / 2) ?? 0;
    final from = _pill.height * .24, long = _pill.width - from * 2;
    for (final (i, g) in _all.indexed) {
      if (_word) {
        g
          ..hx = left + g.letter.dx
          ..hy = base + .6 - _name.height + g.letter.dy;
      } else {
        final x = from + long * (1 - (i + g.tone) / (_all.length + 1));
        g
          ..hx = x
          ..hy = (_ground(x) ?? 0) - math.pow((g.phase * 7) % 1, 1.7) * 4.6 * _hold(x);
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
      final low = _word ? 1 - g.letter.dy / math.max(1, _name.height) : _random.nextDouble();
      _drop(g, (1 - low) * 2.6 + _between(0, 1.5));
    }
    _busyUntil = _clock + 7;
    stir();
  }

  void _drop(_Grain g, double wait) {
    g
      ..now = _Is.falling
      ..wait = wait
      ..x = g.hx + _between(-22, 22)
      ..y = g.hy - _between(110, 170)
      ..vx = 0
      ..vy = _between(66, 104);
  }

  /// It moves on for a while; then it rests, so a phone left open isn't kept busy.
  void stir([double seconds = 75]) {
    _awakeUntil = math.max(_awakeUntil, _clock + seconds);
    if (_ticker.isActive || _all.isEmpty) return;
    _last = null;
    _ticker.start();
  }

  /// Where a touch is the snow's own, never the bar's.
  bool covers(Offset p) {
    if (_all.isEmpty || p.dy >= 0) return false;
    if (p.dy > -13 && p.dx > 8 && p.dx < _pill.width - 8) return true;
    return _word && (p.dx - _pill.width / 2).abs() < _name.width / 2 + 12 && p.dy > -_name.height - 14;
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
      ..vx = vx
      ..vy = vy;
    _broken = true;
  }

  static bool _still(_Grain g) => g.now == _Is.home || g.now == _Is.lying || g.now == _Is.loose;

  void _burst(Offset at) {
    var hit = false;
    for (final g in _all) {
      if (!_still(g)) continue;
      final dx = g.x - at.dx, dy = g.y - at.dy, d = math.sqrt(dx * dx + dy * dy);
      if (d > 34) continue;
      hit = true;
      final push = 60 + 210 * (1 - d / 34), from = math.max(d, 1);
      _loosen(g, dx / from * push + _between(-30, 30), dy / from * push - _between(60, 150));
    }
    if (hit) onFeel?.call(SnowFeel.burst);
  }

  /// A tab was pressed under it: what lies near hops.
  void knock(double x) {
    if (_ticker.muted) return;
    for (final g in _all) {
      final d = (g.x - x).abs();
      if (g.now == _Is.home && d < 42) g.vy -= _between(40, 95) * (1 - d / 42);
    }
    _busyUntil = math.max(_busyUntil, _clock + 1);
    stir();
  }

  // ---- The loop ----------------------------------------------------------------
  bool get _busy => _broken || _flying || _finger != null || _clock < _busyUntil;

  void _tick(Duration elapsed) {
    final last = _last;
    // At rest it only breathes: 30 times a second are plenty.
    if (last != null && !_busy && elapsed - last < const Duration(milliseconds: 32)) return;
    _last = elapsed;
    final dt = last == null ? .016 : math.min((elapsed - last).inMicroseconds / 1e6, .05);
    _clock += dt;
    _snowfall(dt);
    _hand(dt);
    for (final g in _all) {
      _step(g, dt);
    }
    if (_broken && _finger == null && !_flying && _clock - _touchedAt > 1.9) _restore();
    if (!_busy && _clock > _awakeUntil) _ticker.stop();
    notifyListeners();
  }

  void _snowfall(double dt) {
    while (_air.length < 8) {
      _air.add(
        _Air()
          ..x = _between(.06, .94) * _pill.width
          ..y = _air.length < 7 && _clock < .1 ? _between(-120, -10) : _between(-130, -100)
          ..v = _between(13, 25)
          ..r = _between(.9, 1.7)
          ..phase = _between(0, 6.3),
      );
    }
    for (final f in _air) {
      f
        ..phase += dt * 1.1
        ..x += math.sin(f.phase) * 7 * dt
        ..y += f.v * dt;
    }
    _air.removeWhere((f) => f.y > -2);
  }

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
      final ground = _ground(_ball.dx), r = _radius;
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
    final a = i * 2.39996 + _turned, r = 1.42 * math.sqrt(i + .5);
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
          ..x += ((g.hx - g.x) * 1.9 + math.sin(g.phase + _clock * 2.2) * 7) * dt
          ..y += g.vy * dt;
        if (g.y < g.hy) return;
        g
          ..now = _Is.home
          ..vy = g.vy * .25;
      case _Is.home:
        if (g.wait > 0) {
          g.wait -= dt;
          return;
        }
        g
          ..vx += ((g.hx - g.x) * 74 - g.vx * 13) * dt
          ..vy += ((g.hy - g.y) * 74 - g.vy * 13) * dt
          ..x += g.vx * dt
          ..y += g.vy * dt;
      case _Is.loose:
        g
          ..vx *= math.exp(-dt * 1.1)
          ..vy = math.min(g.vy + 760 * dt, 430)
          ..x += g.vx * dt
          ..y += g.vy * dt;
        if ((g.x < -side && g.vx < 0) || (g.x > _pill.width + side && g.vx > 0)) g.vx *= -.4;
        if (g.y > _pill.height + 30) {
          g.now = _Is.gone;
          return;
        }
        final ground = _ground(g.x);
        if (ground == null || g.vy <= 0) return;
        final floor = ground - _heap[_columnAt(g.x)];
        // Past the edge it falls beside the bar.
        if (g.y < floor || g.y > ground + 16) return;
        g.y = floor;
        if (g.vy > 130) {
          g
            ..vy *= -.2
            ..vx *= .55;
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
      ..y = (_ground(c * _column) ?? 0) - _heap[c]
      ..now = _Is.lying;
    _heap[c] = math.min(15, _heap[c] + .9);
  }

  /// The wind writes it again.
  void _restore() {
    for (final g in _all) {
      if (g.now == _Is.home || g.now == _Is.falling) continue;
      // Right to left.
      final wait = (1 - g.hx / _pill.width) * 1.1 + _between(0, .35);
      if (g.now == _Is.gone) {
        _drop(g, wait + _between(0, .6));
      } else {
        g
          ..now = _Is.home
          ..wait = wait
          ..vx = _between(-46, 12)
          ..vy = -_between(40, 130);
      }
    }
    _heap.fillRange(0, _heap.length, 0);
    _broken = false;
    _busyUntil = _clock + 4;
    stir(45);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  // ---- Drawing -----------------------------------------------------------------
  final _fog = SeasonSprites(grains), _sprites = SeasonSprites(grains + 20);

  /// Drawn with the pill's top left corner at the canvas's own. [ground]: the
  /// page's own colour, a breath of it behind the letters keeps them readable
  /// over whatever the page shows there.
  void paint(Canvas canvas, {required bool dark, required Color ground}) {
    if (_pill.isEmpty) return;
    _paintBank(canvas, dark);
    // White is not seen on a white page: there it lies in a cold blue.
    final (lit, shade) = dark ? (0xFFFFFF, 0xB9D2E4) : (0xADCCE1, 0x769FBC);
    for (final f in _air) {
      final seen = math.min(1.0, math.min((f.y + 135) / 40, -f.y / 14));
      _sprites.add(SeasonArt.flake, f.x, f.y, f.r * 2.4, seasonInk(lit, .75 * seen));
    }
    final page = ground.toARGB32() & 0xFFFFFF;
    // A breath of wind over the name, every few seconds.
    final gust = _pill.width * (1.05 - (_clock % 7.5) / 2.2), r = math.max(1.0, _radius);
    for (final g in _all) {
      if (g.now == _Is.gone) continue;
      var x = g.x, y = g.y, light = 1.0, dim = 0.0, wide = 2.7;
      switch (g.now) {
        case _Is.falling:
          if (g.wait > 0) continue;
          light = ((y - g.hy + 172) / 50).clamp(0.0, 1.0);
        case _Is.home when g.wait <= 0:
          final near = (g.hx - gust) / 17, w = math.exp(-near * near);
          x += math.sin(_clock * 1.4 + g.phase) * .32 - w * 2.6;
          y += math.cos(_clock * 1.1 + g.phase * 2) * .26 - w * 1.2 * g.tone;
          if (_word) {
            dim = (g.letter.dy / math.max(1, _name.height)).clamp(0.0, 1.0) * .55;
            _fog.add(SeasonArt.halo, x, y, 15, seasonInk(page, .34));
          }
        case _Is.rolled || _Is.thrown:
          // Pressed together, and round: lit from above, in its own shade below.
          wide = 3.7;
          dim = (((x - _ball.dx) * .45 + (y - _ball.dy)) / r * .5 + .45).clamp(0.0, 1.0);
        case _:
          dim = .25;
      }
      final blue = (dim + (1 - g.tone)).clamp(0.0, 1.0);
      _sprites.add(SeasonArt.flake, x, y, g.r * wide, seasonInk(_mix(lit, shade, blue), light));
    }
    _fog.draw(canvas, SeasonArt.atlas);
    _sprites.draw(canvas, SeasonArt.atlas);
  }

  static int _mix(int a, int b, double t) {
    int part(int shift) {
      final from = a >> shift & 0xFF, to = b >> shift & 0xFF;
      return (from + (to - from) * t).round() << shift;
    }

    return part(16) | part(8) | part(0);
  }

  void _paintBank(Canvas canvas, bool dark) {
    final bank = _bank ??= _drawBank();
    canvas.drawPath(
      bank,
      Paint()
        ..shader = ui.Gradient.linear(const Offset(0, -5), const Offset(0, 5), [
          dark ? const Color(0xFFFFFFFF) : const Color(0xFFEFF6FB),
          dark ? const Color(0xFFC3D9E8) : const Color(0xFFA9C8DD),
        ]),
    );
  }

  Path _drawBank() {
    final top = <Offset>[], under = <Offset>[];
    for (var x = 0.0; x <= _pill.width; x += 5) {
      final glass = _glass(x);
      if (glass == null) continue;
      top.add(Offset(x, _ground(x)!));
      under.add(Offset(x, glass + .8));
    }
    if (top.length < 3) return Path();
    final path = Path()..moveTo(top.first.dx, top.first.dy);
    for (var i = 1; i < top.length - 1; i++) {
      final mid = (top[i] + top[i + 1]) / 2;
      path.quadraticBezierTo(top[i].dx, top[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(top.last.dx, top.last.dy);
    for (final u in under.reversed) {
      path.lineTo(u.dx, u.dy);
    }
    return path..close();
  }
}
