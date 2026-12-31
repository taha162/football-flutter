// The occasion's look in its places (…0067): what moves over the pages
// ([SeasonLayer]), the snow lying on the tab bar ([SeasonShelf]) and the
// string of lights over the first pages ([SeasonTop]). It starts, changes and
// ends by the clock while the app is open, and marks midnight on New Year's
// Eve. With reduced motion only the lights stay, still.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/glass_tab_bar.dart';
import '../opening/opening_look.dart';
import 'season.dart';
import 'season_stage.dart';
import 'season_turn.dart';

/// Less movement asked for in the phone's settings (iPhone and Android each say it their own way).
bool seasonStill(BuildContext context) => MediaQuery.disableAnimationsOf(context) || MediaQuery.reduceMotionOf(context);

/// Over every page and never in the way of a touch.
class SeasonLayer extends StatefulWidget {
  const SeasonLayer({super.key});

  /// What moves now; null on an ordinary day.
  static final ValueNotifier<SeasonStage?> stage = ValueNotifier(null);

  @override
  State<SeasonLayer> createState() => _SeasonLayerState();
}

class _SeasonLayerState extends State<SeasonLayer> with TickerProviderStateMixin {
  SeasonStage? _stage;
  Timer? _start, _midnight;
  bool? _still;
  bool _arrived = false;
  DateTime _saluted = DateTime(0);
  DateTime? _left;
  late final AppLifecycleListener _life;

  /// The home page opened again this soon gets no rockets of its own.
  static const _saluteEvery = Duration(minutes: 1);

  static bool get _lively => const {SeasonPlace.tabs, SeasonPlace.page}.contains(SeasonPages.place.value);

  @override
  void initState() {
    super.initState();
    Seasons.now.addListener(_changed);
    SeasonPages.moves.addListener(_moved);
    SeasonPages.place.addListener(_placed);
    SeasonTurns.running.addListener(_turned);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_touched);
    _life = AppLifecycleListener(onHide: () => _left = DateTime.now(), onShow: _back);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context), still = seasonStill(context);
    SeasonTurns.screen = size;
    SeasonTurns.still = still;
    _stage?.size = size;
    if (still == _still) return;
    _still = still;
    _changed();
  }

  @override
  void dispose() {
    Seasons.now.removeListener(_changed);
    SeasonPages.moves.removeListener(_moved);
    SeasonPages.place.removeListener(_placed);
    SeasonTurns.running.removeListener(_turned);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_touched);
    _life.dispose();
    _end();
    super.dispose();
  }

  void _touched(PointerEvent e) {
    if (e is PointerDownEvent) SeasonTurns.touched(e.position);
  }

  /// Pages change while the app is being built: what follows waits for the frame.
  void _then(VoidCallback run) {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      scheduler.addPostFrameCallback((_) {
        if (mounted) run();
      });
    } else {
      run();
    }
  }

  void _end() {
    _start?.cancel();
    _midnight?.cancel();
    final was = _stage;
    _stage = null;
    if (SeasonLayer.stage.value == was) SeasonLayer.stage.value = null;
    was?.dispose();
  }

  /// Another occasion, or none.
  void _changed() => _then(() {
    if (_stage != null) setState(_end);
    _start?.cancel();
    _arrived = false;
    if (Seasons.now.value == null || _still != false) return;
    // After the app's opening, and once the page itself is up.
    if (Opening.playing) {
      unawaited(Opening.over.then((_) => _soon()));
    } else {
      _soon();
    }
  });

  void _soon() {
    _start?.cancel();
    if (mounted) _start = Timer(const Duration(milliseconds: 700), _begin);
  }

  void _begin() {
    final season = Seasons.now.value;
    if (!mounted || season == null || _still != false || _stage != null) return;
    final stage = SeasonStage(vsync: this, look: season, shelf: SeasonShelf.onScreen)
      ..size = MediaQuery.sizeOf(context)
      ..waiting = _covered;
    setState(() => _stage = stage);
    SeasonLayer.stage.value = stage;
    if (season.occasion == Occasion.newYear) {
      final at = nextNewYear(DateTime.now());
      _midnight = Timer(at.difference(DateTime.now()), () {
        // A phone asleep at midnight gets no show the next morning.
        if (_lively && DateTime.now().difference(at) < const Duration(minutes: 1)) stage.midnight();
      });
    }
    _arrive();
  }

  void _arrive() {
    if (!_lively) return;
    _arrived = true;
    _saluted = DateTime.now();
    _stage?.arrive();
  }

  void _moved() => _then(() {
    final stage = _stage;
    if (stage == null) return;
    if (SeasonPages.place.value == SeasonPlace.chat) {
      stage.clear();
    } else if (!_lively) {
      stage.linger(0);
    } else if (!_arrived) {
      _arrive();
    } else {
      stage.linger(16);
      if (SeasonPages.place.value == SeasonPlace.tabs && SeasonPages.tab == 0 && DateTime.now().difference(_saluted) > _saluteEvery) {
        _saluted = DateTime.now();
        stage.salute();
      }
    }
  });

  void _placed() => _then(() {
    setState(() => _stage?.waiting = _covered);
    if (_stage != null && !_arrived) _arrive();
  });

  /// A sheet or a question open over the page isn't snowed on: the show waits for it.
  static bool get _covered => SeasonPages.place.value == SeasonPlace.covered;

  void _turned() {
    final turn = SeasonTurns.running.value;
    if (turn != null) _stage?.turn(turn.at, () => turn.moment);
  }

  /// Back in the app after a while: as when it opens.
  void _back() {
    final left = _left;
    _left = null;
    if (left != null && DateTime.now().difference(left) > const Duration(minutes: 5)) _arrive();
  }

  @override
  Widget build(BuildContext context) {
    final stage = _stage;
    if (stage == null) return const SizedBox.shrink();
    return SeasonCanvas(stage: stage, away: _covered || SeasonPages.place.value == SeasonPlace.chat);
  }
}

