// The welcome, the first time the app opens (before sign-in): the site's
// landing 3D stage (assets/stage, built from the site's engine, so it plays
// offline) with the words and buttons drawn by the app on top. The lights
// come on, then the camera glides through the site's scenes — matches,
// squad, venues, tournaments — to the closing shot, where the member allows
// notifications and location, then signs up or signs in. Silent. Shown once.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/push.dart';
import '../../core/texts.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

/// Whether the welcome has been seen on this phone (read once at start-up).
abstract final class Welcome {
  static const _key = 'welcome_seen';
  static bool seen = true;

  static Future<void> load() async {
    try {
      seen = (await SharedPreferences.getInstance()).getBool(_key) ?? false;
    } catch (_) {
      seen = true; // storage unreadable: never trap anyone in the welcome
    }
  }

  static Future<void> markSeen() async {
    seen = true;
    try {
      await (await SharedPreferences.getInstance()).setBool(_key, true);
    } catch (_) {}
  }
}

/// The steps: five of the site's scenes, then permissions and the end, both on its closing shot.
enum _Step { hero, matches, squad, venues, tournaments, permissions, last }

const _scene = {_Step.hero: 0, _Step.matches: 1, _Step.squad: 2, _Step.venues: 3, _Step.tournaments: 4, _Step.permissions: 5, _Step.last: 5};

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  /// Tests and previews: what to show in place of the stage (null: the stage itself).
  @visibleForTesting
  static Widget Function()? stageOverride;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> with WidgetsBindingObserver {
  WebViewController? _web;
  var _step = _Step.hero;
  // Which way the last page turn went: the words leave the way they came.
  var _forward = true;
  // The words wait for the lights (as on the site); a failsafe shows them anyway.
  var _ready = false;
  // No WebGL, or no web view (tests): the still image, and swipes handled here.
  var _still = false;
  Timer? _failsafe;
  bool? _push;
  LocationPermission? _location;

  static bool get _hasWebView => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _failsafe = Timer(const Duration(seconds: 6), () => _show());
    try {
      if (!_hasWebView) throw UnsupportedError('no web view');
      _web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF050806))
        ..addJavaScriptChannel('Malab', onMessageReceived: (m) => _onStage(m.message))
        ..setNavigationDelegate(NavigationDelegate(onPageFinished: (_) => _startStage()))
        ..loadFlutterAsset('assets/stage/index.html');
    } catch (_) {
      // No web view on this platform (or in tests): the still image.
      _web = null;
      _still = true;
      _ready = true;
    }
    _readPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _failsafe?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The stage rests while the app is in the background.
    _js('malab.pause(${state != AppLifecycleState.resumed})');
    if (state == AppLifecycleState.resumed) _readPermissions();
  }

  void _js(String code) => _web?.runJavaScript(code).catchError((_) {});

  void _startStage() {
    final markers = [
      for (final p in const ['goalkeeper', 'defender', 'midfielder', 'forward']) {'position': p, 'title': st('welcome.positions.$p'), 'detail': ''},
    ];
    _js('malab.start(${jsonEncode({'markers': markers})})');
  }

  void _onStage(String raw) {
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['type']) {
      case 'intro':
        if (m['phase'] == 'headline' || m['phase'] == 'done') _show();
      case 'fallback':
        setState(() => _still = true);
        _show();
      case 'swipe':
        m['dir'] == 'next' ? _next() : _back();
      case 'kick':
        HapticFeedback.lightImpact();
    }
  }

  void _show() {
    _failsafe?.cancel();
    if (mounted && !_ready) setState(() => _ready = true);
  }

  Future<void> _readPermissions() async {
    final push = await pushStatus();
    LocationPermission? location;
    try {
      location = await Geolocator.checkPermission();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _push = push?.allowed;
      _location = location;
    });
  }

  void _go(_Step s) {
    if (s == _step) return;
    HapticFeedback.selectionClick();
    setState(() {
      _forward = s.index > _step.index;
      _step = s;
      _ready = true;
    });
    _js('malab.skip(); malab.go(${_scene[s]})');
  }

  void _next() {
    if (_step.index < _Step.values.length - 1) _go(_Step.values[_step.index + 1]);
  }

  void _back() {
    if (_step.index > 0) _go(_Step.values[_step.index - 1]);
  }

  Future<void> _finish(String to) async {
    await Welcome.markSeen();
    if (mounted) context.go(to);
  }

  Future<void> _askPush() async {
    final ok = await askPushPermission();
    if (mounted) setState(() => _push = ok);
  }

  Future<void> _askLocation() async {
    LocationPermission p;
    try {
      p = await Geolocator.requestPermission();
    } catch (_) {
      p = LocationPermission.denied;
    }
    if (mounted) setState(() => _location = p);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final override = WelcomeScreen.stageOverride;
    final stage = override != null
        ? override()
        : _still || _web == null
        ? const _Still()
        : WebViewWidget(controller: _web!, gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer())});
    final last = _step == _Step.last;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: override != null ? Colors.transparent : _Ink.night,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Without the stage's own swipe (still image), the app turns the pages.
            if (_still && override == null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (v > 250) _next();
                  if (v < -250) _back();
                },
                child: stage,
              )
            else
              stage,
            // A lime glow rising behind the words, breathing slowly (the floodlights' spill on the turf).
            const IgnorePointer(child: _Aura()),
            // A dark band behind the progress, so it reads over the lit boards.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: pad.top + 90,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black.withValues(alpha: .7), Colors.black.withValues(alpha: 0)],
                    ),
                  ),
                ),
              ),
            ),
            // Top: the progress, one segment per step, and Skip.
            Positioned(
              top: pad.top + 10,
              left: 16,
              right: 16,
              child: _Reveal(
                on: _ready,
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: ShapeDecoration(
                          color: _Ink.glass,
                          shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: .12))),
                        ),
                        child: _Progress(count: _Step.values.length, at: _step.index),
                      ),
                    ),
                    const SizedBox(width: 14),
                    AnimatedOpacity(
                      opacity: last ? 0 : 1,
                      duration: const Duration(milliseconds: 300),
                      child: IgnorePointer(
                        ignoring: last,
                        child: _GlassPill(label: st('welcome.skip'), onTap: () => _go(_Step.permissions)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Bottom: the chapter's words, then the button. Empty space lets touches through to the stage.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, pad.bottom + 18),
                child: _Reveal(
                  on: _ready,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 520),
                        reverseDuration: const Duration(milliseconds: 260),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, a) {
                          // In Arabic the next page comes from the left; going back, from the right.
                          final incoming = child.key == ValueKey(_step);
                          final dx = (_forward == incoming ? -1 : 1) * .12;
                          return FadeTransition(
                            opacity: a,
                            child: SlideTransition(
                              position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(a),
                              child: child,
                            ),
                          );
                        },
                        layoutBuilder: (current, previous) => Stack(alignment: Alignment.bottomCenter, children: [...previous, ?current]),
                        child: KeyedSubtree(key: ValueKey(_step), child: _content()),
                      ),
                      const SizedBox(height: 24),
                      _Action(
                        last: last,
                        progress: _step.index / (_Step.values.length - 1),
                        nextLabel: st('welcome.next'),
                        signUpLabel: st('welcome.final.signUp'),
                        onNext: _next,
                        onSignUp: () => _finish('/sign-up'),
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 420),
                        curve: Curves.easeOutCubic,
                        child: last
                            ? Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: TextButton(
                                  onPressed: () => _finish('/sign-in'),
                                  child: Text(
                                    st('welcome.final.signIn'),
                                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              )
                            : const SizedBox(width: double.infinity),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content() => switch (_step) {
    _Step.hero => _Words(
      kicker: st('welcome.hero.kicker'),
      title: [st('welcome.hero.line1'), st('welcome.hero.line2')],
      body: st('welcome.hero.body'),
      big: true,
    ),
    _Step.matches || _Step.squad || _Step.venues || _Step.tournaments => _Words(
      kicker: st('welcome.${_step.name}.chapter'),
      title: [st('welcome.${_step.name}.title')],
      body: st('welcome.${_step.name}.body'),
    ),
    _Step.permissions => _Permissions(push: _push, location: _location, onPush: _askPush, onLocation: _askLocation),
    _Step.last => _Words(kicker: st('welcome.final.chapter'), title: [st('welcome.final.title')], big: true),
  };
}

/// The welcome's colours: the brand's lime and its night greens.
abstract final class _Ink {
  static const lime = Color(0xFFBFF53B);
  static const limeDeep = Color(0xFF8FD11E);
  static const night = Color(0xFF050806);
  static const ink = Color(0xFF0D1B14);
  static const glass = Color(0xB30F1713);
  static const line = Color(0x33FFFFFF);
}

/// Fades and lifts the overlay in once the lights are up.
class _Reveal extends StatelessWidget {
  const _Reveal({required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSlide(
    offset: on ? Offset.zero : const Offset(0, .04),
    duration: const Duration(milliseconds: 900),
    curve: Curves.easeOutCubic,
    child: AnimatedOpacity(opacity: on ? 1 : 0, duration: const Duration(milliseconds: 900), child: child),
  );
}

/// One segment per step, as stories show them: the current one fills, the ones behind stay lit.
class _Progress extends StatelessWidget {
  const _Progress({required this.count, required this.at});

  final int count;
  final int at;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 5),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Container(
                height: 3.5,
                color: Colors.white.withValues(alpha: .22),
                alignment: AlignmentDirectional.centerStart,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: i <= at ? 1 : 0),
                  duration: Duration(milliseconds: i == at ? 700 : 300),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, _) => FractionallySizedBox(
                    widthFactor: v,
                    child: Container(
                      decoration: BoxDecoration(
                        color: _Ink.lime,
                        boxShadow: [BoxShadow(color: _Ink.lime.withValues(alpha: .6 * v), blurRadius: 8)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _GlassPill extends StatelessWidget {
  const _GlassPill({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tap(
      onTap: onTap,
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: ShapeDecoration(
          color: _Ink.glass,
          shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: .16))),
        ),
        child: Text(
          label,
          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// A slow lime glow low on the screen, behind the words.
class _Aura extends StatefulWidget {
  const _Aura();

  @override
  State<_Aura> createState() => _AuraState();
}

class _AuraState extends State<_Aura> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 5))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) _c.stop();
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) {
        final t = Curves.easeInOut.transform(_c.value);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(.55 - t * .25, 1.05),
              radius: 1.0 + t * .12,
              colors: [
                _Ink.lime.withValues(alpha: .16 + t * .06),
                _Ink.lime.withValues(alpha: 0),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A chapter's words: a live chip, then the title word by word (each sharpening out of a blur), then a line of body.
class _Words extends StatelessWidget {
  const _Words({required this.kicker, required this.title, this.body, this.big = false});

  final String kicker;
  final List<String> title;
  final String? body;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final shadow = [Shadow(color: Colors.black.withValues(alpha: .6), blurRadius: 22)];
    var delay = 120;
    final lines = <Widget>[];
    for (var i = 0; i < title.length; i++) {
      final accent = i == title.length - 1 && title.length > 1;
      final style = TextStyle(
        color: accent ? _Ink.lime : Colors.white,
        fontSize: big ? 46 : 36,
        height: 1.16,
        fontWeight: FontWeight.w900,
        letterSpacing: -.3,
        shadows: shadow,
      );
      lines.add(
        Wrap(
          spacing: big ? 11 : 9,
          children: [
            for (final w in title[i].split(' '))
              _Rise(
                delay: delay += 55,
                blur: true,
                child: Text(w, style: style),
              ),
          ],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Rise(delay: 0, child: _Chip(kicker)),
        const SizedBox(height: 16),
        ...lines,
        if (body != null) ...[
          const SizedBox(height: 14),
          _Rise(
            delay: delay + 120,
            child: Text(
              body!,
              style: TextStyle(color: Colors.white.withValues(alpha: .8), fontSize: 16, height: 1.6, shadows: shadow),
            ),
          ),
        ],
      ],
    );
  }
}

/// The chapter's name in a glass chip, with a lime dot that pulses like a live broadcast's.
class _Chip extends StatefulWidget {
  const _Chip(this.text);

  final String text;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.of(context).disableAnimations;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 7, 14, 7),
      decoration: ShapeDecoration(
        color: _Ink.glass,
        shape: StadiumBorder(side: BorderSide(color: _Ink.lime.withValues(alpha: .35))),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, _) => Stack(
                alignment: Alignment.center,
                children: [
                  if (!still)
                    Container(
                      width: 6 + 8 * _c.value,
                      height: 6 + 8 * _c.value,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _Ink.lime.withValues(alpha: .45 * (1 - _c.value)),
                      ),
                    ),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: _Ink.lime),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            widget.text,
            style: const TextStyle(color: _Ink.lime, fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// Rises into place a little after its chapter appears; with `blur`, it also sharpens out of a blur.
class _Rise extends StatefulWidget {
  const _Rise({required this.delay, required this.child, this.blur = false});

  final int delay;
  final bool blur;
  final Widget child;

  @override
  State<_Rise> createState() => _RiseState();
}

class _RiseState extends State<_Rise> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer(Duration(milliseconds: widget.delay), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    final a = CurvedAnimation(parent: _c, curve: const Cubic(.2, .9, .25, 1));
    return AnimatedBuilder(
      animation: a,
      builder: (_, child) {
        final v = a.value;
        Widget w = Transform.translate(
          offset: Offset(0, 26 * (1 - v)),
          child: Transform.scale(scale: 1 + .06 * (1 - v), alignment: AlignmentDirectional.bottomStart, child: child),
        );
        if (widget.blur && v < .98) {
          final sigma = 10 * (1 - v);
          w = ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: w,
          );
        }
        return Opacity(opacity: v.clamp(0, 1), child: w);
      },
      child: widget.child,
    );
  }
}

/// The button: a lime disc with a ring that fills as the pages go by; on the last page it opens out into «sign up»,
/// with a light that sweeps across it.
class _Action extends StatefulWidget {
  const _Action({required this.last, required this.progress, required this.nextLabel, required this.signUpLabel, required this.onNext, required this.onSignUp});

  final bool last;
  final double progress;
  final String nextLabel;
  final String signUpLabel;
  final VoidCallback onNext;
  final VoidCallback onSignUp;

  @override
  State<_Action> createState() => _ActionState();
}

class _ActionState extends State<_Action> with SingleTickerProviderStateMixin {
  late final AnimationController _shine = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))..repeat();

  @override
  void dispose() {
    _shine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const size = 68.0;
    return LayoutBuilder(
      builder: (context, box) {
        final last = widget.last;
        return Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Tap(
            onTap: last ? widget.onSignUp : widget.onNext,
            haptic: true,
            label: last ? widget.signUpLabel : widget.nextLabel,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 650),
              curve: const Cubic(.2, .9, .25, 1),
              width: last ? box.maxWidth : size,
              height: last ? 60 : size,
              decoration: ShapeDecoration(
                gradient: const LinearGradient(colors: [_Ink.lime, _Ink.limeDeep], begin: Alignment.topLeft, end: Alignment.bottomRight),
                shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(last ? 22 : size / 2)),
                shadows: [BoxShadow(color: _Ink.lime.withValues(alpha: .45), blurRadius: 30, offset: const Offset(0, 8))],
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // The ring: how far through the welcome the member is.
                  if (!last)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: widget.progress),
                        duration: const Duration(milliseconds: 700),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, _) => CustomPaint(painter: _Ring(v)),
                      ),
                    ),
                  // The sweep of light on the last button.
                  if (last && !MediaQuery.of(context).disableAnimations)
                    ClipRSuperellipse(
                      borderRadius: BorderRadius.circular(22),
                      child: AnimatedBuilder(
                        animation: _shine,
                        builder: (_, _) => FractionalTranslation(
                          translation: Offset(-1.2 + 2.6 * _shine.value, 0),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [Color(0x00FFFFFF), Color(0x66FFFFFF), Color(0x00FFFFFF)], stops: [.3, .5, .7]),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      transitionBuilder: (c, a) => FadeTransition(
                        opacity: a,
                        child: ScaleTransition(scale: a, child: c),
                      ),
                      child: last
                          ? Text(
                              widget.signUpLabel,
                              key: const ValueKey('up'),
                              maxLines: 1,
                              style: const TextStyle(color: _Ink.ink, fontSize: 17, fontWeight: FontWeight.w800),
                            )
                          : const Icon(PhBold.arrowLeft, key: ValueKey('next'), color: _Ink.ink, size: 24),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.v);

  final double v;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = _Ink.ink.withValues(alpha: .15);
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = _Ink.ink;
    canvas.drawArc(r.deflate(1.25), 0, 6.2832, false, track);
    canvas.drawArc(r.deflate(1.25), -1.5708, -6.2832 * v, false, arc);
  }

  @override
  bool shouldRepaint(_Ring old) => old.v != v;
}

/// Before the end: notifications and location, each explained, each asked for only on a tap.
class _Permissions extends StatelessWidget {
  const _Permissions({required this.push, required this.location, required this.onPush, required this.onLocation});

  final bool? push;
  final LocationPermission? location;
  final VoidCallback onPush;
  final VoidCallback onLocation;

  @override
  Widget build(BuildContext context) {
    final locationOk = location == LocationPermission.always || location == LocationPermission.whileInUse;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Words(kicker: st('welcome.permissions.chapter'), title: [st('welcome.permissions.title')]),
        const SizedBox(height: 18),
        _Rise(
          delay: 380,
          child: _Ask(
            icon: PhFill.bell,
            title: st('welcome.permissions.notifications'),
            body: st('welcome.permissions.notificationsBody'),
            allowed: push == true,
            onAllow: onPush,
          ),
        ),
        const SizedBox(height: 10),
        _Rise(
          delay: 500,
          child: _Ask(
            icon: PhFill.mapPin,
            title: st('welcome.permissions.location'),
            body: st('welcome.permissions.locationBody'),
            allowed: locationOk,
            blocked: location == LocationPermission.deniedForever,
            onAllow: onLocation,
          ),
        ),
      ],
    );
  }
}

