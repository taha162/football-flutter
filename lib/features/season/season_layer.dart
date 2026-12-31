// The occasion's look in its places (…0067): what moves over the pages
// ([SeasonLayer]), the snow on the tab bar, to be played with ([SeasonShelf],
// [SeasonReach]), and the string of lights over the first pages ([SeasonTop]).
// It starts, changes and ends by the clock while the app is open, and marks
// midnight on New Year's Eve. With reduced motion only the lights stay.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/phone_font.dart';
import '../../ui/glass_tab_bar.dart';
import '../opening/opening_look.dart';
import 'season.dart';
import 'season_art.dart';
import 'season_snow.dart';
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
  DateTime? _left;
  late final AppLifecycleListener _life;

  static bool get _lively => const {SeasonPlace.tabs, SeasonPlace.page}.contains(SeasonPages.place.value);

  @override
  void initState() {
    super.initState();
    Seasons.now.addListener(_changed);
    SeasonPages.moves.addListener(_moved);
    SeasonPages.place.addListener(_placed);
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
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_touched);
    _life.dispose();
    _end();
    super.dispose();
  }

  void _touched(PointerEvent e) {
    if (e is! PointerDownEvent) return;
    SeasonTurns.touched(e.position);
    final snow = SeasonShelf.snow.value, bar = snow == null ? null : SeasonShelf.onScreen();
    if (bar != null && bar.contains(e.position)) snow!.knock(e.position.dx - bar.left);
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
    final stage = SeasonStage(vsync: this, look: season)
      ..size = MediaQuery.sizeOf(context)
      ..waiting = _covered;
    setState(() => _stage = stage);
    SeasonLayer.stage.value = stage;
    final at = nextNewYear(DateTime.now());
    _midnight = Timer(at.difference(DateTime.now()), () {
      // A phone asleep at midnight gets no show the next morning.
      if (_lively && DateTime.now().difference(at) < const Duration(minutes: 1)) stage.midnight();
    });
    _arrive();
  }

  void _arrive() {
    if (!_lively) return;
    _arrived = true;
    _stage?.arrive();
  }

  void _moved() => _then(() {
    final stage = _stage;
    if (stage == null) return;
    if (SeasonPages.place.value == SeasonPlace.chat) {
      stage.clear();
    } else if (!_lively) {
      stage.quiet();
    } else if (!_arrived) {
      _arrive();
    }
  });

  void _placed() => _then(() {
    setState(() => _stage?.waiting = _covered);
    if (_stage != null && !_arrived) _arrive();
  });

  /// A sheet or a question open over the page isn't snowed on: the show waits for it.
  static bool get _covered => SeasonPages.place.value == SeasonPlace.covered;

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

/// The tab bar ([child]), and the snow on it ([SeasonSnow]).
class SeasonShelf extends StatefulWidget {
  const SeasonShelf({super.key, required this.child});

  final Widget child;

  static _SeasonShelfState? _here;

  /// The snow while there is some; null on an ordinary day.
  static final ValueNotifier<SeasonSnow?> snow = ValueNotifier(null);

  /// The name's letters, drawn once.
  static Future<({List<Offset> points, Size size, double step})>? _name;

  @visibleForTesting
  static set name(({List<Offset> points, Size size, double step}) v) => _name = SynchronousFuture(v);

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

class _SeasonShelfState extends State<SeasonShelf> with TickerProviderStateMixin {
  SeasonSnow? _snow;
  bool _still = true;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    SeasonShelf._here = this;
    Seasons.now.addListener(_look);
    SeasonPages.moves.addListener(_moved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = seasonStill(context);
    if (still == _still) return;
    _still = still;
    _look();
  }

  @override
  void dispose() {
    Seasons.now.removeListener(_look);
    SeasonPages.moves.removeListener(_moved);
    if (SeasonShelf._here == this) SeasonShelf._here = null;
    _end();
    super.dispose();
  }

  void _end() {
    _asked++;
    final was = _snow;
    _snow = null;
    if (was == null) return;
    if (SeasonShelf.snow.value == was) SeasonShelf.snow.value = null;
    GlassTabBar.above = 0;
    was.dispose();
  }