/// [stage] as it moves.
class SeasonCanvas extends StatelessWidget {
  const SeasonCanvas({super.key, required this.stage, this.away = false});

  final SeasonStage stage;
  final bool away;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: AnimatedOpacity(
          opacity: away ? 0 : 1,
          duration: const Duration(milliseconds: 180),
          child: CustomPaint(painter: _StagePainter(stage, Theme.of(context).brightness == Brightness.dark), size: Size.infinite),
        ),
      ),
    ),
  );
}

class _StagePainter extends CustomPainter {
  _StagePainter(this.stage, this.dark) : super(repaint: stage);

  final SeasonStage stage;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) => stage.paint(canvas, dark: dark);

  @override
  bool shouldRepaint(_StagePainter old) => old.stage != stage || old.dark != dark;
}

/// The tab bar ([child]), and the snow that settles on it.
class SeasonShelf extends StatefulWidget {
  const SeasonShelf({super.key, required this.child});

  final Widget child;

  static _SeasonShelfState? _here;

  /// The bar's pill on the screen, while the first pages are in front.
  static Rect? onScreen() {
    final box = _here?.context.findRenderObject();
    if (SeasonPages.place.value != SeasonPlace.tabs || box is! RenderBox || !box.hasSize) return null;
    // From the sizes alone: a page sliding away takes the bar with it.
    final screen = SeasonTurns.screen;
    return GlassTabBar.pillIn(box.size).translate((screen.width - box.size.width) / 2, screen.height - box.size.height);
  }

  @override
  State<SeasonShelf> createState() => _SeasonShelfState();
}

class _SeasonShelfState extends State<SeasonShelf> {
  @override
  void initState() {
    super.initState();
    SeasonShelf._here = this;
  }

  @override
  void dispose() {
    if (SeasonShelf._here == this) SeasonShelf._here = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          child: ValueListenableBuilder(
            valueListenable: SeasonLayer.stage,
            builder: (context, stage, _) => stage == null || !stage.look.has(SeasonEffect.snow)
                ? const SizedBox.shrink()
                : RepaintBoundary(child: CustomPaint(painter: _CapPainter(stage.snowOnBar, Theme.of(context).brightness == Brightness.dark))),
          ),
        ),
      ),
    ],
  );
}

class _CapPainter extends CustomPainter {
  _CapPainter(this.cap, this.dark) : super(repaint: cap);

  final SeasonCap cap;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final pill = GlassTabBar.pillIn(size);
    canvas.translate(pill.left, pill.top);
    cap.paint(canvas, dark: dark);
  }

  @override
  bool shouldRepaint(_CapPainter old) => old.cap != cap || old.dark != dark;
}

/// One of the app's first pages, with the string of lights across its top
/// while the occasion has one. It hangs from the page itself: scrolling takes
/// it away.
class SeasonTop extends StatefulWidget {
  const SeasonTop({super.key, required this.child});

  final Widget child;

  /// What the lights need above a page that starts right under the clock.
  static double roomOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Room>()?.room ?? 0;

  @override
  State<SeasonTop> createState() => _SeasonTopState();
}

class _SeasonTopState extends State<SeasonTop> {
  final _scrolled = ValueNotifier<double>(0);

