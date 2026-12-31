// Pages change with the occasion, as on the site: on New Year the next page
// opens in a circle from where the screen was touched, at Christmas the wind
// brings it in along a leaning edge. The page before it waits underneath and
// darkens. Going back, a conversation, and every ordinary day keep the phone's
// own page change.
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import 'season.dart';
import 'season_stage.dart';

/// One page coming in over another.
class SeasonTurn {
  SeasonTurn({required this.wind, required this.at, required this.screen, required this.progress, this.route});

  /// Along the wind; otherwise in a circle from [at].
  final bool wind;
  final Offset at;
  final Size screen;
  final Animation<double> progress;

  /// The page coming in; null for one of the app's first pages (a tab).
  final ModalRoute<dynamic>? route;

  /// It came in, or was called back.
  bool _over = false;

  /// Flutter lays a new page out unseen for one frame, as if it were in its
  /// place already (to find what flies between the two).
  bool get _unseen => route?.offstage ?? false;

  /// 0 to 1, then 1 for good.
  double get moment => _over
      ? 1
      : _unseen
      ? 0
      : progress.value;
}

abstract final class SeasonTurns {
  /// The turn going on, if one is.
  static final ValueNotifier<SeasonTurn?> running = ValueNotifier(null);

  /// Set by the season's layer: reduced motion, and the screen's size.
  static bool still = false;
  static Size screen = Size.zero;

  /// The occasion showing has page changes of its own.
  static bool get ready => (Seasons.now.value?.transition ?? false) && !still && !screen.isEmpty;

  static Offset? _touch;
  static DateTime _touched = DateTime(0);

  static void touched(Offset at) {
    _touch = at;
    _touched = DateTime.now();
  }

  /// A page starts to come in with [progress]: in the occasion's way, or null
  /// for the phone's own.
  static SeasonTurn? begin(Animation<double> progress, {ModalRoute<dynamic>? route}) {
    if (!ready) return null;
    // A page that waited for the network opens from the middle.
    final known = _touch != null && DateTime.now().difference(_touched) < const Duration(seconds: 8);
    final turn = SeasonTurn(
      wind: Seasons.now.value!.occasion == Occasion.christmas,
      at: known ? _touch! : Offset(screen.width / 2, screen.height * .6),
      screen: screen,
      progress: progress,
      route: route,
    );
    void ended(AnimationStatus status) {
      if (status.isAnimating || turn._unseen) return;
      progress.removeStatusListener(ended);
      turn._over = true;
      if (running.value == turn) running.value = null;
    }

    progress.addStatusListener(ended);
    return running.value = turn;
  }
}

/// Where the member is, for what may move over it.
enum SeasonPlace {
  /// One of the app's first pages: the tab bar is there.
  tabs,

  /// A page to look at.
  page,

  /// One to read, write or manage on: nothing moves over it.
  quiet,

  /// A conversation: it has the screen to itself.
  chat,

  /// A sheet, a question or a picture is open over the page.
  covered,
}

/// Follows the app's pages: where the member is, and each one coming in.
class SeasonPages extends NavigatorObserver {
  static final ValueNotifier<SeasonPlace> place = ValueNotifier(SeasonPlace.quiet);

  /// Goes up each time another page is in front.
  static final ValueNotifier<int> moves = ValueNotifier(0);

  /// Which of the first pages is chosen; 0 is the home page.
  static int tab = 0;

  /// The page in front, under whatever is open over it.
  Route<dynamic>? _page;

  static const _lively = {
    '/match/:id',
    '/venue/:id',
    '/team/:id',
    '/teams',
    '/player/:id',
    '/people',
    '/friends',
    '/tournament/:id',
    '/tournaments',
    '/my-matches',
    '/bookings',
    '/notifications',
    '/recruitment',
    '/opponents',
  };
  static const _chat = '/chat/:id';

