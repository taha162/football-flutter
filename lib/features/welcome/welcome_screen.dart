// The first time the app opens (before sign-in, once per phone): an opening
// on the night pitch (its lines drawn in lime, a ball's run across it, the
// logo and the slogan), then the welcome: the slogan, the player, what the app
// does for a player or for a venue owner, and «أنشئ حسابًا» or sign in.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../auth/step_page.dart';
import 'intro_pages.dart';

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

const slogan = ('احنا الاسسنا الملعب،', 'واحنا النلعب بي');

const _lime = Color(0xFFBFF53B);
const _night = Color(0xFF07110C);
const _stadium = Color(0xFF0E2419);

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  /// Tests: start on the welcome itself, without the opening.
  @visibleForTesting
  static bool skipOpening = false;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

/// The first launch, in order: the opening, what the app does, then the welcome.
enum _Phase { opening, intro, welcome }

class _WelcomeScreenState extends State<WelcomeScreen> {
  late var _phase = WelcomeScreen.skipOpening ? _Phase.welcome : _Phase.opening;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Loaded while the opening plays, so no picture pops in later.
    for (final a in const [
      'assets/images/welcome/intro_near.webp',
      'assets/images/welcome/intro_book.webp',
      'assets/images/welcome/intro_team.webp',
      'assets/images/welcome/player.webp',
      'assets/images/welcome/icon_ball.webp',
      'assets/images/welcome/icon_pin.webp',
      'assets/images/welcome/icon_trophy.webp',
    ]) {
      precacheImage(AssetImage(a), context).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 700),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: 1.04, end: 1.0).animate(a), child: child),
      ),
      child: switch (_phase) {
        _Phase.opening => _Opening(key: const ValueKey('opening'), onDone: () => setState(() => _phase = _Phase.intro)),
        _Phase.intro => IntroPages(key: const ValueKey('intro'), onDone: () => setState(() => _phase = _Phase.welcome)),
        _Phase.welcome => const _Welcome(key: ValueKey('welcome')),
      },
    );
  }
}

// ───────────────────────── the opening

class _Opening extends StatefulWidget {
  const _Opening({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<_Opening> createState() => _OpeningState();
}

class _OpeningState extends State<_Opening> with SingleTickerProviderStateMixin {
  // 0–.38 the pitch lines draw in; .18–.6 the ball's run; .55–.72 the logo; .66–.82 the slogan; then on.
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600));
  var _done = false;

  @override
  void initState() {
    super.initState();
    _c.forward().whenComplete(_finish);
  }