  bool _onScroll(ScrollNotification n) {
    if (n.depth == 0 && n.metrics.axis == Axis.vertical) _scrolled.value = n.metrics.pixels;
    return false;
  }

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Seasons.now,
    builder: (context, season, page) {
      final lights = season != null && season.has(SeasonEffect.lights);
      return Stack(
        fit: StackFit.expand,
        children: [
          _Room(room: lights ? 24 : 0, child: page!),
          if (lights) SeasonLights(occasion: season.occasion, top: MediaQuery.paddingOf(context).top, scrolled: _scrolled),
        ],
      );
    },
    child: NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
  );
}

class _Room extends InheritedWidget {
  const _Room({required this.room, required super.child});

  final double room;

  @override
  bool updateShouldNotify(_Room old) => old.room != room;
}

/// A string of coloured lights across the page, [top] from its edge. Its bulbs
/// take turns while the show goes on ([SeasonBulbs]), then all stay lit.
class SeasonLights extends StatefulWidget {
  const SeasonLights({super.key, required this.occasion, required this.top, this.scrolled});

  final Occasion occasion;
  final double top;

  /// How far the page under it has moved up.
  final ValueListenable<double>? scrolled;

  @override
  State<SeasonLights> createState() => _SeasonLightsState();
}

class _SeasonLightsState extends State<SeasonLights> {
  _Tile? _tile;

  @override
  void dispose() {
    _tile?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark, sharp = MediaQuery.devicePixelRatioOf(context);
    var tile = _tile;
    if (tile == null || tile.occasion != widget.occasion || tile.dark != dark || tile.sharp != sharp) {
      tile?.dispose();
      tile = _tile = _Tile(widget.occasion, dark, sharp);
    }
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      height: widget.top + _Tile.height + 8,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: seasonStill(context) ? Duration.zero : const Duration(milliseconds: 900),
            curve: Curves.easeOut,
            builder: (_, seen, child) => Opacity(opacity: seen, child: child),
            child: RepaintBoundary(child: CustomPaint(painter: _LightsPainter(tile, widget.top, MediaQuery.sizeOf(context).width, widget.scrolled))),
          ),
        ),
      ),
    );
  }
}

class _LightsPainter extends CustomPainter {
  _LightsPainter(this.tile, this.top, this.screen, this.scrolled) : super(repaint: Listenable.merge([SeasonBulbs.light, ?scrolled]));

  final _Tile tile;
  final double top, screen;
  final ValueListenable<double>? scrolled;