  static SeasonPlace placeOf(Route<dynamic>? top) {
    final page = top?.settings;
    if (page is! Page) return SeasonPlace.covered;
    // The tabs' own page has no name (the router's shell).
    return switch (page.name) {
      null => SeasonPlace.tabs,
      _chat => SeasonPlace.chat,
      final name => _lively.contains(name) ? SeasonPlace.page : SeasonPlace.quiet,
    };
  }

  /// The router tells of the pages inside each tab here too: only the app's own count.
  bool _isOurs(Route<dynamic> route) => route.navigator == navigator;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    if (!_isOurs(topRoute)) return;
    place.value = placeOf(topRoute);
    if (topRoute.settings is! Page || topRoute == _page) return;
    _page = topRoute;
    moves.value++;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Those with a change of their own (the search) keep it.
    if (previousRoute == null || !_isOurs(route) || route is! MaterialRouteTransitionMixin || route.fullscreenDialog) return;
    if (route.settings is! Page || route.settings.name == _chat) return;
    final progress = route.animation;
    if (progress != null && progress.status == AnimationStatus.forward) SeasonTurns.begin(progress, route: route);
  }
}

/// [usual] on every page, unless the season has its own way for it.
class SeasonPageTransitionsBuilder extends PageTransitionsBuilder {
  const SeasonPageTransitionsBuilder(this.usual);

  final PageTransitionsBuilder usual;

  @override
  Duration get transitionDuration => usual.transitionDuration;
  @override
  Duration get reverseTransitionDuration => usual.reverseTransitionDuration;
  @override
  DelegatedTransitionBuilder? get delegatedTransition => usual.delegatedTransition;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      _TurningPage<T>(route: route, animation: animation, secondary: secondaryAnimation, usual: usual, child: child);
}

/// The app's page changes, with the season's over the phone's own.
const seasonPageTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: SeasonPageTransitionsBuilder(PredictiveBackPageTransitionsBuilder()),
    TargetPlatform.iOS: SeasonPageTransitionsBuilder(CupertinoPageTransitionsBuilder()),
  },
);

class _TurningPage<T> extends StatefulWidget {
  const _TurningPage({super.key, required this.route, required this.animation, required this.secondary, required this.usual, required this.child});

  final PageRoute<T> route;
  final Animation<double> animation, secondary;
  final PageTransitionsBuilder usual;
  final Widget child;

  @override
  State<_TurningPage<T>> createState() => _TurningPageState<T>();
}

class _TurningPageState<T> extends State<_TurningPage<T>> {
  /// What the phone's own change is told: the page is in its place while the
  /// season brings it in, and stays there while the season covers it.
  late final _in = ProxyAnimation(widget.animation), _under = ProxyAnimation(widget.secondary);

  /// This page's own turn, until it is over.
  SeasonTurn? _turn;

  @override
  void initState() {
    super.initState();
    final turn = SeasonTurns.running.value;
    if (turn != null && turn.route == widget.route) {
      _turn = turn;
      _in.parent = kAlwaysCompleteAnimation;
      widget.animation.addStatusListener(_ended);
    }
    SeasonTurns.running.addListener(_covered);
  }

  @override
  void didUpdateWidget(_TurningPage<T> old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation && _turn == null) _in.parent = widget.animation;
    if (old.secondary != widget.secondary && _under.parent != kAlwaysDismissedAnimation) _under.parent = widget.secondary;
  }

  void _ended(AnimationStatus status) {
    if (status.isAnimating || widget.route.offstage) return;
    widget.animation.removeStatusListener(_ended);
    _in.parent = widget.animation;
    setState(() => _turn = null);
  }

  void _covered() {
    final turn = SeasonTurns.running.value;
    _under.parent = turn?.route != null && turn!.route != widget.route ? kAlwaysDismissedAnimation : widget.secondary;
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_ended);
    SeasonTurns.running.removeListener(_covered);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SeasonReveal(turn: _turn, child: widget.usual.buildTransitions<T>(widget.route, context, _in, _under, widget.child));
}