  void _finish() {
    if (_done || !mounted) return;
    _done = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double _seg(double a, double b, [Curve curve = Curves.easeInOutCubic]) => curve.transform(((_c.value - a) / (b - a)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: GestureDetector(
        // A tap moves straight on.
        onTap: () {
          _c.stop();
          _finish();
        },
        child: Material(
          color: _night,
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final logo = _seg(.55, .72, Curves.easeOutBack);
              final words = _seg(.66, .82, Curves.easeOutCubic);
              final fade = 1 - _seg(.55, .7);
              return Stack(
                fit: StackFit.expand,
                children: [
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(center: Alignment(0, -.1), radius: 1.0, colors: [Color(0xFF123222), _night]),
                    ),
                  ),
                  CustomPaint(
                    painter: _PitchPainter(lines: _seg(0, .38), run: _seg(.18, .6), fade: fade, pulse: _seg(.5, .7, Curves.easeOut)),
                  ),
                  Center(
                    child: Opacity(
                      opacity: logo.clamp(0.0, 1.0),
                      child: Transform.scale(
                        scale: .6 + .4 * logo,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 96,
                              height: 96,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(26),
                                boxShadow: [BoxShadow(color: _lime.withValues(alpha: .45 * logo.clamp(0.0, 1.0)), blurRadius: 40)],
                              ),
                              child: ClipRRect(borderRadius: BorderRadius.circular(26), child: Image.asset('assets/images/icon.png')),
                            ),
                            const SizedBox(height: 18),
                            const Text(
                              'الملعب',
                              style: TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w900, height: 1.1),
                            ),
                            const SizedBox(height: 14),
                            Opacity(
                              opacity: words,
                              child: Transform.translate(
                                offset: Offset(0, 12 * (1 - words)),
                                child: Column(
                                  children: [
                                    Text(
                                      slogan.$1,
                                      style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 18, fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      slogan.$2,
                                      style: const TextStyle(color: _lime, fontSize: 18, fontWeight: FontWeight.w800),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The night pitch seen from above: its lines drawn in, then a ball's run curving across to the centre spot.
class _PitchPainter extends CustomPainter {
  _PitchPainter({required this.lines, required this.run, required this.fade, required this.pulse});

  final double lines, run, fade, pulse;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final faint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = _lime.withValues(alpha: .16 * fade + .05);
    // The pitch, a little smaller than the screen, its lines traced in order.
    final r = Rect.fromLTRB(w * .08, h * .1, w * .92, h * .9);
    final pitch = Path()
      ..addRect(r)
      ..moveTo(r.left, r.center.dy)
      ..lineTo(r.right, r.center.dy)
      ..addOval(Rect.fromCircle(center: r.center, radius: w * .17))
      ..addRect(Rect.fromLTRB(r.left + r.width * .22, r.top, r.right - r.width * .22, r.top + r.height * .14))
      ..addRect(Rect.fromLTRB(r.left + r.width * .22, r.bottom - r.height * .14, r.right - r.width * .22, r.bottom));
    for (final m in pitch.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * lines), faint);
    }
    // A faint grid, like a map under the pitch.
    final grid = Paint()..color = Colors.white.withValues(alpha: .025 * lines);
    for (var x = 0.0; x < w; x += 36) {
      canvas.drawRect(Rect.fromLTWH(x, 0, .8, h), grid);
    }
    for (var y = 0.0; y < h; y += 36) {
      canvas.drawRect(Rect.fromLTWH(0, y, w, .8), grid);
    }
    if (run <= 0) return;
    // The ball's run: from low on the wing, a curve to the centre spot.
    final path = Path()
      ..moveTo(w * .78, h * .82)
      ..cubicTo(w * .95, h * .62, w * .2, h * .66, w * .3, h * .5)
      ..cubicTo(w * .36, h * .4, w * .5, h * .46, w * .5, h * .5);
    final m = path.computeMetrics().first;
    final drawn = m.extractPath(0, m.length * run);
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 10
      ..color = _lime.withValues(alpha: .28 * fade)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3.2
      ..color = _lime.withValues(alpha: fade);
    canvas.drawPath(drawn, glow);
    canvas.drawPath(drawn, line);
    final tip = m.getTangentForOffset(m.length * run)!.position;
    // The ball at the head of the run, and rings spreading where it stops.
    canvas.drawCircle(tip, 9, Paint()..color = Colors.white.withValues(alpha: fade));
    canvas.drawCircle(
      tip,
      9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = _stadium.withValues(alpha: fade),
    );
    for (var i = 0; i < 2; i++) {
      final p = (pulse - i * .25).clamp(0.0, 1.0);
      if (p <= 0) continue;
      canvas.drawCircle(
        tip,
        12 + 70 * p,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = _lime.withValues(alpha: (1 - p) * .7),
      );
    }
  }

  @override
  bool shouldRepaint(_PitchPainter old) => old.lines != lines || old.run != run || old.fade != fade || old.pulse != pulse;
}

// ───────────────────────── the welcome

enum _Role { player, owner }

class _Welcome extends StatefulWidget {
  const _Welcome({super.key});

  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome> with SingleTickerProviderStateMixin {
  var _role = _Role.player;
  // The dotted path's dots crawl, and the player floats.
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat();

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  Future<void> _go(String to) async {
    await Welcome.markSeen();
    if (mounted) context.go(to);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pad = MediaQuery.paddingOf(context);
    final still = MediaQuery.of(context).disableAnimations;
    final features = switch (_role) {
      _Role.player => const [
        ('assets/images/welcome/icon_ball.webp', 'مباريات قريبة'),
        ('assets/images/welcome/icon_pin.webp', 'احجز ملعبك'),
        ('assets/images/welcome/icon_trophy.webp', 'بطولات'),
      ],
      _Role.owner => const [
        ('assets/images/welcome/icon_pin.webp', 'اعرض ملعبك'),
        ('assets/images/welcome/icon_ball.webp', 'استقبل الحجوزات'),
        ('assets/images/welcome/icon_trophy.webp', 'نظّم بطولة'),
      ],
    };
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: c.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: c.bg,
        body: Stack(
          children: [
            // A soft lime wash behind the player.
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: c.dark ? [const Color(0xFF13261A), c.bg] : [const Color(0xFFEAF7CF), c.bg],
                    stops: const [0, .62],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(22, pad.top + 14, 22, pad.bottom + 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.asset('assets/images/icon.png', width: 32, height: 32)),
                      const SizedBox(width: 8),
                      const T('الملعب', size: 21, weight: FontWeight.w900),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _Rise(
                            delay: 80,
                            child: Text(
                              slogan.$1,
                              style: TextStyle(color: c.ink, fontSize: 34, height: 1.15, fontWeight: FontWeight.w900),
                            ),
                          ),
                          _Rise(
                            delay: 200,
                            child: Text(
                              slogan.$2,
                              style: TextStyle(color: c.accentText, fontSize: 34, height: 1.2, fontWeight: FontWeight.w900),
                            ),
                          ),
                        ],
                      ),
                      // The dotted path from the slogan towards the player, its dots crawling, a dot at its end.
                      Positioned(
                        left: 0,
                        top: 4,
                        width: 110,
                        height: 92,
                        child: AnimatedBuilder(
                          animation: _loop,
                          builder: (_, _) => CustomPaint(
                            painter: _DottedPath(phase: still ? 0 : _loop.value, color: c.accentText),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: AnimatedBuilder(
                      animation: _loop,
                      builder: (_, child) {
                        final t = still ? .5 : math.sin(_loop.value * math.pi * 2) * .5 + .5;
                        return Transform.translate(offset: Offset(0, -6 * t), child: child);
                      },
                      child: _Rise(delay: 280, child: Image.asset('assets/images/welcome/player.webp', fit: BoxFit.contain)),
                    ),
                  ),
                  _RoleSwitch(value: _role, onChanged: (r) => setState(() => _role = r)),
                  const SizedBox(height: 14),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 380),
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(begin: const Offset(0, .15), end: Offset.zero).animate(a),
                        child: child,
                      ),
                    ),
                    child: Row(
                      key: ValueKey(_role),
                      children: [
                        for (final (img, label) in features)
                          Expanded(
                            child: Column(
                              children: [
                                SizedBox(height: 50, child: Image.asset(img, fit: BoxFit.contain)),
                                const SizedBox(height: 6),
                                T(label, size: 13, weight: FontWeight.w600, align: TextAlign.center),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  InkButton(label: 'أنشئ حسابًا', onTap: () => _go('/sign-up')),
                  TextButton(
                    onPressed: () => _go('/sign-in'),
                    child: Text.rich(
                      TextSpan(
                        style: TextStyle(fontFamily: Fonts.text, color: c.muted, fontSize: 15),
                        children: [
                          const TextSpan(text: 'عندك حساب؟ '),
                          TextSpan(
                            text: 'سجّل الدخول',
                            style: TextStyle(color: c.accentText, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// «ألعب» or «عندي ملعب»: a dark pill slides under the chosen one.
class _RoleSwitch extends StatelessWidget {
  const _RoleSwitch({required this.value, required this.onChanged});

  final _Role value;
  final ValueChanged<_Role> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fill = c.dark ? c.accent : c.stadium;
    final on = c.dark ? c.accentInk : Colors.white;
    Widget option(_Role r, IconData icon, String label) {
      final sel = value == r;
      return Expanded(
        child: Tap(
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(r);
          },
          label: label,
          child: SizedBox(
            height: 46,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 17, color: sel ? on : c.muted),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(color: sel ? on : c.muted, fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: ShapeDecoration(color: c.surface2, shape: const StadiumBorder()),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
            alignment: value == _Role.player ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
            child: FractionallySizedBox(
              widthFactor: .5,
              child: Container(
                height: 46,
                decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
              ),
            ),
          ),
          Row(children: [option(_Role.player, PhFill.soccerBall, 'ألعب'), option(_Role.owner, PhFill.mapPin, 'عندي ملعب')]),
        ],
      ),
    );
  }
}

/// A curved dotted line whose dots crawl along it, ending in a dot.
class _DottedPath extends CustomPainter {
  _DottedPath({required this.phase, required this.color});

  final double phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width * .95, size.height * .15)
      ..cubicTo(size.width * .6, size.height * .02, size.width * .2, size.height * .35, size.width * .12, size.height * .95);
    final m = path.computeMetrics().first;
    final dot = Paint()..color = color.withValues(alpha: .6);
    for (var d = phase * 9; d < m.length; d += 9) {
      canvas.drawCircle(m.getTangentForOffset(d)!.position, 1.6, dot);
    }
    final end = m.getTangentForOffset(m.length)!.position;
    canvas.drawCircle(end, 6, Paint()..color = color);
    canvas.drawCircle(
      end,
      10,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = color.withValues(alpha: .35),
    );
  }

  @override
  bool shouldRepaint(_DottedPath old) => old.phase != phase || old.color != color;
}

/// Rises into place, sharpening out of a blur, a little after the page appears.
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
    final a = CurvedAnimation(parent: _c, curve: const Cubic(.2, .9, .25, 1));
    return AnimatedBuilder(
      animation: a,
      builder: (_, child) {
        final v = a.value;
        Widget w = Transform.translate(offset: Offset(0, 24 * (1 - v)), child: child);
        if (v < .98) {
          w = ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 8 * (1 - v), sigmaY: 8 * (1 - v)),
            child: w,
          );
        }
        return Opacity(opacity: v.clamp(0, 1), child: w);
      },
      child: widget.child,
    );
  }
}