  @override
  void paint(Canvas canvas, Size size) {
    // Up with the page, and gone before the page's small title is there.
    final up = scrolled?.value ?? 0, seen = 1 - (up / 18).clamp(0.0, 1.0), y = top - up;
    if (seen == 0) return;
    // The middle of a piece in the middle of the page, as on the site.
    var first = (size.width - _Tile.width) / 2 % _Tile.width - _Tile.width;
    if (size.width < screen - 1) {
      // On a tablet the page is a column: the string is tied at both its ends.
      const drop = _Tile.width / 2;
      final long = (size.width / drop).floor() * drop, from = (size.width - long) / 2;
      first = from;
      final knot = Paint()..color = tile.wire.withValues(alpha: seen);
      canvas
        ..drawCircle(Offset(from, y + 3), 2.4, knot)
        ..drawCircle(Offset(from + long, y + 3), 2.4, knot)
        ..clipRect(Rect.fromLTWH(from, y - 4, long, _Tile.height + 4));
    }
    final (a, b) = SeasonBulbs.light.value;
    for (final (image, light) in [(tile.string, 1.0), (tile.one, a), (tile.two, b)]) {
      final paint = Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(255, 255, 255, light * seen);
      final whole = Offset.zero & Size(image.width.toDouble(), image.height.toDouble());
      for (var x = first; x < size.width; x += _Tile.width) {
        canvas.drawImageRect(image, whole, Rect.fromLTWH(x, y, _Tile.width, _Tile.height), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_LightsPainter old) => old.tile != tile || old.top != top || old.screen != screen || old.scrolled != scrolled;
}

/// One length of the string: four bulbs, lit two at a time (public/season on the site).
class _Tile {
  _Tile(this.occasion, this.dark, this.sharp) {
    final (night, day) = switch (occasion) {
      Occasion.newYear => (const [0xFFFFD166, 0xFFB8F23F, 0xFFFFF4D6, 0xFFFFB547], const [0xFFFFB81F, 0xFF86CB1B, 0xFFFFD27A, 0xFFFF9A1F]),
      Occasion.christmas => (const [0xFFFF5A4F, 0xFFFFC83D, 0xFF4FCF7B, 0xFFFFEEC2], const [0xFFE8362C, 0xFFFFB81F, 0xFF21A456, 0xFFFFD27A]),
    };
    final colours = [for (final c in dark ? night : day) Color(c)];
    string = _draw((canvas) {
      canvas.drawPath(
        Path()
          ..moveTo(-2, 3)
          ..quadraticBezierTo(34, 21, 68, 3)
          ..quadraticBezierTo(102, 21, 138, 3),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = wire,
      );
      for (var i = 0; i < 4; i++) {
        _bulb(canvas, i, colours[i], lit: false);
      }
    });
    ui.Image pair(int first) => _draw((canvas) {
      for (final i in [first, first + 2]) {
        _bulb(canvas, i, colours[i], lit: true);
      }
    });
    one = pair(0);
    two = pair(1);
  }

  static const width = 136.0, height = 40.0;

  final Occasion occasion;
  final bool dark;
  final double sharp;
  late final ui.Image string, one, two;

  Color get wire => dark ? const Color(0xFF2F4336) : const Color(0xFF5E7467);

  void _bulb(Canvas canvas, int i, Color colour, {required bool lit}) {
    final x = 17.0 + 34 * i;
    if (lit) {
      const reach = 16.0;
      final at = Offset(x, 18.8), glow = dark ? .62 : .4;
      canvas.drawCircle(
        at,
        reach,
        Paint()
          ..shader = ui.Gradient.radial(
            at,
            reach,
            [colour.withValues(alpha: glow), colour.withValues(alpha: glow * .32), colour.withValues(alpha: 0)],
            const [0, .45, 1],
          ),
      );
    }
    canvas.save();
    canvas.translate(x, 12.3);
    canvas.rotate((i.isEven ? 8 : -8) * math.pi / 180);
    if (!lit) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-2.3, -3.4, 4.6, 3.8), const Radius.circular(1)),
        Paint()..color = dark ? const Color(0xFF24352B) : const Color(0xFF43574B),
      );
    }
    canvas.drawPath(
      Path()
        ..moveTo(-2.6, 0)
        ..cubicTo(-5.4, 4.4, -4.6, 10.6, 0, 12.6)
        ..cubicTo(4.6, 10.6, 5.4, 4.4, 2.6, 0)
        ..close(),
      Paint()..color = lit ? colour : colour.withValues(alpha: .42),
    );
    canvas.drawOval(Rect.fromCenter(center: const Offset(-1.5, 4.2), width: 2, height: 4.4), Paint()..color = Colors.white.withValues(alpha: lit ? .75 : .3));
    canvas.restore();
  }

  ui.Image _draw(void Function(Canvas) draw) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(sharp);
    draw(canvas);
    final picture = recorder.endRecording();
    final image = picture.toImageSync((width * sharp).ceil(), (height * sharp).ceil());
    picture.dispose();
    return image;
  }

  void dispose() {
    for (final i in [string, one, two]) {
      i.dispose();
    }
  }
}

/// [look] over the page for a few seconds, for the admin alone and unsaved; a
/// page change is shown last, from [at].
void playSeason(BuildContext context, SeasonLook look, {required Offset at}) {
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Preview(look: look, at: at, onDone: () => entry.remove()),
  );
  Overlay.of(context, rootOverlay: true).insert(entry);
}

class _Preview extends StatefulWidget {
  const _Preview({required this.look, required this.at, required this.onDone});

  final SeasonLook look;
  final Offset at;
  final VoidCallback onDone;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> with TickerProviderStateMixin {
  late final _stage = SeasonStage(vsync: this, look: widget.look);
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 460));
  final _timers = <Timer>[];
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stage.size = MediaQuery.sizeOf(context);
    if (_started) return;
    _started = true;
    final still = seasonStill(context);
    void at(int ms, VoidCallback run) => _timers.add(Timer(Duration(milliseconds: ms), run));
    if (!still) {
      _stage.arrive();
      final shown = widget.look.effects.any((e) => e != SeasonEffect.lights) ? 5600 : 900;
      at(shown, () {
        _turn.forward(from: 0);
        _stage.turn(widget.at, () => _turn.isAnimating ? _turn.value : 1);
      });
      at(shown + 1200, () => _stage.linger(0));
    }
    at(still ? 4000 : 11000, widget.onDone);
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _turn.dispose();
    _stage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (widget.look.has(SeasonEffect.lights)) SeasonLights(occasion: widget.look.occasion, top: MediaQuery.paddingOf(context).top + kToolbarHeight),
        SeasonCanvas(stage: _stage),
      ],
    ),
  );
}
