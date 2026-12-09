import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../data/venues.dart';
import '../../ui/bits.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/match_card.dart';

final venuePageProvider = FutureProvider.autoDispose.family<VenuePage?, String>((ref, id) {
  final me = ref.watch(authProvider.select((a) => a.userId));
  return loadVenuePage(id, me);
});

/// "★ 4.5 (12)": the average to one decimal, the count of published reviews.
String ratingLabel(num average, int count) {
  final a = (average * 10).round() / 10;
  return '★ ${a == a.roundToDouble() ? a.toInt() : a} ($count)';
}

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
      body = const EmptyState(icon: PhFill.mapPinArea, title: 'لم نجد هذا الملعب');
    } else {
      body = _Page(page: page, onRefresh: reload);
    }

    return _FadingHeader(
      title: page?.venue.name,
      body: body,
      bottom: page != null && page.bookable ? _BookBar(page: page) : null,
    );
  }
}

/// Over the photo the bar is clear (the back button floats on it); once the
/// page scrolls past the photo the bar turns to glass with the venue's name,
/// so nothing scrolls under the back button or the clock.
class _FadingHeader extends StatefulWidget {
  const _FadingHeader({required this.body, this.title, this.bottom});

  final Widget body;
  final String? title;
  final Widget? bottom;

  @override
  State<_FadingHeader> createState() => _FadingHeaderState();
}

class _FadingHeaderState extends State<_FadingHeader> {
  double _t = 0;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final t = ((n.metrics.pixels - 200) / 90).clamp(0.0, 1.0);
    if ((t - _t).abs() > 0.02 || (t == 0) != (_t == 0) || (t == 1) != (_t == 1)) setState(() => _t = t);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final solid = _t > 0.5;
    return Scaffold(
      extendBodyBehindAppBar: true,
      extendBody: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: solid ? c.ink : Colors.white,
        systemOverlayStyle: solid && !c.dark ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
        leading: GlassBack(onTap: () => Navigator.of(context).maybePop()),
        title: widget.title == null
            ? null
            : Opacity(
                opacity: _t,
                child: Text(widget.title!, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
        flexibleSpace: _t == 0
            ? null
            : Opacity(
                opacity: _t,
                child: LiquidGlass(
                  radius: 0,
                  rim: false,
                  shadow: false,
                  backdrop: isApple(context),
                  opacity: isApple(context) ? null : 0.97,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: c.line)),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
      ),
      body: NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.body),
      bottomNavigationBar: widget.bottom,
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
            page.bookable ? Tag(st('venues.bookable'), tone: c.accentText) : Tag(st('venues.notBookableYet')),
            if (v.verification != 'verified') Tag(st('venuePage.verification.${v.verification}'), tone: c.warning),
            if (page.ratingAverage != null) Tag(ratingLabel(page.ratingAverage!, page.ratingCount), tone: c.success),
            if (v.minPrice != null) Tag(st('venues.fromPrice', {'price': formatPrice(v.minPrice!, v.currency)})),
          ],
        ),
      ),
      if ((lat != null && lng != null) || page.staff)
        Row(
          children: [
            if (lat != null && lng != null)
              Expanded(
                child: WideButton(icon: PhFill.navigationArrow, label: st('venuePage.directions'), onTap: () => openDirections(lat, lng)),
              ),
            if (lat != null && lng != null && page.staff) const SizedBox(width: 10),
            if (page.staff)
              Expanded(
                child: WideButton(icon: PhFill.gear, label: st('venuePage.manage'), onTap: () => context.push('/manage/venue/${v.id}')),
              ),
          ],
        ),
      if (!page.bookable) Notice('${st('venuePage.notBookableTitle')}: ${st('venuePage.notBookableBody')}', tone: Tone.info),
      if ((v.description ?? '').trim().isNotEmpty) T(v.description!.trim(), muted: true, size: 15),

      Section(
        title: fields.length > 1 ? st('venuePage.fields') : st('venuePage.court'),
        index: 1,
        children: [
          if (fields.isEmpty) T(st('venuePage.noFields'), muted: true),
          for (final f in fields)
            Panel(
              children: [
                Row(
                  children: [
                    Expanded(child: fields.length > 1 ? T(f.name, size: 16, weight: FontWeight.w700) : const SizedBox()),
                    Flexible(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerEnd,
                        child: Text(
                          st('venuePage.perHour', {'price': formatPrice(f.price, v.currency)}),
                          style: TextStyle(
                            fontFamily: Fonts.score,
                            fontFamilyFallback: const [Fonts.text],
                            fontWeight: FontWeight.w700,
                            fontSize: 22,
                            color: c.ink,
                          ),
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
                    if (f.covered) Tag(st('venuePage.covered'), tone: c.info),
                    if (f.lights) Tag(st('venuePage.lights'), tone: c.info),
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
                          T(st('venuePage.facility.$f'), size: 13, weight: FontWeight.w600),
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
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        label: st('venuePage.stars', {'count': r.stars}),
                        child: ExcludeSemantics(child: T('★' * r.stars.clamp(0, 5), color: const Color(0xFFF5B301))),
                      ),
                    ),
                    T(formatDay(r.createdAt), size: 12, color: c.faint),
                  ],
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
    return SizedBox(
      height: 330,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (photos.isEmpty)
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: night),
              ),
              child: Icon(PhFill.soccerBall, size: 64, color: c.accent.withValues(alpha: 0.6)),
            )
          else
            PageView.builder(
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
          // Shade so the name reads over any photo.
          IgnorePointer(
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
          PositionedDirectional(
            start: 20,
            end: 20,
            bottom: 40,
            child: IgnorePointer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: Fonts.text, fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white, height: 1.4),
                  ),
                  if (v.place.isNotEmpty) T(v.place, color: Colors.white.withValues(alpha: 0.8), maxLines: 2),
                ],
              ),
            ),
          ),
          if (photos.length > 1)
            PositionedDirectional(
              end: 16,
              top: MediaQuery.of(context).padding.top + 14,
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
      ),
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
      child: Row(
        children: [
          Expanded(child: T(today ? '$name · ${st('venues.today')}' : name, weight: today ? FontWeight.w700 : FontWeight.w600)),
          T('${clockTime(opens)} – ${clockTime(closes)}', muted: true),
        ],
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
        child: LiquidGlass(
          radius: 30,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(18, 10, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (v.minPrice != null)
                        Text(
                          st('venues.fromPrice', {'price': formatPrice(v.minPrice!, v.currency)}),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: Fonts.score,
                            fontFamilyFallback: const [Fonts.text],
                            fontWeight: FontWeight.w700,
                            fontSize: 20,
                            color: c.ink,
                          ),
                        ),
                      T(v.autoConfirm && !page.depositOn ? st('venuePage.autoConfirm') : st('venues.bookable'), muted: true, size: 12, maxLines: 1),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Tap(
                  onTap: () => context.push('/book/${v.id}'),
                  label: st('venuePage.book'),
                  child: Container(
                    height: 52,
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
                    child: T(st('venuePage.book'), size: 16, weight: FontWeight.w700, color: c.accentInk),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
