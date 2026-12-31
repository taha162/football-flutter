import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/share.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../data/venues.dart';
import '../../ui/bits.dart';
import '../../ui/fading_header.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/match_card.dart';
import '../../core/live.dart';

final venuePageProvider = FutureProvider.autoDispose.family<VenuePage?, String>((ref, id) {
  final me = ref.watch(authProvider.select((a) => a.userId));
  return loadVenuePage(id, me);
});

/// "★ 4.5 (12)": the average to one decimal, the count of published reviews.
String ratingLabel(num average, int count) {
  final a = (average * 10).round() / 10;
  return '★ ${a == a.roundToDouble() ? a.toInt() : a} ($count)';
}

/// The venue's live topic for as long as its page is open: a change reads
/// the page again, the old one staying on screen until the new one is in.
final _venueLive = Provider.autoDispose.family<void, String>((ref, id) {
  final topic = LiveTopic('venue:$id', () => ref.invalidate(venuePageProvider(id)));
  ref.onDispose(topic.dispose);
});

/// A pricing rule as one line: "خميس، جمعة 4:00 م–12:00 ص: 30,000 د.ع".
String ruleLine(PricingRule r, String currency) =>
    '${r.weekdays.where((d) => d >= 0 && d < 7).map((d) => weekdayShort[d]).join('، ')} ${clockTime(r.start)}–${clockTime(r.end)}: ${formatPrice(r.price, currency)}';

/// A venue (the site's /venues/[id]): its photos large at the top, what it
/// offers and for how much, the matches coming up there, its hours, its
/// rules for bookings and what players said about it.
class VenueScreen extends ConsumerWidget {
  const VenueScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final async = ref.watch(venuePageProvider(id));
    final page = async.value;
    Future<void> reload() => ref.refresh(venuePageProvider(id).future);
    // Courts, prices, hours, pictures, bookings: the page reads again (kept on screen meanwhile).
    ref.watch(_venueLive(id));

