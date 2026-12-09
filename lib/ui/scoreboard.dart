import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/models.dart';
import 'kit.dart';
import 'match_card.dart';
import 'icons.dart';

/// Days, hours, minutes (or, in the last day, hours, minutes, seconds) until kick-off.
List<({int v, String l})> countdownUnits(Duration left) {
  final s = left.inSeconds.clamp(0, 1 << 31);
  final days = s ~/ 86400, hours = (s % 86400) ~/ 3600, minutes = (s % 3600) ~/ 60, seconds = s % 60;
  if (days > 0) {
    return [
      (
        v: days,
        l: days == 1
            ? 'يوم'
            : days == 2
            ? 'يومان'
            : days <= 10
            ? 'أيام'
            : 'يوماً',
      ),
      (v: hours, l: 'ساعة'),
      (v: minutes, l: 'دقيقة'),
    ];
  }
  return [(v: hours, l: 'ساعة'), (v: minutes, l: 'دقيقة'), (v: seconds, l: 'ثانية')];
}

/// The home screen's hero: the member's next match on a pitch at night, under
/// floodlights, with a scoreboard counting down to kick-off, who is coming,
/// and the places left.
class Scoreboard extends StatefulWidget {
  const Scoreboard({super.key, required this.match, required this.faces, required this.kicker, this.onTap});

  final MatchCard match;
  final List<Face> faces;
  final String kicker;
  final VoidCallback? onTap;

  @override
  State<Scoreboard> createState() => _ScoreboardState();
}

class _ScoreboardState extends State<Scoreboard> with SingleTickerProviderStateMixin {
  Timer? _timer;
  late Duration _left;
  late final AnimationController _lights = AnimationController(vsync: this, duration: const Duration(milliseconds: 5600))..repeat();

  @override
  void initState() {
    super.initState();
    _tick();
  }

  void _tick() {
    _left = DateTime.parse(widget.match.startsAt).difference(DateTime.now());
    if (_left.isNegative) _left = Duration.zero;
    // Seconds tick only in the last day; before that, twice a minute is enough.
    _timer?.cancel();
    _timer = Timer(Duration(seconds: _left.inHours < 24 ? 1 : 30), () {
      if (mounted) setState(_tick);
    });
  }

  @override
  void didUpdateWidget(Scoreboard old) {
    super.didUpdateWidget(old);
    if (old.match.startsAt != widget.match.startsAt) _tick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lights.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final m = widget.match;
    final started = _left == Duration.zero;
    final units = countdownUnits(_left);
    final left = m.openSpots;
    final reduce = MediaQuery.of(context).disableAnimations;
    return Tap(
      onTap: widget.onTap,
      depth: 0.98,
      haptic: true,
      label: '${widget.kicker}: ${m.title}، ${formatDateTime(m.startsAt)}',
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          gradient: const LinearGradient(begin: Alignment(-0.6, -1), end: Alignment(0.6, 1), colors: night),
          boxShadow: [BoxShadow(color: const Color(0xFF0B2415).withValues(alpha: 0.35), blurRadius: 24, offset: const Offset(0, 14))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            const Positioned.fill(child: CustomPaint(painter: _PitchLines())),
            if (!reduce) Positioned.fill(child: _Floodlights(animation: _lights)),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: started ? c.danger : c.accent),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: T(started ? 'بدأت المباراة' : widget.kicker, size: 13, weight: FontWeight.w700, color: c.accent),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                        decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(999)),
                        child: T(formatLabel(m.format), size: 12, weight: FontWeight.w700, color: Colors.white),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  T(m.title, size: 26, weight: FontWeight.w700, color: Colors.white, maxLines: 2, height: 1.45),
                  Row(
                    children: [
                      const Icon(PhRegular.calendar, size: 15, color: Colors.white70),
                      const SizedBox(width: 6),
                      T(formatDateTime(m.startsAt), weight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.8)),
                    ],
                  ),
                  if (m.place.isNotEmpty)
                    Row(
                      children: [
                        const Icon(PhRegular.mapPin, size: 15, color: Colors.white70),
                        const SizedBox(width: 6),
                        Expanded(child: T(m.place, color: Colors.white.withValues(alpha: 0.75), maxLines: 1)),
                      ],
                    ),
                  if (!started) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      label: 'باقي ${units.map((u) => '${u.v} ${u.l}').join(' و')}',
                      excludeSemantics: true,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [for (var i = 0; i < units.length; i++) _Unit(value: units[i].v, label: units[i].l, lime: i == units.length - 1)],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Faces(faces: widget.faces, size: 32, ring: const Color(0xFF0B2415)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: T(
                          '${m.confirmedCount} من ${m.seats} لاعباً${left > 0 ? ' · ${left <= 2 ? 'آخر ${left == 1 ? 'مكان' : 'مكانين'}' : '$left أماكن متاحة'}' : ' · مكتملة'}',
                          size: 13,
                          weight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.85),
                        ),
                      ),
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: c.accent),
                        child: Icon(PhBold.caretLeft, size: 18, color: c.accentInk),
                      ),
                    ],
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

