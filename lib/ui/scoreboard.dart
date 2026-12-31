import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/models.dart';
import 'kit.dart';
import 'match_card.dart';
import 'icons.dart';
import 'layout.dart';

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

/// The home screen's hero: the member's next match, in a calm card of deep
/// pitch green: what and when, a countdown to kick-off in large figures, and
/// how full it is.
class Scoreboard extends StatefulWidget {
  const Scoreboard({super.key, required this.match, required this.faces, required this.kicker, this.onTap});

  final MatchCard match;
  final List<Face> faces;
  final String kicker;
  final VoidCallback? onTap;

  @override
  State<Scoreboard> createState() => _ScoreboardState();
}

class _ScoreboardState extends State<Scoreboard> {
  Timer? _timer;
  late Duration _left;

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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final m = widget.match;
    final started = _left == Duration.zero;
    final units = countdownUnits(_left);
    final left = m.openSpots;
    final full = m.seats > 0 ? (m.confirmedCount / m.seats).clamp(0.0, 1.0) : 0.0;
    final soft = Colors.white.withValues(alpha: 0.62);
    return Tap(
      onTap: widget.onTap,
      depth: 0.98,
      haptic: true,
      label: '${widget.kicker}: ${m.title}، ${formatDateTime(m.startsAt)}',
      child: Container(
        decoration: ShapeDecoration(
          shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(28)),
          gradient: const LinearGradient(
            begin: AlignmentDirectional.topEnd,
            end: AlignmentDirectional.bottomStart,
            colors: [Color(0xFF17452C), Color(0xFF0A1F14)],
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // One soft glow of lime in the corner: the only ornament.
            PositionedDirectional(
              top: -110,
              start: -70,
              child: IgnorePointer(
                child: Container(
                  width: 260,
                  height: 260,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: [c.accent.withValues(alpha: 0.2), c.accent.withValues(alpha: 0)]),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(999)),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(shape: BoxShape.circle, color: started ? c.danger : c.accent),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Whole(
                                    T(started ? 'بدأت المباراة' : widget.kicker, size: 12, weight: FontWeight.w700, color: Colors.white, maxLines: 1),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: c.accent),
                        child: Icon(PhBold.caretLeft, size: 17, color: c.accentInk),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  T(m.title, size: 24, weight: FontWeight.w800, color: Colors.white, maxLines: 2, height: 1.3),
                  const SizedBox(height: 4),
                  T([formatDateTime(m.startsAt), if (m.place.isNotEmpty) m.place].join(' · '), size: 14, color: soft, maxLines: 1),
                  if (!started) ...[
                    const SizedBox(height: 18),
                    Semantics(
                      label: 'باقي ${units.map((u) => '${u.v} ${u.l}').join(' و')}',
                      excludeSemantics: true,
                      child: Directionality(
                        // The clock reads as clocks do: hours, then minutes, then seconds.
                        textDirection: TextDirection.ltr,
                        child: SizedBox(
                          width: double.infinity,
                          child: Whole(
                            alignment: Alignment.centerLeft,
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (var i = 0; i < units.length; i++) ...[
                                  if (i > 0)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      child: Text(
                                        ':',
                                        style: TextStyle(
                                          fontFamily: Fonts.score,
                                          fontSize: 40,
                                          height: 1.1,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white.withValues(alpha: 0.28),
                                        ),
                                      ),
                                    ),
                                  _Unit(value: units[i].v, label: units[i].l, lime: i == units.length - 1),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Container(height: 1, color: Colors.white.withValues(alpha: 0.09)),
                  const SizedBox(height: 14),
                  LayoutBuilder(
                    builder: (context, box) {
                      final faces = Faces(faces: widget.faces, size: 30, ring: const Color(0xFF0F2E1D), matchId: m.id, count: m.confirmedCount);
                      final count = T('${m.confirmedCount} من ${m.seats} لاعبين', size: 13, weight: FontWeight.w700, color: Colors.white);
                      final bar = ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(value: full, minHeight: 4, backgroundColor: Colors.white.withValues(alpha: 0.12), color: c.accent),
                      );
                      final places = T(
                        left > 0 ? (left <= 2 ? 'آخر ${left == 1 ? 'مكان' : 'مكانين'}' : '$left أماكن متاحة') : 'مكتملة',
                        size: 12,
                        weight: FontWeight.w700,
                        color: left > 0 ? c.accent : soft,
                      );
                      // A narrow phone, or large text: the bar under the rest, as wide as the card.
                      if (box.maxWidth < 270 * textScaleOf(context)) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Ends(
                              start: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [faces, count]),
                              end: places,
                            ),
                            const SizedBox(height: 10),
                            bar,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          faces,
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [count, const SizedBox(height: 6), bar]),
                          ),
                          const SizedBox(width: 12),
                          places,
                        ],
                      );
                    },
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

/// One figure of the countdown, its name under it; each digit rolls in
/// from below when it changes.
class _Unit extends StatelessWidget {
  const _Unit({required this.value, required this.label, this.lime = false});

  final int value;
  final String label;
  final bool lime;

  @override
  Widget build(BuildContext context) {
    final text = value.toString().padLeft(2, '0');
    final color = lime ? context.colors.accent : Colors.white;
    return Column(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [for (var i = 0; i < text.length; i++) _Digit(key: ValueKey(i), d: text[i], color: color)],
        ),
        T(label, size: 11, weight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.55)),
      ],
    );
  }
}

class _Digit extends StatelessWidget {
  const _Digit({super.key, required this.d, this.color = Colors.white});

  final String d;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 24,
      height: 48,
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
              style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: 44, height: 1.1, color: color),
            ),
          ),
        ),
      ),
    );
  }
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
