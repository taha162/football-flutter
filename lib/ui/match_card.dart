import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/texts.dart';
import '../core/theme.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'bits.dart';
import 'icons.dart';
import 'kit.dart';
import 'layout.dart';

const night = [Color(0xFF06120B), Color(0xFF0B2415), Color(0xFF0F3A1F)];

/// Where it stands: places left (the last ones in amber), or the match's state.
({String text, Color color, int taken}) matchState(MatchCard m, Palette c) {
  final taken = m.confirmedCount.clamp(0, m.seats);
  final left = m.openSpots;
  final status = m.phase();
  final open = status == 'open' && left > 0;
  if (!open) return (text: hasText('matchStatus.$status') ? st('matchStatus.$status') : status, color: c.muted, taken: taken);
  if (left <= 2) return (text: 'آخر ${left == 1 ? 'مكان' : 'مكانين'}!', color: c.warning, taken: taken);
  return (text: '$left أماكن متاحة', color: c.accentText, taken: taken);
}

/// The first players' faces, overlapping. Too small to press one by one: a
/// tap names them, and each name opens that person's page.
class Faces extends StatelessWidget {
  const Faces({super.key, required this.faces, this.size = 26, required this.ring, this.matchId, this.count = 0});

  final List<Face> faces;
  final double size;
  final Color ring;

  /// Their match, whose page lists everyone when there are more than these.
  final String? matchId;
  final int count;

  void _open(BuildContext context) {
    final named = faces.where((f) => f.name.isNotEmpty).toList();
    final router = GoRouter.of(context);
    if (named.length == 1 && count <= 1) {
      router.push('/player/${named.single.id}');
      return;
    }
    void go(BuildContext sheet, String route) {
      Navigator.of(sheet).pop();
      router.push(route);
    }

    showSheet<void>(
      context,
      title: st('match.facesTitle'),
      builder: (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final f in named)
            Tap(
              onTap: () => go(sheet, '/player/${f.id}'),
              depth: 0.99,
              label: 'صفحة ${f.name}',
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Row(
                  children: [
                    Avatar(name: f.name, url: publicUrl('avatars', f.avatarPath), size: 44),
                    const SizedBox(width: 12),
                    Expanded(child: T(f.name, size: 16, weight: FontWeight.w600, maxLines: 1)),
                    Icon(PhRegular.caretLeft, size: 16, color: sheet.colors.faint),
                  ],
                ),
              ),
            ),
          if (matchId != null && count > named.length)
            SheetOption(icon: PhFill.usersThree, label: st('match.facesAll'), onTap: () => go(sheet, '/match/$matchId')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (faces.isEmpty) return const SizedBox.shrink();
    final stack = _stack();
    if (!faces.any((f) => f.name.isNotEmpty)) return stack;
    return Tap(onTap: () => _open(context), depth: 0.94, label: st('match.facesTitle'), child: stack);
  }

  Widget _stack() {
    final shown = faces.take(5).toList();
    final step = size * 2 / 3;
    return SizedBox(
      width: step * (shown.length - 1) + size + 4,
      height: size + 4,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            PositionedDirectional(
              start: i * step,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: ring, width: 2),
                ),
                child: Avatar(name: shown[i].name, url: publicUrl('avatars', shown[i].avatarPath), size: size),
              ),
            ),
        ],
      ),
    );
  }
}

/// How full, as a bar that fills toward the last places.
class FillBar extends StatelessWidget {
  const FillBar({super.key, required this.taken, required this.seats, required this.color});

  final int taken, seats;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(value: seats == 0 ? 0 : taken / seats, minHeight: 6, color: color, backgroundColor: context.colors.surface3),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {required this.bg, required this.fg});

  final String text;
  final Color bg, fg;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: T(text, size: 12, weight: FontWeight.w600, color: fg, maxLines: 1),
        ),
      ],
    ),
  );
}

/// A match as a ticket: the date stub on the side (the day large, the time
/// under it), a perforated tear line, then where, who is coming, how full,
/// and the price.
class MatchTicketCard extends StatelessWidget {
  const MatchTicketCard({super.key, required this.match, this.faces = const [], this.onTap, this.tag});

  final MatchCard match;
  final List<Face> faces;
  final VoidCallback? onTap;