class _Ask extends StatelessWidget {
  const _Ask({required this.icon, required this.title, required this.body, required this.allowed, required this.onAllow, this.blocked = false});

  final IconData icon;
  final String title;
  final String body;
  final bool allowed;
  final bool blocked;
  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      padding: const EdgeInsets.all(14),
      decoration: ShapeDecoration(
        color: _Ink.glass,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: allowed ? _Ink.lime.withValues(alpha: .55) : _Ink.line),
        ),
      ),
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: allowed ? _Ink.lime : _Ink.lime.withValues(alpha: .14), shape: BoxShape.circle),
            child: Icon(icon, color: allowed ? _Ink.ink : _Ink.lime, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 3),
                Text(
                  blocked && !allowed ? st('welcome.permissions.denied') : body,
                  style: TextStyle(color: Colors.white.withValues(alpha: .7), fontSize: 13.5, height: 1.45),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 450),
            transitionBuilder: (c, a) => ScaleTransition(
              scale: CurvedAnimation(parent: a, curve: Curves.elasticOut),
              child: c,
            ),
            child: allowed
                ? Container(
                    key: const ValueKey('ok'),
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(color: _Ink.lime, shape: BoxShape.circle),
                    child: const Icon(PhBold.check, color: _Ink.ink, size: 18),
                  )
                : blocked
                ? const SizedBox(key: ValueKey('no'), width: 34)
                : Tap(
                    key: const ValueKey('ask'),
                    onTap: onAllow,
                    haptic: true,
                    label: st('welcome.permissions.allow'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                      decoration: const ShapeDecoration(color: _Ink.lime, shape: StadiumBorder()),
                      child: Text(
                        st('welcome.permissions.allow'),
                        style: const TextStyle(color: _Ink.ink, fontSize: 14, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Where the stage can't run: the night pitch's colours under the same grade.
class _Still extends StatelessWidget {
  const _Still();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(center: Alignment(0, -.35), radius: 1.1, colors: [Color(0xFF1D5E32), Color(0xFF0E2419), _Ink.night], stops: [0, .45, 1]),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [const Color(0xFF080B09).withValues(alpha: .94), const Color(0xFF080B09).withValues(alpha: 0)],
            stops: const [0, .6],
          ),
        ),
      ),
    );
  }
}