  Future<void> _look() async {
    final wanted = !_still && (Seasons.now.value?.has(SeasonEffect.snow) ?? false);
    if (wanted == (_snow != null)) return;
    if (!wanted) return setState(_end);
    final turn = ++_asked;
    // After the app's opening, and once the page itself is up.
    if (Opening.playing) await Opening.over;
    final name = await (SeasonShelf._name ??= letterPoints(
      'الملعب',
      width: SeasonSnow.nameWidth,
      most: SeasonSnow.grains,
      font: PhoneFont.family,
      fallback: PhoneFont.fallback,
    ));
    if (!mounted || turn != _asked || name.points.isEmpty) return;
    final snow = SeasonSnow(vsync: this, onFeel: _feel)
      ..word = SeasonPages.tab == 0
      ..write(name);
    setState(() => _snow = snow);
    GlassTabBar.above = 24;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _snow != snow) return;
      snow.arrive();
      SeasonShelf.snow.value = snow;
    });
  }

  static void _feel(SnowFeel feel) => unawaited(switch (feel) {
    SnowFeel.grip => HapticFeedback.selectionClick(),
    SnowFeel.burst => HapticFeedback.lightImpact(),
    SnowFeel.land => HapticFeedback.mediumImpact(),
  });

  void _moved() {
    final snow = _snow;
    if (snow == null || SeasonPages.place.value != SeasonPlace.tabs) return;
    snow
      ..word = SeasonPages.tab == 0
      ..stir();
  }

  @override
  Widget build(BuildContext context) {
    final snow = _snow;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        if (snow != null)
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, box) {
                final pill = GlassTabBar.pillIn(box.biggest);
                snow.fit(pill.size);
                return _SnowTouch(
                  snow: snow,
                  origin: pill.topLeft,
                  child: ExcludeSemantics(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _SnowPainter(snow, pill.topLeft, Theme.of(context).brightness == Brightness.dark, Theme.of(context).scaffoldBackgroundColor),
                          size: Size.infinite,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _SnowPainter extends CustomPainter {
  _SnowPainter(this.snow, this.origin, this.dark, this.ground) : super(repaint: snow);

  final SeasonSnow snow;
  final Offset origin;
  final bool dark;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(origin.dx, origin.dy);
    snow.paint(canvas, dark: dark, ground: ground);
  }

  @override
  bool shouldRepaint(_SnowPainter old) => old.snow != snow || old.origin != origin || old.dark != dark || old.ground != ground;
}

/// Touches meant for the snow go to it, every other one passes to what is
/// under it. [origin]: the pill's corner in here.
class _SnowTouch extends StatelessWidget {
  const _SnowTouch({required this.snow, required this.origin, this.child});

  final SeasonSnow snow;
  final Offset origin;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) => snow.press(e.localPosition - origin, e.timeStamp, lift: e.kind == PointerDeviceKind.touch ? 26 : 0),
    onPointerMove: (e) => snow.move(e.localPosition - origin, e.timeStamp),
    onPointerUp: (_) => snow.release(),
    onPointerCancel: (_) => snow.release(),
    child: CustomPaint(painter: _SnowReach(snow, origin), size: Size.infinite, child: child),
  );
}

class _SnowReach extends CustomPainter {
  const _SnowReach(this.snow, this.origin);

  final SeasonSnow snow;
  final Offset origin;

  @override
  bool hitTest(Offset position) => snow.covers(position - origin);

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool shouldRepaint(_SnowReach old) => false;
}

/// Over the first pages ([child]): the part of the snow that stands higher
/// than the tab bar's own room, where a page would take the touch.
class SeasonReach extends StatelessWidget {
  const SeasonReach({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      ValueListenableBuilder(
        valueListenable: SeasonShelf.snow,
        builder: (context, snow, _) {
          final bar = snow == null ? null : SeasonShelf.onScreen();
          return bar == null ? const SizedBox.shrink() : _SnowTouch(snow: snow!, origin: bar.topLeft);
        },
      ),
    ],
  );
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
          if (lights) SeasonLights(top: MediaQuery.paddingOf(context).top, scrolled: _scrolled),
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

/// A string of warm lights across the page, [top] from its edge: lit, and still.
class SeasonLights extends StatefulWidget {
  const SeasonLights({super.key, required this.top, this.scrolled});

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
    _tile?.string.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark, sharp = MediaQuery.devicePixelRatioOf(context);
    var tile = _tile;
    if (tile == null || tile.dark != dark || tile.sharp != sharp) {
      tile?.string.dispose();
      tile = _tile = _Tile(dark, sharp);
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
  _LightsPainter(this.tile, this.top, this.screen, this.scrolled) : super(repaint: scrolled);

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
    final image = tile.string, whole = Offset.zero & Size(image.width.toDouble(), image.height.toDouble());
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(255, 255, 255, seen);
    for (var x = first; x < size.width; x += _Tile.width) {
      canvas.drawImageRect(image, whole, Rect.fromLTWH(x, y, _Tile.width, _Tile.height), paint);
    }
  }