/// The app's first pages, one in front, each kept as it was left. On an
/// occasion with page changes of its own the next one comes in that way too.
class SeasonTabs extends StatefulWidget {
  const SeasonTabs({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<SeasonTabs> createState() => _SeasonTabsState();
}

class _SeasonTabsState extends State<SeasonTabs> with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(vsync: this, duration: const Duration(milliseconds: 460))..addStatusListener(_ended);
  SeasonTurn? _turn;
  int? _from;

  /// Where these pages start on the screen (a wide one has margins).
  Offset _origin = Offset.zero;

  @override
  void initState() {
    super.initState();
    SeasonPages.tab = widget.index;
  }

  @override
  void didUpdateWidget(SeasonTabs old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    SeasonPages.tab = widget.index;
    SeasonPages.moves.value++;
    _turn = null;
    _from = null;
    if (!SeasonTurns.ready) return;
    _progress.forward(from: 0);
    _turn = SeasonTurns.begin(_progress);
    _from = old.index;
    final box = context.findRenderObject();
    _origin = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) : Offset.zero;
  }

  void _ended(AnimationStatus status) {
    if (status.isAnimating || _turn == null || !mounted) return;
    setState(() {
      _turn = null;
      _from = null;
    });
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.index, from = _from;
    // The one coming in is drawn last, over the one it covers.
    final order = [
      for (var i = 0; i < widget.children.length; i++)
        if (i != index) i,
      index,
    ];
    return Stack(
      children: [
        for (final i in order)
          Visibility(
            key: ValueKey(i),
            visible: i == index || i == from,
            maintainState: true,
            child: IgnorePointer(
              ignoring: i != index,
              child: SeasonReveal(turn: i == index ? _turn : null, origin: _origin, child: widget.children[i]),
            ),
          ),
      ],
    );
  }
}

/// [child] coming in as [turn] has it, the page behind darkening; plainly
/// [child] without one.
class SeasonReveal extends StatelessWidget {
  const SeasonReveal({super.key, this.turn, this.origin = Offset.zero, required this.child});

  final SeasonTurn? turn;

  /// Where [child] starts on the screen.
  final Offset origin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = turn;
    return CustomPaint(
      painter: t == null ? null : _Dusk(t, Theme.of(context).scaffoldBackgroundColor),
      child: ClipPath(clipper: t == null ? null : _Edge(t, origin), clipBehavior: t == null ? Clip.none : Clip.antiAlias, child: child),
    );
  }
}

class _Edge extends CustomClipper<Path> {
  _Edge(this.turn, this.origin) : super(reclip: turn.progress);

  final SeasonTurn turn;
  final Offset origin;

  @override
  Path getClip(Size size) {
    final p = turn.progress.value, screen = turn.screen;
    if (p >= 1) return Path()..addRect(Offset.zero & size);
    final path = Path();
    if (turn.wind) {
      final x = seasonWindEdge(p, screen.width);
      path
        ..moveTo(-200, 0)
        ..lineTo(x + seasonLean, 0)
        ..lineTo(x - seasonLean, screen.height)
        ..lineTo(-200, screen.height)
        ..close();
    } else {
      path.addOval(Rect.fromCircle(center: turn.at, radius: math.max(.1, seasonOpenCurve(p) * seasonReach(turn.at, screen))));
    }
    return origin == Offset.zero ? path : path.shift(-origin);
  }

  @override
  bool shouldReclip(_Edge old) => old.turn != turn || old.origin != origin;
}

class _Dusk extends CustomPainter {
  _Dusk(this.turn, this.ground) : super(repaint: turn.progress);

  final SeasonTurn turn;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(Offset.zero & size, Paint()..color = ground.withValues(alpha: .45 * turn.progress.value));

  @override
  bool shouldRepaint(_Dusk old) => old.turn != turn || old.ground != ground;
}