    Widget body;
    if (page == null && async.isLoading) {
      body = ListView(
        padding: EdgeInsets.zero,
        children: const [
          Skeleton(height: 330, radius: 0),
          Padding(
            padding: EdgeInsets.all(20),
            child: Column(children: [Skeleton(height: 80, radius: 22), SizedBox(height: 14), Skeleton(height: 160, radius: 22)]),
          ),
        ],
      );
    } else if (async.hasError && page == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Notice(errorText(dbCode(async.error!))),
              TextButton(
                onPressed: reload,
                child: T('أعد المحاولة', color: c.accentText, weight: FontWeight.w700),
              ),
            ],
          ),
        ),
      );
    } else if (page == null) {
      body = const EmptyState(icon: PhFill.court, title: 'لم نجد هذا الملعب');
    } else {
      body = _Page(page: page, onRefresh: reload);
    }

    return FadingHeaderScaffold(
      darkTop: page != null,
      title: page?.venue.name,
      actionsFor: (onDark) => [
        if (page != null)
          Builder(
            builder: (context) => GlassIconButton(
              onDark: onDark,
              icon: PhBold.export,
              label: 'مشاركة',
              size: GlassBack.size,
              onTap: () => shareLink(context, path: '/venues/${page.venue.id}', title: page.venue.name),
            ),
          ),
      ],
      body: body,
      bottom: page != null && page.bookable ? _BookBar(page: page) : null,
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.page, required this.onRefresh});

  final VenuePage page;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final v = page.venue;
    final fields = v.activeFields;
    final today = baghdadWeekday();
    final lat = v.lat, lng = v.lng;

    final sections = <Widget>[
      if (v.hidden) Notice('${st('venuePage.hidden')}: ${v.hiddenReason ?? ''}', tone: Tone.info),
      Rise(
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            page.bookable ? Tag(st('venues.bookable')) : Tag(st('venues.notBookableYet')),
            if (v.verification != 'verified') Tag(st('venuePage.verification.${v.verification}')),
            if (page.ratingAverage != null) Tag(ratingLabel(page.ratingAverage!, page.ratingCount)),
            if (v.minPrice != null) Tag(st('venues.fromPrice', {'price': formatPrice(v.minPrice!, v.currency)})),
          ],
        ),
      ),
      if ((lat != null && lng != null) || page.staff)
        FilledRows(
          children: [
            if (lat != null && lng != null)
              WideButton(
                icon: PhFill.mapPin,
                label: 'الموقع على الخريطة',
                onTap: () => openInMaps(context, lat, lng, name: v.name),
              ),
            if (page.staff) WideButton(icon: PhFill.gear, label: st('venuePage.manage'), onTap: () => context.push('/manage/venue/${v.id}')),
          ],
        ),
      if ((v.description ?? '').trim().isNotEmpty) T(v.description!.trim(), muted: true, size: 15),

      Section(
        title: fields.length > 1 ? st('venuePage.fields') : st('venuePage.court'),
        index: 1,
        children: [
          if (fields.isEmpty) T(st('venuePage.noFields'), muted: true),
          for (final f in fields)
            Panel(
              children: [
                if (fields.length > 1) T(f.name, size: 16, weight: FontWeight.w700),
                // The price at the start of the line, where Arabic reading begins.
                Row(
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          st('venuePage.perHour', {'price': formatPrice(f.price, v.currency)}),
                          style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: 22, color: c.ink),
                        ),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (f.surface != null && hasText('venuePage.surface.${f.surface}')) Tag(st('venuePage.surface.${f.surface}')),
                    for (final x in f.formats) Tag(formatLabel(x)),
                    if (f.covered) Tag(st('venuePage.covered')),
                    if (f.lights) Tag(st('venuePage.lights')),
                  ],
                ),
                for (final r in f.rules) T(ruleLine(r, v.currency), muted: true, size: 13),
              ],
            ),
        ],
      ),

      Section(
        title: st('venuePage.upcomingMatches'),
        index: 2,
        children: [
          if (page.matches.isEmpty) T(st('venuePage.noMatches'), muted: true),
          for (final m in page.matches) MatchTicketCard(match: m, faces: page.faces[m.id] ?? const [], onTap: () => context.push('/match/${m.id}')),
        ],
      ),

      Section(
        title: st('venuePage.hours'),
        index: 3,
        children: [
          Panel(
            padding: EdgeInsets.zero,
            gap: 0,
            children: [
              if (v.hours.isEmpty) Padding(padding: const EdgeInsets.all(16), child: T(st('venues.hoursUnknown'), muted: true)),
              for (var i = 0; i < v.hours.length; i++)
                _HoursRow(
                  day: v.hours[i].weekday,
                  opens: v.hours[i].opens,
                  closes: v.hours[i].closes,
                  today: v.hours[i].weekday == today,
                  first: i == 0,
                  last: i == v.hours.length - 1,
                ),
            ],
          ),
        ],
      ),

      if (v.facilities.isNotEmpty)
        Section(
          title: st('venuePage.facilities'),
          index: 4,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final f in v.facilities)
                  if (hasText('venuePage.facility.$f'))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: c.line),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(PhBold.check, size: 14, color: c.accentText),
                          const SizedBox(width: 6),
                          Flexible(child: T(st('venuePage.facility.$f'), size: 13, weight: FontWeight.w600)),
                        ],
                      ),
                    ),
              ],
            ),
          ],
        ),

      if (page.bookable)
        Section(
          title: st('venuePage.policies'),
          index: 5,
          children: [
            Panel(
              children: [
                if (page.depositOn)
                  T(st('venuePage.depositPolicy', {'amount': formatPrice(page.depositAmount, v.currency), 'minutes': page.depositHoldMinutes}), muted: true),
                T(st(page.depositOn ? 'venuePage.cancellationDeadlineDeposit' : 'venuePage.cancellationDeadline', {'hours': v.cancellationHours}), muted: true),
                if ((v.cancellationPolicy ?? '').trim().isNotEmpty) T(v.cancellationPolicy!.trim(), muted: true),
                if (!page.depositOn) T(v.autoConfirm ? st('venuePage.autoConfirm') : st('venuePage.manualConfirm'), muted: true),
              ],
            ),
          ],
        ),

      Section(
        title: st('venuePage.reviews', {'count': page.ratingCount}),
        index: 6,
        children: [
          if (page.reviews.isEmpty) T(st('venuePage.noReviews'), muted: true),
          for (final r in page.reviews)
            Panel(
              gap: 4,
              children: [
                Ends(
                  start: Semantics(
                    label: st('venuePage.stars', {'count': r.stars}),
                    child: ExcludeSemantics(child: T('★' * r.stars.clamp(0, 5), color: const Color(0xFFF5B301))),
                  ),
                  end: T(formatDay(r.createdAt), size: 12, color: c.faint),
                ),
                if ((r.comment ?? '').trim().isNotEmpty) T(r.comment!.trim()),
              ],
            ),
        ],
      ),
    ];

    return RefreshIndicator.adaptive(
      color: c.accentText,
      onRefresh: onRefresh,
      child: ListView(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        children: [
          _Photos(venue: v),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Container(
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < sections.length; i++) ...[if (i > 0) const SizedBox(height: 22), sections[i]],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The photos, swiped one by one, with the name over them; a pitch at night
/// when there are none.
class _Photos extends StatefulWidget {
  const _Photos({required this.venue});

  final Venue venue;

  @override
  State<_Photos> createState() => _PhotosState();
}

class _PhotosState extends State<_Photos> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final v = widget.venue;
    final photos = v.photos;
    final width = MediaQuery.of(context).size.width;
    final dpr = MediaQuery.of(context).devicePixelRatio;
    // Counts the bar with the back and share buttons.
    final top = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Positioned.fill(
          child: photos.isEmpty
              ? const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: night),
                  ),
                )
              : PageView.builder(
                  itemCount: photos.length,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (_, i) => CachedNetworkImage(
                    imageUrl: publicUrl('venue-images', photos[i])!,
                    fit: BoxFit.cover,
                    memCacheWidth: (width * dpr).round(),
                    placeholder: (_, _) => Container(color: c.surface3),
                    errorWidget: (_, _, _) => Container(color: c.surface3),
                  ),
                ),
        ),
        // Shade so the name reads over any photo.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, 0.3, 0.6, 1],
                  colors: [Colors.black.withValues(alpha: 0.35), Colors.transparent, Colors.transparent, Colors.black.withValues(alpha: 0.7)],
                ),
              ),
            ),
          ),
        ),
        // The name decides the height when it is long, or the text large: it
        // never runs under the buttons at the top.
        IgnorePointer(
          child: Container(
            width: double.infinity,
            constraints: BoxConstraints(minHeight: heroHeight(context, 330)),
            padding: EdgeInsets.fromLTRB(20, top + 8, 20, 40),
            alignment: AlignmentDirectional.bottomStart,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (photos.isEmpty) ...[Icon(PhFill.soccerBall, size: 52, color: c.accent.withValues(alpha: 0.85)), const SizedBox(height: 10)],
                // The seal follows the name's last word, even when the name wraps.
                Text.rich(
                  TextSpan(
                    text: v.name,
                    children: [
                      if (v.verification == 'verified')
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(start: 6),
                            child: Icon(PhFill.sealCheck, size: 22, color: c.accent),
                          ),
                        ),
                    ],
                  ),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: Fonts.text, fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white, height: 1.4),
                ),
                if (v.place.isNotEmpty) T(v.place, color: Colors.white.withValues(alpha: 0.8), maxLines: 2),
                if (v.minPrice != null) ...[
                  const SizedBox(height: 10),
                  // The price on the photo, in a drop of glass.
                  LiquidGlass(
                    radius: null,
                    onDark: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: T('${formatPrice(v.minPrice!, v.currency)} / ساعة', weight: FontWeight.w800, size: 14, color: c.accent),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (photos.length > 1)
          // At the top, level with the back button on the other side.
          PositionedDirectional(
            // Beside the share button.
            end: GlassBack.width + 8,
            top: top - kToolbarHeight + 14,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(999)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(PhFill.images, size: 14, color: Colors.white),
                  const SizedBox(width: 5),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: T('${_index + 1} / ${photos.length}', size: 12, weight: FontWeight.w700, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _HoursRow extends StatelessWidget {
  const _HoursRow({required this.day, required this.opens, required this.closes, required this.today, required this.first, required this.last});

  final int day;
  final String opens, closes;
  final bool today, first, last;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final name = day >= 0 && day < 7 ? weekdayNames[day] : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: today ? c.accent.withValues(alpha: 0.1) : Colors.transparent,
        border: first ? null : Border(top: BorderSide(color: c.line)),
        borderRadius: BorderRadius.vertical(top: Radius.circular(first ? 22 : 0), bottom: Radius.circular(last ? 22 : 0)),
      ),
      child: Ends(
        start: T(today ? '$name · ${st('venues.today')}' : name, weight: today ? FontWeight.w700 : FontWeight.w600),
        end: T('${clockTime(opens)} – ${clockTime(closes)}', muted: true),
      ),
    );
  }
}

/// The bar at the bottom: the lowest price and the way to book.
class _BookBar extends StatelessWidget {
  const _BookBar({required this.page});

  final VenuePage page;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final v = page.venue;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: LayoutBuilder(
          builder: (context, box) {
            final price = v.minPrice == null ? null : st('venues.fromPrice', {'price': formatPrice(v.minPrice!, v.currency)});
            final button = BookButton(label: st('venuePage.book'), onTap: () => context.push('/book/${v.id}'));
            // The price beside the button, or above it where the two don't
            // fit (a folded phone, large text).
            final beside =
                price == null ||
                lineWidth(context, price, size: 20, weight: FontWeight.w700, family: Fonts.score) * 0.85 <= box.maxWidth - 40 - button.width(context);
            final words = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (price != null)
                  Whole(
                    alignment: AlignmentDirectional.centerStart,
                    Text(
                      price,
                      maxLines: 1,
                      style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: 20, color: c.ink),
                    ),
                  ),
                T(v.autoConfirm && !page.depositOn ? st('venuePage.autoConfirm') : st('venues.bookable'), muted: true, size: 12, maxLines: 2),
              ],
            );
            // A capsule around a capsule, the same distance all round: the
            // bar's ends follow the button's.
            return LiquidGlass(
              radius: beside ? null : 34,
              child: Padding(
                padding: beside ? const EdgeInsetsDirectional.fromSTEB(20, 8, 8, 8) : const EdgeInsets.all(8),
                child: beside
                    ? Row(
                        children: [
                          Expanded(child: words),
                          const SizedBox(width: 12),
                          button,
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(padding: const EdgeInsets.fromLTRB(14, 6, 14, 8), child: words),
                          button,
                        ],
                      ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The lime button that books: as wide as its label, up to about half the
/// bar; a label too long for that (a large text size) goes onto a second
/// line and the button grows taller, never cut.
///
/// The label is laid out within that width. Laid out with no limit (a
/// button in a row, its text kept on one line), Flutter measures the text,
/// then lays it out again at exactly that width: on iPhone a rounding
/// difference moved the last word («موعداً») to a second line that one line
/// hid, and the button showed «احجز» alone.
class BookButton extends StatelessWidget {
  const BookButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  static const _least = 112.0;
  static double _most(BuildContext context) => (MediaQuery.sizeOf(context).width * 0.5).clamp(150.0, 320.0);

  /// How wide it is beside something else.
  double width(BuildContext context) => (lineWidth(context, label, size: 16, weight: FontWeight.w700) + 44).clamp(_least, _most(context));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      onTap: onTap,
      label: label,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: 52, minWidth: _least, maxWidth: _most(context)),
        child: DecoratedBox(
          decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
            child: Align(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                textWidthBasis: TextWidthBasis.longestLine,
                style: TextStyle(fontFamily: Fonts.text, fontSize: 16, height: 1.2, fontWeight: FontWeight.w700, color: c.accentInk),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