  @override
  bool shouldRepaint(_LightsPainter old) => old.tile != tile || old.top != top || old.screen != screen || old.scrolled != scrolled;
}

/// One length of the string: four lit bulbs (public/season on the site).
class _Tile {
  _Tile(this.dark, this.sharp) {
    const night = [0xFFFFD166, 0xFFB8F23F, 0xFFFFF4D6, 0xFFFFB547], day = [0xFFFFB81F, 0xFF86CB1B, 0xFFFFD27A, 0xFFFF9A1F];
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(sharp)
      ..drawPath(
        Path()
          ..moveTo(-2, 3)
          ..quadraticBezierTo(34, 21, 68, 3)
          ..quadraticBezierTo(102, 21, 138, 3),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = wire,
      );
    for (var i = 0; i < 4; i++) {
      _bulb(canvas, i, Color(dark ? night[i] : day[i]));
    }
    final picture = recorder.endRecording();
    string = picture.toImageSync((width * sharp).ceil(), (height * sharp).ceil());
    picture.dispose();
  }

  static const width = 136.0, height = 40.0;

  final bool dark;
  final double sharp;
  late final ui.Image string;

  Color get wire => dark ? const Color(0xFF2F4336) : const Color(0xFF5E7467);

  void _bulb(Canvas canvas, int i, Color colour) {
    final x = 17.0 + 34 * i, at = Offset(x, 18.8);
    const reach = 13.0;
    final glow = dark ? .3 : .22;
    canvas
      ..drawCircle(
        at,
        reach,
        Paint()
          ..shader = ui.Gradient.radial(
            at,
            reach,
            [colour.withValues(alpha: glow), colour.withValues(alpha: glow * .32), colour.withValues(alpha: 0)],
            const [0, .45, 1],
          ),
      )
      ..save()
      ..translate(x, 12.3)
      ..rotate((i.isEven ? 8 : -8) * math.pi / 180)
      ..drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-2.1, -3.2, 4.2, 3.6), const Radius.circular(1)),
        Paint()..color = dark ? const Color(0xFF24352B) : const Color(0xFF43574B),
      )
      ..drawPath(
        Path()
          ..moveTo(-2.3, 0)
          ..cubicTo(-4.8, 4, -4.1, 9.6, 0, 11.4)
          ..cubicTo(4.1, 9.6, 4.8, 4, 2.3, 0)
          ..close(),
        Paint()..color = colour.withValues(alpha: dark ? .86 : .95),
      )
      ..drawOval(Rect.fromCenter(center: const Offset(-1.3, 3.8), width: 1.7, height: 3.9), Paint()..color = Colors.white.withValues(alpha: .55))
      ..restore();
  }
}

/// [look] over the page for a few seconds, midnight's part too: for the admin
/// alone and unsaved.
void playSeason(BuildContext context, SeasonLook look) {
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Preview(look: look, onDone: () => entry.remove()),
  );
  Overlay.of(context, rootOverlay: true).insert(entry);
}

class _Preview extends StatefulWidget {
  const _Preview({required this.look, required this.onDone});

  final SeasonLook look;
  final VoidCallback onDone;

  static const lasts = Duration(seconds: 11);

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> with TickerProviderStateMixin {
  late final _stage = SeasonStage(vsync: this, look: widget.look);
  final _timers = <Timer>[];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stage.size = MediaQuery.sizeOf(context);
    if (_timers.isNotEmpty) return;
    void at(int ms, VoidCallback run) => _timers.add(Timer(Duration(milliseconds: ms), run));
    if (!seasonStill(context)) {
      _stage.arrive();
      at(900, _stage.midnight);
      at(8200, _stage.quiet);
    }
    at(_Preview.lasts.inMilliseconds, widget.onDone);
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _stage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (widget.look.has(SeasonEffect.lights)) SeasonLights(top: MediaQuery.paddingOf(context).top + kToolbarHeight),
        SeasonCanvas(stage: _stage),
      ],
    ),
  );
}