/// One number on the board; each digit rolls in from below when it changes.
class _Unit extends StatelessWidget {
  const _Unit({required this.value, required this.label, this.lime = false});

  final int value;
  final String label;
  final bool lime;

  @override
  Widget build(BuildContext context) {
    final text = value.toString().padLeft(2, '0');
    return Column(
      children: [
        Directionality(
          textDirection: TextDirection.ltr,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: lime ? const Color(0x29BFF53B) : Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: lime ? const Color(0x59B8F23F) : Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [for (var i = 0; i < text.length; i++) _Digit(key: ValueKey(i), d: text[i])],
            ),
          ),
        ),
        const SizedBox(height: 2),
        T(label, size: 11, weight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.6)),
      ],
    );
  }
}

class _Digit extends StatelessWidget {
  const _Digit({super.key, required this.d});

  final String d;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 56,
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 320),
          transitionBuilder: (child, anim) {
            final incoming = child.key == ValueKey(d);
            final slide = Tween(begin: Offset(0, incoming ? 0.6 : -0.6), end: Offset.zero).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic));
            return FadeTransition(
              opacity: anim,
              child: SlideTransition(position: slide, child: child),
            );
          },
          child: Center(
            key: ValueKey(d),
            child: Text(
              d,
              style: const TextStyle(
                fontFamily: Fonts.score,
                fontFamilyFallback: [Fonts.text],
                fontWeight: FontWeight.w700,
                fontSize: 52,
                height: 1.1,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The pitch's lines, faint, under everything.
class _PitchLines extends CustomPainter {
  const _PitchLines();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.09)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(14, 14, size.width - 14, size.height - 14), const Radius.circular(6)), p);
    canvas.drawLine(Offset(14, size.height / 2), Offset(size.width - 14, size.height / 2), p);
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), 60, p);
  }

  @override
  bool shouldRepaint(_PitchLines old) => false;
}

/// Two floodlight beams that breathe, and a band of light crossing the pitch.
class _Floodlights extends AnimatedWidget {
  const _Floodlights({required Animation<double> animation}) : super(listenable: animation);

  @override
  Widget build(BuildContext context) {
    final t = (listenable as Animation<double>).value;
    return IgnorePointer(child: CustomPaint(painter: _LightPainter(t)));
  }
}

class _LightPainter extends CustomPainter {
  _LightPainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    // Breathing: 0.45 → 0.95 and back, twice per cycle.
    final glow = 0.7 + 0.25 * math.sin(t * math.pi * 4);
    for (final side in [-1.0, 1.0]) {
      final lamp = Offset(side < 0 ? 27 : size.width - 27, 15);
      canvas.save();
      canvas.translate(lamp.dx, lamp.dy);
      canvas.rotate(side * -0.56);
      final beam = Rect.fromLTWH(-35, -10, 70, 300);
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFFEBFFC8).withValues(alpha: 0.4 * glow),
            const Color(0xFFEBFFC8).withValues(alpha: 0.07 * glow),
            const Color(0x00EBFFC8),
          ],
          stops: const [0, 0.5, 1],
        ).createShader(beam);
      canvas.drawRRect(RRect.fromRectAndCorners(beam, topLeft: const Radius.circular(35), topRight: const Radius.circular(35)), paint);
      canvas.restore();
      canvas.drawCircle(
        lamp,
        9,
        Paint()
          ..color = const Color(0xFFF4FFD9).withValues(alpha: 0.6)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
      canvas.drawCircle(lamp, 5, Paint()..color = const Color(0xFFF4FFD9));
    }
    // The band: crosses in the first 70% of the cycle, then rests.
    final p = (t / 0.7).clamp(0.0, 1.0);
    if (p < 1) {
      final x = -260 + p * 760;
      final band = Rect.fromLTWH(x, -40, 70, size.height + 80);
      canvas.save();
      canvas.translate(band.center.dx, band.center.dy);
      canvas.rotate(0.314);
      canvas.translate(-band.center.dx, -band.center.dy);
      canvas.drawRect(
        band,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Colors.white.withValues(alpha: 0),
              Colors.white.withValues(alpha: 0.14 * (1 - (p - 0.5).abs() * 2)),
              Colors.white.withValues(alpha: 0),
            ],
          ).createShader(band),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_LightPainter old) => old.t != t;
}

/// No match yet: an empty pitch that asks for one.
class EmptyBoard extends StatelessWidget {
  const EmptyBoard({super.key, this.onCreate});

  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF06120B), Color(0xFF0F3A1F)]),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(PhFill.soccerBall, size: 44, color: c.accent),
          const SizedBox(height: 10),
          const T('الملعب ينتظرك', size: 24, weight: FontWeight.w700, color: Colors.white),
          const SizedBox(height: 6),
          T('لا مباريات قادمة لك بعد. ابدأ واحدة وادعُ أصدقاءك، أو انضم إلى مباراة قريبة.', color: Colors.white.withValues(alpha: 0.75)),
          if (onCreate != null) ...[
            const SizedBox(height: 14),
            Tap(
              onTap: onCreate,
              haptic: true,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
                child: T('تصفّح المباريات', weight: FontWeight.w700, color: c.accentInk),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
