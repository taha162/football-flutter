// The first time the app opens (before sign-in, once per phone), behind the
// opening (lib/features/opening): the pages about the app, then the welcome:
// the slogan, the player, what the app does for a player or for a venue owner,
// and «أنشئ حسابًا» or sign in.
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

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

/// In order: what the app does, then the welcome.
enum _Phase { intro, welcome }

class _WelcomeScreenState extends State<WelcomeScreen> {
  var _phase = _Phase.intro;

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
        _Phase.intro => IntroPages(key: const ValueKey('intro'), onDone: () => setState(() => _phase = _Phase.welcome)),
        _Phase.welcome => const _Welcome(key: ValueKey('welcome')),
      },
    );
  }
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
