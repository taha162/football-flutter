// What the app does, in three pages between the opening and the welcome:
// find a game near you, book a pitch, build a team. Each picture floats over
// a lime glow inside a dotted ring that turns slowly; swiping moves the
// picture faster than the words (depth), the dots stretch to the page, and the
// button's ring fills, then opens out into «يلا نبدأ» on the last page.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

class IntroPages extends StatefulWidget {
  const IntroPages({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<IntroPages> createState() => _IntroPagesState();
}

const _pages = [
  ('assets/images/welcome/intro_near.webp', 'لاقي مباراة قريبة منك', 'شوف المباريات اللي تدوّر لاعبين بمنطقتك، وانضم بضغطة وحدة.'),
  ('assets/images/welcome/intro_book.webp', 'احجز ملعبك بدقيقة', 'اختار اليوم والساعة، ادفع العربون من التطبيق، وموعدك محجوز.'),
  ('assets/images/welcome/intro_team.webp', 'سوّي فريقك وتحدّى', 'جمّع ربعك، نسّقوا بالدردشة، وشاركوا بالبطولات.'),
];

class _IntroPagesState extends State<IntroPages> with SingleTickerProviderStateMixin {
  final _pager = PageController();
  // The ring around each picture turns, and the picture floats.
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();
  double _page = 0;

  @override
  void initState() {
    super.initState();
    _pager.addListener(() => setState(() => _page = _pager.page ?? 0));
  }

  @override
  void dispose() {
    _pager.dispose();
    _loop.dispose();
    super.dispose();
  }

  bool get _last => _page.round() == _pages.length - 1;

  void _next() {
    if (_last) return widget.onDone();
    HapticFeedback.selectionClick();
    _pager.nextPage(duration: const Duration(milliseconds: 520), curve: Curves.easeInOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pad = MediaQuery.paddingOf(context);
    final still = MediaQuery.of(context).disableAnimations;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: c.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: c.bg,
        body: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: c.dark ? [const Color(0xFF13261A), c.bg] : [const Color(0xFFEAF7CF), c.bg],
                    stops: const [0, .7],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(top: pad.top + 10, bottom: pad.bottom + 16),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('assets/images/icon.png', width: 28, height: 28)),
                        const SizedBox(width: 8),
                        const T('الملعب', size: 18, weight: FontWeight.w900),
                        const Spacer(),
                        AnimatedOpacity(
                          opacity: _last ? 0 : 1,
                          duration: const Duration(milliseconds: 250),
                          child: TextButton(
                            onPressed: _last ? null : widget.onDone,
                            child: T('تخطَّ', weight: FontWeight.w700, color: c.muted),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PageView.builder(
                      controller: _pager,
                      itemCount: _pages.length,
                      itemBuilder: (context, i) {
                        // How far this page is from the middle: -1 … 1.
                        final d = (i - _page).clamp(-1.0, 1.0);
                        final (art, title, body) = _pages[i];
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 26),
                          child: Column(
                            children: [
                              Expanded(
                                child: Transform.translate(
                                  // The picture travels further than the words: depth.
                                  offset: Offset(d * 120, 0),
                                  child: Transform.scale(
                                    scale: 1 - d.abs() * .18,
                                    child: Opacity(
                                      opacity: (1 - d.abs() * 1.2).clamp(0.0, 1.0),
                                      child: _Halo(art: art, loop: _loop, still: still),
                                    ),
                                  ),
                                ),
                              ),
                              Transform.translate(
                                offset: Offset(d * 40, 0),
                                child: Opacity(
                                  opacity: (1 - d.abs() * 1.6).clamp(0.0, 1.0),
                                  child: Column(
                                    children: [
                                      T(title, size: 30, weight: FontWeight.w900, align: TextAlign.center),
                                      const SizedBox(height: 10),
                                      T(body, muted: true, size: 16, align: TextAlign.center),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 26),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: Row(
                      children: [
                        _Dots(count: _pages.length, page: _page, color: c.accentText, track: c.surface3),
                        const Spacer(),
                        _Go(progress: (_page + 1) / _pages.length, last: _last, onTap: _next),
                      ],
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

/// The picture over a soft lime glow, inside a dotted ring that turns slowly; it floats.
class _Halo extends StatelessWidget {
  const _Halo({required this.art, required this.loop, required this.still});

  final String art;
  final AnimationController loop;
  final bool still;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return LayoutBuilder(
      builder: (context, box) {
        final size = math.min(box.maxWidth, box.maxHeight) * .92;
        return Center(
          child: SizedBox.square(
            dimension: size,
            child: AnimatedBuilder(
              animation: loop,
              builder: (_, child) {
                final t = still ? 0.0 : loop.value;
                final float = still ? 0.0 : math.sin(t * math.pi * 6) * 7;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: size * .82,
                      height: size * .82,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            c.accent.withValues(alpha: c.dark ? .22 : .5),
                            c.accent.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                    Transform.rotate(
                      angle: t * math.pi * 2,
                      child: CustomPaint(size: Size.square(size * .9), painter: _Ring(c.accentText)),
                    ),
                    Transform.translate(offset: Offset(0, -float), child: child),
                  ],
                );
              },
              child: Image.asset(art, width: size * .86, height: size * .86, fit: BoxFit.contain, gaplessPlayback: true),
            ),
          ),
        );
      },
    );
  }
}

/// A dotted circle with three brighter dots on it, like players around the centre circle.
class _Ring extends CustomPainter {
  _Ring(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero);
    final r = size.width / 2;
    final dot = Paint()..color = color.withValues(alpha: .35);
    for (var a = 0.0; a < math.pi * 2; a += math.pi / 40) {
      canvas.drawCircle(o + Offset(math.cos(a), math.sin(a)) * r, 1.5, dot);
    }
    final big = Paint()..color = color;
    for (final a in const [.4, 2.5, 4.4]) {
      canvas.drawCircle(o + Offset(math.cos(a), math.sin(a)) * r, 5, big);
      canvas.drawCircle(
        o + Offset(math.cos(a), math.sin(a)) * r,
        9,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = color.withValues(alpha: .3),
      );
    }
  }

  @override
  bool shouldRepaint(_Ring old) => old.color != color;
}

/// One dot per page; the current one stretches into a bar as the page comes in.
class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.page, required this.color, required this.track});

  final int count;
  final double page;
  final Color color;
  final Color track;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          Builder(
            builder: (_) {
              final near = (1 - (page - i).abs()).clamp(0.0, 1.0);
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: 8 + 20 * near,
                height: 8,
                decoration: ShapeDecoration(color: Color.lerp(track, color, near), shape: const StadiumBorder()),
              );
            },
          ),
      ],
    );
  }
}

/// The dark disc with an arrow and a ring that fills page by page; on the last page it opens out into «يلا نبدأ».
class _Go extends StatelessWidget {
  const _Go({required this.progress, required this.last, required this.onTap});

  final double progress;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fill = c.dark ? c.accent : c.stadium;
    final ink = c.dark ? c.accentInk : Colors.white;
    return Tap(
      onTap: onTap,
      haptic: true,
      label: last ? 'يلا نبدأ' : 'التالي',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        width: last ? 170 : 66,
        height: 66,
        decoration: ShapeDecoration(
          color: fill,
          shape: const StadiumBorder(),
          shadows: [BoxShadow(color: fill.withValues(alpha: .3), blurRadius: 22, offset: const Offset(0, 8))],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (!last)
              Padding(
                padding: const EdgeInsets.all(5),
                child: CustomPaint(size: const Size.square(56), painter: _Progress(progress, c.accent, ink)),
              ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: last
                  ? FittedBox(
                      key: const ValueKey('go'),
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'يلا نبدأ',
                            style: TextStyle(color: ink, fontSize: 16.5, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(width: 8),
                          Icon(PhBold.arrowLeft, color: ink, size: 18),
                        ],
                      ),
                    )
                  : Icon(PhBold.arrowLeft, key: const ValueKey('next'), color: ink, size: 22),
            ),
          ],
        ),
      ),
    );
  }
}

class _Progress extends CustomPainter {
  _Progress(this.v, this.color, this.track);

  final double v;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(1.5);
    canvas.drawArc(
      r,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = track.withValues(alpha: .18),
    );
    canvas.drawArc(
      r,
      -math.pi / 2,
      -math.pi * 2 * v.clamp(0.0, 1.0),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Progress old) => old.v != v || old.color != color;
}