  /// A word about the member's place in it (organiser, player), shown in
  /// the title row so it never sits on top of anything.
  final Widget? tag;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final d = dateParts(match.startsAt);
    final s = matchState(match, c);
    return Tap(
      onTap: onTap,
      depth: 0.975,
      label: '${match.title}، ${d.weekday} ${d.time}، ${s.text}',
      child: Container(
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The stub.
              Container(
                width: 88,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF0F3A1F), Color(0xFF06120B)]),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    T(d.weekday, size: 12, weight: FontWeight.w600, color: Colors.white70),
                    Text(
                      d.day,
                      style: TextStyle(
                        fontFamily: Fonts.score,
                        fontFeatures: Fonts.tabular,
                        fontWeight: FontWeight.w700,
                        color: c.accent,
                        fontSize: 44,
                        height: 1.1,
                      ),
                    ),
                    T(d.month, size: 12, weight: FontWeight.w600, color: Colors.white),
                    const SizedBox(height: 6),
                    _Pill(d.time, bg: const Color(0x29BFF53B), fg: c.accent),
                  ],
                ),
              ),
              // The tear line.
              CustomPaint(size: const Size(1.5, double.infinity), painter: _TearLine(c.lineStrong, c.bg)),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (tag == null)
                        T(match.title, size: 16, weight: FontWeight.w700, maxLines: 2)
                      else
                        Ends(
                          start: T(match.title, size: 16, weight: FontWeight.w700, maxLines: 2),
                          end: tag!,
                        ),
                      if (match.place.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            children: [
                              Icon(PhFill.mapPin, size: 14, color: c.faint),
                              const SizedBox(width: 4),
                              Expanded(child: T(match.place, muted: true, size: 13, maxLines: 1)),
                            ],
                          ),
                        ),
                      const SizedBox(height: 8),
                      FillBar(taken: s.taken, seats: match.seats, color: s.color),
                      const SizedBox(height: 8),
                      // On a narrow phone the places left, then the price, go under the faces.
                      Ends(
                        start: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (faces.isNotEmpty) Faces(faces: faces, size: 24, ring: c.surface, matchId: match.id, count: match.confirmedCount),
                            T(s.text, size: 13, weight: FontWeight.w700, color: s.color, maxLines: 1),
                          ],
                        ),
                        end: T(match.pricePerPlayer > 0 ? formatPrice(match.pricePerPlayer, match.currency) : 'مجانية', size: 13, weight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A dotted line with a notch cut at each end, like a ticket's perforation.
class _TearLine extends CustomPainter {
  _TearLine(this.line, this.bg);

  final Color line, bg;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final dash = Paint()
      ..color = line
      ..strokeWidth = 1.5;
    for (var y = 14.0; y < size.height - 14; y += 7) {
      canvas.drawLine(Offset(x, y), Offset(x, (y + 4).clamp(0, size.height - 14)), dash);
    }
    final notch = Paint()..color = bg;
    canvas.drawCircle(Offset(x, 0), 9, notch);
    canvas.drawCircle(Offset(x, size.height), 9, notch);
  }

  @override
  bool shouldRepaint(_TearLine old) => old.line != line || old.bg != bg;
}

/// A smaller, upright ticket for a row that scrolls sideways (the member's own matches).
class MatchTicketSmall extends StatelessWidget {
  const MatchTicketSmall({super.key, required this.match, this.faces = const [], this.onTap});

  final MatchCard match;
  final List<Face> faces;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final d = dateParts(match.startsAt);
    final s = matchState(match, c);
    return Tap(
      onTap: onTap,
      label: '${match.title}، ${d.weekday} ${d.time}',
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: c.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F3A1F), Color(0xFF06120B)])),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    d.day,
                    style: TextStyle(
                      fontFamily: Fonts.score,
                      fontFeatures: Fonts.tabular,
                      fontWeight: FontWeight.w700,
                      color: c.accent,
                      fontSize: 40,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T('${d.weekday} · ${d.month}', size: 13, weight: FontWeight.w600, color: Colors.white),
                        T(d.time, size: 13, weight: FontWeight.w700, color: c.accent),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  T(match.title, size: 16, weight: FontWeight.w700, maxLines: 2),
                  if (match.place.isNotEmpty) T(match.place, muted: true, size: 13, maxLines: 1),
                  const SizedBox(height: 8),
                  FillBar(taken: s.taken, seats: match.seats, color: s.color),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Faces(faces: faces, size: 22, ring: c.surface, matchId: match.id, count: match.confirmedCount),
                      const SizedBox(width: 8),
                      T('${s.taken} من ${match.seats}', size: 12, weight: FontWeight.w600, muted: true),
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
