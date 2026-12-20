// The welcome, the first time the app opens (before sign-in): the site's
// landing 3D stage (assets/stage, built from the site's engine, so it plays
// offline) with the words and buttons drawn by the app on top. The lights
// come on, then the camera glides through the site's scenes — matches,
// squad, venues, tournaments — to the closing shot, where the member allows
// notifications and location, then signs up or signs in. Silent. Shown once.
import 'dart:async';
import 'dart:convert';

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
import '../../core/theme.dart';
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
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: override != null ? Colors.transparent : const Color(0xFF050806),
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
            // The words and buttons. Empty space lets touches through to the stage (the ball, swipes).
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, pad.bottom + 20),
                child: AnimatedOpacity(
                  opacity: _ready ? 1 : 0,
                  duration: const Duration(milliseconds: 700),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 650),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: SlideTransition(
                            position: Tween(begin: const Offset(0, .08), end: Offset.zero).animate(a),
                            child: child,
                          ),
                        ),
                        layoutBuilder: (current, previous) => Stack(alignment: Alignment.bottomCenter, children: [...previous, ?current]),
                        child: KeyedSubtree(key: ValueKey(_step), child: _content()),
                      ),
                      const SizedBox(height: 22),
                      _footer(),
                    ],
                  ),
                ),
              ),
            ),
            // Skip, until the last step.
            if (_step != _Step.last)
              Positioned(
                top: pad.top + 8,
                left: 12,
                child: AnimatedOpacity(
                  opacity: _ready ? 1 : 0,
                  duration: const Duration(milliseconds: 700),
                  child: TextButton(
                    onPressed: () => _go(_Step.permissions),
                    child: T(st('welcome.skip'), weight: FontWeight.w600, color: Colors.white.withValues(alpha: .8)),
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

  Widget _footer() {
    if (_step == _Step.last) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PrimaryButton(label: st('welcome.final.signUp'), onPressed: () => _finish('/sign-up')),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () => _finish('/sign-in'),
            child: T(st('welcome.final.signIn'), weight: FontWeight.w600, color: Colors.white.withValues(alpha: .85)),
          ),
        ],
      );
    }
    return Row(
      children: [
        _Dots(count: _Step.values.length, at: _step.index, onTap: (i) => _go(_Step.values[i])),
        const Spacer(),
        _NextButton(label: st('welcome.next'), onTap: _next),
      ],
    );
  }
}

/// A chapter's words, as the site sets them: a small kicker, a large title (its last line in lime), a line of body.
class _Words extends StatelessWidget {
  const _Words({required this.kicker, required this.title, this.body, this.big = false});

  final String kicker;
  final List<String> title;
  final String? body;
  final bool big;

  @override
  Widget build(BuildContext context) {
    const lime = Color(0xFFBFF53B);
    final shadow = [Shadow(color: Colors.black.withValues(alpha: .55), blurRadius: 18)];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Rise(
          delay: 0,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 18, height: 2, color: lime),
              const SizedBox(width: 10),
              Text(
                kicker,
                style: TextStyle(color: lime, fontSize: 14, fontWeight: FontWeight.w700, shadows: shadow),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < title.length; i++)
          _Rise(
            delay: 90 + i * 110,
            child: Text(
              title[i],
              style: TextStyle(
                color: i == title.length - 1 && title.length > 1 ? lime : Colors.white,
                fontSize: big ? 44 : 34,
                height: 1.18,
                fontWeight: FontWeight.w800,
                shadows: shadow,
              ),
            ),
          ),
        if (body != null) ...[
          const SizedBox(height: 12),
          _Rise(
            delay: 120 + title.length * 110,
            child: Text(
              body!,
              style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 16, height: 1.55, shadows: shadow),
            ),
          ),
        ],
      ],
    );
  }
}

/// Rises into place a little after its chapter appears (each line in turn, as the site's copy does).
class _Rise extends StatefulWidget {
  const _Rise({required this.delay, required this.child});

  final int delay;
  final Widget child;

  @override
  State<_Rise> createState() => _RiseState();
}

class _RiseState extends State<_Rise> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 750));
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
    final a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
    return AnimatedBuilder(
      animation: a,
      builder: (_, child) => Opacity(
        opacity: a.value,
        child: Transform.translate(offset: Offset(0, 22 * (1 - a.value)), child: child),
      ),
      child: widget.child,
    );
  }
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
    final locationNo = location == LocationPermission.deniedForever;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Words(kicker: st('welcome.permissions.chapter'), title: [st('welcome.permissions.title')]),
        const SizedBox(height: 18),
        _Rise(
          delay: 260,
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
          delay: 380,
          child: _Ask(
            icon: PhFill.mapPin,
            title: st('welcome.permissions.location'),
            body: st('welcome.permissions.locationBody'),
            allowed: locationOk,
            blocked: locationNo,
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
    const lime = Color(0xFFBFF53B);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: ShapeDecoration(
        color: const Color(0xFF131C18).withValues(alpha: .82),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xFF1F2B25)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(color: Color(0x26BFF53B), shape: BoxShape.circle),
            child: Icon(icon, color: lime, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  blocked && !allowed ? st('welcome.permissions.denied') : body,
                  style: TextStyle(color: Colors.white.withValues(alpha: .7), fontSize: 13.5, height: 1.45),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (allowed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(PhBold.check, color: lime, size: 16),
                  const SizedBox(width: 4),
                  Text(
                    st('welcome.permissions.allowed'),
                    style: const TextStyle(color: lime, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            )
          else if (!blocked)
            Tap(
              onTap: onAllow,
              haptic: true,
              label: st('welcome.permissions.allow'),
              child: Container(
                margin: const EdgeInsets.only(top: 2),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                decoration: const ShapeDecoration(color: lime, shape: StadiumBorder()),
                child: Text(
                  st('welcome.permissions.allow'),
                  style: const TextStyle(color: Color(0xFF0D1B14), fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.at, required this.onTap});

  final int count;
  final int at;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 320),
                curve: Motion.easeOut,
                width: i == at ? 22 : 7,
                height: 7,
                decoration: ShapeDecoration(color: i == at ? const Color(0xFFBFF53B) : Colors.white.withValues(alpha: .3), shape: const StadiumBorder()),
              ),
            ),
          ),
      ],
    );
  }
}

class _NextButton extends StatelessWidget {
  const _NextButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tap(
      onTap: onTap,
      haptic: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 13, 22, 13),
        decoration: const ShapeDecoration(color: Color(0xFFBFF53B), shape: StadiumBorder()),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(color: Color(0xFF0D1B14), fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 8),
            const Icon(PhBold.arrowLeft, color: Color(0xFF0D1B14), size: 18),
          ],
        ),
      ),
    );
  }
}

/// Where the stage can't run: the site's still image of the pitch at night, under the same grade.
class _Still extends StatelessWidget {
  const _Still();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -.35),
          radius: 1.1,
          colors: [Color(0xFF1D5E32), Color(0xFF0E2419), Color(0xFF050806)],
          stops: [0, .45, 1],
        ),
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
