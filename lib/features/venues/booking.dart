import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'deposit_payment.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/live_hub.dart';
import '../../core/site_api.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/booking_rules.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/match_card.dart' show night;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';

SupabaseClient get _db => Supabase.instance.client;

const bookingDurations = [60, 90, 120, 150, 180];

String durationLabel(int m) => switch (m) {
  60 => 'ساعة',
  120 => 'ساعتان',
  180 => '3 ساعات',
  _ => '$m دقيقة',
};

/// What quote_booking answers for a time.
class Quote {
  Quote(Map<String, dynamic> j)
    : priceTotal = (j['price_total'] as num?) ?? 0,
      currency = j['currency'] as String? ?? 'IQD',
      available = j['available'] == true,
      conflict = j['conflict'] as String?,
      heldUntil = j['held_until'] as String?,
      gapMinutes = (j['gap_minutes'] as num?)?.toInt() ?? 0,
      depositAmount = j['deposit_amount'] as num?,
      depositHoldMinutes = (j['deposit_hold_minutes'] as num?)?.toInt() ?? 60;

  final num priceTotal;
  final String currency;
  final bool available;
  final String? conflict, heldUntil;
  final int gapMinutes, depositHoldMinutes;
  final num? depositAmount;

  /// Why the time can't be booked, in the site's words.
  String get conflictText => switch (conflict) {
    'held' => heldUntil != null ? st('booking.conflict.held', {'time': formatDateTime(heldUntil!)}) : st('booking.conflict.heldReported'),
    'gap' => st('booking.conflict.gap', {'minutes': gapMinutes}),
    final c => st('booking.conflict.${c ?? 'booked'}'),
  };
}

/// Booking a venue, as on the site's booking page: the court (when there are
/// several), the day, how long, then only the times that are really free
/// (free_start_times). Choosing one shows its price (quote_booking); booking
/// sends the request through the site, which tells the venue at once. The
/// database decides everything.
class BookScreen extends ConsumerStatefulWidget {
  const BookScreen({super.key, required this.venueId, this.matchId});

  final String venueId;
  final String? matchId;

  @override
  ConsumerState<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends ConsumerState<BookScreen> {
  final _days = comingDays(14);
  final _scroll = ScrollController();
  final _note = TextEditingController();
  Map<String, dynamic>? _venue;
  bool _loaded = false;
  bool _depositsOn = false;
  ({int count, int max}) _pending = (count: 0, max: 5);
  String? _field;
  late String _date = _days.first.date;
  int _duration = 60;
  List<String>? _free;

  /// Which part of the day the times are shown for (all, morning, afternoon, evening).
  String _part = 'all';
  String? _time;
  Quote? _quote;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    try {
      final r = await Future.wait<dynamic>([
        _db
            .from('venues')
            .select(
              'id, name, cover_image_path, booking_mode, verification_status, deposit_instructions, auto_confirm_bookings, cancellation_deadline_hours, fields:venue_fields(id, name, is_active), hours:venue_opening_hours(weekday)',
            )
            .eq('id', widget.venueId)
            .maybeSingle(),
        _db.from('platform_settings').select('key, value').eq('is_public', true).inFilter('key', ['booking.deposit_amount', 'booking.max_pending_per_user']),
        if (me != null)
          _db
              .from('bookings')
              .count(CountOption.exact)
              .eq('requested_by', me)
              .eq('status', 'requested')
              .or('expires_at.is.null,expires_at.gt.${DateTime.now().toUtc().toIso8601String()}'),
      ]);
      num setting(String key, num fallback) {
        for (final s in (r[1] as List).whereType<Map>()) {
          if (s['key'] == key) return num.tryParse('${s['value']}') ?? fallback;
        }
        return fallback;
      }

      final v = r[0] as Map<String, dynamic>?;
      final max = setting('booking.max_pending_per_user', 5).toInt();
      if (!mounted) return;
      setState(() {
        _venue = v;
        _loaded = true;
        _depositsOn = setting('booking.deposit_amount', 5000) > 0;
        _pending = (count: r.length > 2 ? r[2] as int : 0, max: max > 0 ? max : 5);
        _field = _courts.firstOrNull?.id;
      });
      _loadFree();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _error = errorText(dbCode(e));
        });
      }
    }
  }

  List<({String id, String name})> get _courts => [
    for (final f in (_venue?['fields'] as List? ?? const []))
      if (f is Map && f['is_active'] == true) (id: f['id'] as String, name: f['name'] as String? ?? ''),
  ];

  // The free start times for this court, day and length.
  Future<void> _loadFree() async {
    final field = _field;
    if (field == null) return;
    final asked = (field, _date, _duration);
    setState(() {
      _free = null;
      _time = null;
      _quote = null;
    });
    try {
      final data = await _db.rpc('free_start_times', params: {'p_field_id': field, 'p_local_date': _date, 'p_duration_minutes': _duration});
      if (!mounted || asked != (_field, _date, _duration)) return;
      setState(() => _free = [for (final r in (data as List? ?? const []).whereType<Map>()) (r['start_local'] as String).substring(0, 5)]);
    } catch (e) {
      if (mounted) setState(() => _free = const []);
    }
  }

  Future<void> _choose(String start) async {
    HapticFeedback.selectionClick();
    setState(() {
      _time = start;
      _quote = null;
      _error = null;
    });
    try {
      final data = await _db.rpc('quote_booking', params: {'p_field_id': _field, 'p_start_local': '$_date $start', 'p_duration_minutes': _duration});
      if (!mounted || _time != start) return;
      setState(() => _quote = Quote((data as Map).cast<String, dynamic>()));
      // The price and the button come under the times: bring them into view.
      Future.delayed(const Duration(milliseconds: 150), () {
        if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic);
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    }
  }

  Future<void> _book() async {
    if (_field == null || _time == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    // Through the site, which sends the venue its WhatsApp message at once (as when booking on the site).
    final res = await siteApi('/api/app/booking', {
      'op': 'request',
      'field_id': _field,
      'start': '$_date $_time',
      'duration': _duration,
      if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
      'match_id': ?widget.matchId,
    }, withSession: true);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!res.ok) return setState(() => _error = errorText(res.error));
    HapticFeedback.heavyImpact();
    context.pushReplacement('/bookings', extra: true);
  }

  /// The deposit page for the chosen time; the booking is made there once
  /// the receipt is in and the payment confirmed.
  Future<void> _payFirst(Quote q, num deposit, String instructions, int deadline) async {
    final v = _venue!;
    final field = _field!, start = '$_date $_time', duration = _duration;
    final paid = await openDepositPayment(
      context,
      DepositBooking(
        id: '',
        venueId: v['id'] as String,
        venueName: v['name'] as String? ?? '',
        price: q.priceTotal,
        deposit: deposit,
        currency: q.currency,
        instructions: instructions.isEmpty ? null : instructions,
        cancelHours: deadline,
        create: () async {
          final res = await siteApi('/api/app/booking', {
            'op': 'request',
            'field_id': field,
            'start': start,
            'duration': duration,
            'match_id': ?widget.matchId,
          }, withSession: true);
          final id = (res.data['data'] as Map?)?['booking_id'] as String?;
          if (!res.ok || id == null) throw SiteError(res.error ?? 'generic');
          return id;
        },
      ),
    );
    if (paid != true || !mounted) return;
    HapticFeedback.heavyImpact();
    context.pushReplacement('/bookings', extra: true);
  }

  Widget _chip({required bool on, required Widget child, required VoidCallback onTap, String? label, double? width}) {
    final c = context.colors;
    return Semantics(
      selected: on,
      button: true,
      label: label,
      child: Tap(
        depth: 0.94,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: width,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: on ? c.accent : c.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: on ? c.accent : c.line, width: on ? 1.5 : 1),
          ),
          // Dark text and icons on the lime.
          child: OnAccent(on: on, child: child),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final v = _venue;
    final title = v == null ? 'حجز' : 'حجز ${v['name']}';
    if (!_loaded) {
      return FormPage(title: title, children: const [Skeleton(height: 90, radius: 18), Skeleton(height: 90, radius: 18), Skeleton(height: 160, radius: 18)]);
    }
    if (v == null) {
      return FormPage(
        title: title,
        children: [
          if (_error != null) Notice(_error!),
          const EmptyState(icon: PhFill.court, title: 'لم نجد هذا الملعب'),
        ],
      );
    }
    final bookable =
        v['booking_mode'] == 'platform' &&
        v['verification_status'] == 'verified' &&
        (!_depositsOn || ((v['deposit_instructions'] as String?) ?? '').trim().isNotEmpty);
    if (!bookable) {
      return FormPage(
        title: title,
        children: [EmptyState(icon: PhFill.calendarX, title: st('booking.notBookableTitle'))],
      );
    }
    if ((v['hours'] as List? ?? const []).isEmpty) {
      return FormPage(
        title: title,
        children: [EmptyState(icon: PhFill.clock, title: st('booking.noHoursTitle'))],
      );
    }
    final courts = _courts;
    final atLimit = _pending.count >= _pending.max;
    final q = _quote;
    final deposit = q?.depositAmount;
    final autoConfirm = v['auto_confirm_bookings'] == true;
    final deadline = (v['cancellation_deadline_hours'] as num?)?.toInt() ?? 0;
    final instructions = (v['deposit_instructions'] as String?)?.trim() ?? '';
    final cover = publicUrl('venue-images', v['cover_image_path'] as String?);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        leadingWidth: GlassBack.width,
        leading: GlassBack(onTap: () => Navigator.of(context).maybePop()),
      ),
      body: ListView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
        children: [
          _BookHero(name: '${v['name'] ?? ''}', cover: cover),
          // The choices on a sheet that rises over the photo.
          Transform.translate(
            offset: const Offset(0, -30),
            child: Container(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 8),
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (atLimit) ...[
                    Notice('${st('booking.pendingLimitTitle', {'count': _pending.count})}. ${st('booking.pendingLimitBody')}', tone: Tone.info),
                    const SizedBox(height: 16),
                  ],
                  if (courts.length > 1) ...[
                    T(st('booking.field'), weight: FontWeight.w700),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, box) {
                        // Three in a row on a phone; fewer where the longest name, on two lines, needs more room.
                        final longest = courts.map((f) => lineWidth(context, f.name, size: 17, weight: FontWeight.w800)).reduce(math.max);
                        final n = columnsFor(box.maxWidth, min: math.max(104 * textScaleOf(context), longest * 0.64 + 30));
                        final w = (box.maxWidth - 8 * (n - 1)) / n;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final f in courts)
                              _chip(
                                on: _field == f.id,
                                width: w,
                                label: f.name,
                                onTap: () {
                                  setState(() => _field = f.id);
                                  _loadFree();
                                },
                                // A court as a tile: its name large at the bottom, a tick when chosen.
                                child: SizedBox(
                                  height: 62 * textScaleOf(context),
                                  child: Stack(
                                    children: [
                                      Align(
                                        alignment: AlignmentDirectional.bottomStart,
                                        child: T(f.name, weight: FontWeight.w800, size: 17, maxLines: 2),
                                      ),
                                      if (_field == f.id) PositionedDirectional(top: 0, end: 0, child: Icon(PhFill.checkCircle, size: 20, color: c.accentInk)),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                  ],
                  T(st('booking.date'), weight: FontWeight.w700),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 82 * textScaleOf(context),
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _days.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final d = _days[i];
                        final parts = d.label.split(' ');
                        return _chip(
                          on: _date == d.date,
                          width: 66 * textScaleOf(context),
                          label: d.label,
                          onTap: () {
                            setState(() => _date = d.date);
                            _loadFree();
                          },
                          child: Builder(
                            builder: (context) => Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Whole(T(parts.first, muted: true, size: 12, maxLines: 1)),
                                Text(
                                  parts.length > 1 ? parts[1] : '',
                                  style: TextStyle(
                                    fontFamily: Fonts.score,
                                    fontFeatures: Fonts.tabular,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 22,
                                    height: 1.1,
                                    color: context.colors.ink,
                                  ),
                                ),
                                // The month in full: the chip is wide enough.
                                Whole(T(parts.length > 2 ? parts[2] : '', muted: true, size: 11)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  T(st('booking.duration'), weight: FontWeight.w700),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in bookingDurations)
                        _chip(
                          on: _duration == m,
                          onTap: () {
                            setState(() => _duration = m);
                            _loadFree();
                          },
                          child: T(durationLabel(m), weight: FontWeight.w600),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const T('الأوقات المتاحة', weight: FontWeight.w700),
                  const SizedBox(height: 8),
                  if (_free == null)
                    const Center(
                      child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator.adaptive()),
                    )
                  else if (_free!.isEmpty)
                    T(st('booking.freeNone'), muted: true)
                  else
                    Builder(
                      builder: (context) {
                        String partOf(String t) {
                          final h = int.tryParse(t.substring(0, 2)) ?? 0;
                          return h < 12 ? 'morning' : (h < 17 ? 'afternoon' : 'evening');
                        }

                        const names = {'all': 'الكل', 'morning': 'صباحاً', 'afternoon': 'عصراً', 'evening': 'مساءً'};
                        final parts = [
                          'all',
                          ...['morning', 'afternoon', 'evening'].where((p) => _free!.any((t) => partOf(t) == p)),
                        ];
                        final part = parts.contains(_part) ? _part : 'all';
                        final shown = _free!.where((t) => part == 'all' || partOf(t) == part).toList();
                        String endOf(String t) {
                          final m = (int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3, 5)) + _duration) % (24 * 60);
                          return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
                        }

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (parts.length > 2) ...[
                              PillTabs<String>(tabs: [for (final p in parts) (p, names[p]!)], value: part, onChanged: (p) => setState(() => _part = p)),
                              const SizedBox(height: 10),
                            ],
                            LayoutBuilder(
                              builder: (context, box) {
                                final w = (box.maxWidth - 8) / 2;
                                return Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final start in shown)
                                      _chip(
                                        on: _time == start,
                                        width: w,
                                        label: '${clock(start)} – ${clock(endOf(start))}',
                                        onTap: () => _choose(start),
                                        child: SizedBox(
                                          height: 34,
                                          child: Center(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Text(
                                                '${clock(start)} – ${clock(endOf(start))}',
                                                style: TextStyle(
                                                  fontFamily: Fonts.text,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 15,
                                                  color: _time == start ? c.accentInk : c.ink,
                                                  fontFeatures: const [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
                        );
                      },
                    ),
                  if (_error != null) ...[const SizedBox(height: 16), Notice(_error!)],
                  if (q != null) ...[
                    const SizedBox(height: 16),
                    if (!q.available)
                      Notice(q.conflictText, tone: Tone.info)
                    else
                      Rise(
                        // The price stands out: a deep pitch-green card (as the home's
                        // next match), the total in large lime figures, the deposit in
                        // a pill, the time chosen beside it; the same in both modes.
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                          decoration: ShapeDecoration(
                            shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(26)),
                            gradient: const LinearGradient(
                              begin: AlignmentDirectional.topEnd,
                              end: AlignmentDirectional.bottomStart,
                              colors: [Color(0xFF17452C), Color(0xFF0A1F14)],
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        T(st('booking.price'), size: 13, weight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.65)),
                                        if (_time != null)
                                          T(
                                            '${clock(_time!)} · ${durationLabel(_duration)}',
                                            size: 13,
                                            weight: FontWeight.w600,
                                            color: Colors.white.withValues(alpha: 0.85),
                                            maxLines: 1,
                                          ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    formatPrice(q.priceTotal, q.currency),
                                    style: TextStyle(
                                      fontFamily: Fonts.score,
                                      fontFeatures: Fonts.tabular,
                                      fontSize: 34,
                                      height: 1.05,
                                      fontWeight: FontWeight.w700,
                                      color: c.accent,
                                    ),
                                  ),
                                ],
                              ),
                              if (deposit != null && deposit > 0) ...[
                                const SizedBox(height: 12),
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(999)),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(PhFill.sealCheck, size: 15, color: c.accent),
                                        const SizedBox(width: 6),
                                        T(
                                          '${st('booking.depositTitle')}: ${formatPrice(deposit, q.currency)}',
                                          size: 13,
                                          weight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              // With a deposit: straight to paying it; the booking is made there,
                              // once it is paid. Without: booked here.
                              PrimaryButton(
                                label: deposit != null && deposit > 0 ? 'ادفع العربون' : (autoConfirm ? st('booking.bookNow') : st('booking.sendRequest')),
                                busy: _busy,
                                onPressed: atLimit ? null : (deposit != null && deposit > 0 ? () => _payFirst(q, deposit, instructions, deadline) : _book),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ] else if (_time != null) ...[
                    const SizedBox(height: 16),
                    const Center(child: CircularProgressIndicator.adaptive()),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The top of the booking page: the venue's photo (or a night pitch), dark at
/// the bottom, with its name large over it.
class _BookHero extends StatelessWidget {
  const _BookHero({required this.name, this.cover});

  final String name;
  final String? cover;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Stack(
      children: [
        Positioned.fill(
          child: cover != null
              ? CachedNetworkImage(
                  imageUrl: cover!,
                  fit: BoxFit.cover,
                  memCacheWidth: (MediaQuery.sizeOf(context).width * dpr).round(),
                  errorWidget: (_, _, _) => const DecoratedBox(
                    decoration: BoxDecoration(gradient: LinearGradient(colors: night)),
                  ),
                )
              : const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: night),
                  ),
                ),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x66000000), Color(0x11000000), Color(0xCC050A07)],
                stops: [0, 0.4, 1],
              ),
            ),
          ),
        ),
        // The name decides the height when it is long, or the text large:
        // it never reaches the back button.
        Container(
          width: double.infinity,
          constraints: BoxConstraints(minHeight: top + heroHeight(context, 300)),
          padding: EdgeInsets.fromLTRB(20, top + 8, 20, 52),
          alignment: AlignmentDirectional.bottomStart,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              T('حجز ملعب', size: 13, weight: FontWeight.w800, color: c.accent),
              const SizedBox(height: 2),
              T(name, size: 30, weight: FontWeight.w800, color: Colors.white, height: 1.3, maxLines: 3),
            ],
          ),
        ),
      ],
    );
  }
}

class _Booking {
  _Booking(Map<String, dynamic> j, {DateTime? now})
    : id = j['id'] as String,
      startsAt = j['starts_at'] as String,
      endsAt = j['ends_at'] as String,
      price = (j['price_total'] as num?) ?? 0,
      currency = j['currency'] as String? ?? 'IQD',
      depositAmount = j['deposit_amount'] as num?,
      depositStatus = j['deposit_status'] as String?,
      depositReference = j['deposit_reference'] as String?,
      expiresAt = j['expires_at'] as String?,
      field = (j['field'] as Map?)?['name'] as String?,
      venueId = (j['venue'] as Map?)?['id'] as String?,
      venueName = (j['venue'] as Map?)?['name'] as String? ?? '',
      instructions = (j['venue'] as Map?)?['deposit_instructions'] as String?,
      deletable = j.containsKey('customer_removed_at') && j['customer_removed_at'] == null,
      status = _status(j, now ?? DateTime.now());

  // A hold past its time is released, as the database will say on its next check.
  static String _status(Map<String, dynamic> j, DateTime now) {
    final s = j['status'] as String? ?? '';
    final exp = j['expires_at'] as String?;
    if (s == 'requested' && j['deposit_status'] != null && exp != null && !DateTime.parse(exp).isAfter(now)) return 'expired';
    return s;
  }

  final String id, startsAt, endsAt, currency, venueName, status;
  final num price;
  final num? depositAmount;
  final String? depositStatus, depositReference, expiresAt, field, venueId, instructions;

  /// The database can delete bookings (migration 0070).
  final bool deletable;

  bool get removable =>
      deletable &&
      // Released with its deposit sent: it turns into one to give back.
      !(status == 'expired' && depositStatus == 'reported') &&
      bookingRemovable(status: status, endsAt: endsAt, expiresAt: expiresAt, depositStatus: depositStatus);

  bool get holding => status == 'requested' && (depositStatus == 'pending' || depositStatus == 'reported');
}

/// The member's bookings, as the site's «حجوزاتي»: those holding a time while
/// the deposit is on its way first (with how to pay and «أرسلت العربون»),
/// then the rest. Cancelling goes through the site (which tells the venue);
/// reporting the deposit to the database (report_booking_deposit).
class BookingsScreen extends ConsumerStatefulWidget {
  const BookingsScreen({super.key, this.justBooked = false});

  final bool justBooked;

  @override
  ConsumerState<BookingsScreen> createState() => _BookingsScreenState();
}

class _BookingsScreenState extends ConsumerState<BookingsScreen> with LiveScreen<BookingsScreen> {
  List<_Booking>? _rows;
  Map<String, String> _chats = const {};
  ({Tone tone, String text})? _message;

  @override
  void initState() {
    super.initState();
    if (widget.justBooked) _message = (tone: Tone.success, text: 'تم إرسال الحجز. ستجده هنا مع حالته.');
    _load();
    // Confirmed, declined, a deposit marked: the list reads again.
    live(kinds: [(h) => h.bookings], onChange: _load);
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    try {
      final data = await _db
          .from('bookings')
          .select('*, field:venue_fields(name), venue:venues(id, name, deposit_instructions)')
          .eq('requested_by', me)
          .order('starts_at', ascending: false)
          .limit(100);
      // An admin still reads the ones they deleted from their own list.
      final list = data.where((j) => j['customer_removed_at'] == null).map(_Booking.new).toList();
      final convs = list.isEmpty ? const [] : await _db.from('conversations').select('id, booking_id').inFilter('booking_id', list.map((b) => b.id).toList());
      if (!mounted) return;
      setState(() {
        _rows = [...list.where((b) => b.holding), ...list.where((b) => !b.holding && !b.removable), ...list.where((b) => !b.holding && b.removable)];
        _chats = {for (final c in convs) c['booking_id'] as String: c['id'] as String};
      });
    } catch (e) {
      if (mounted) setState(() => _message = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  /// The deposit page: the venue's card or Zain Cash, then the receipt.
  Future<void> _pay(_Booking b) async {
    setState(() => _message = null);
    final sent = await openDepositPayment(
      context,
      DepositBooking(
        id: b.id,
        venueId: b.venueId!,
        venueName: b.venueName,
        price: b.price,
        deposit: b.depositAmount ?? 0,
        currency: b.currency,
        sendBy: b.expiresAt,
        instructions: b.instructions,
      ),
    );
    if (sent != true || !mounted) return;
    setState(() => _message = (tone: Tone.success, text: 'أخبرنا الملعب أنك أرسلت العربون.'));
    await _load();
  }

  Future<void> _cancel(_Booking b) async {
    final ok = await confirmDialog(
      context,
      title: st('bookings.cancelTitle'),
      body: st('bookings.cancelCustomerNote'),
      confirm: st('bookings.cancel'),
      cancel: 'تراجع',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _message = null);
    // Through the site, which tells the venue on WhatsApp at once (as when cancelling on the site).
    final res = await siteApi('/api/app/booking', {'op': 'cancel', 'booking_id': b.id}, withSession: true);
    if (!mounted) return;
    if (!res.ok) return setState(() => _message = (tone: Tone.danger, text: errorText(res.error)));
    setState(() => _message = (tone: Tone.success, text: 'أُلغي الحجز.'));
    await _load();
  }

  /// Takes one that is over out of the member's list, or (without one) all of them.
  Future<void> _delete([_Booking? b]) async {
    final ok = await confirmDialog(
      context,
      title: st(b == null ? 'bookings.clearMineTitle' : 'bookings.deleteTitle'),
      body: st(b == null ? 'bookings.clearMineNote' : 'bookings.deleteMineNote'),
      confirm: st(b == null ? 'bookings.clear' : 'bookings.delete'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _message = null);
    try {
      await _db.rpc(
        'remove_my_bookings',
        params: {
          'p_ids': b == null ? null : [b.id],
        },
      );
      if (!mounted) return;
      setState(() => _message = (tone: Tone.success, text: st(b == null ? 'success.bookings_cleared' : 'success.booking_deleted')));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _message = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = _rows;
    final now = DateTime.now();
    // What is over goes under its own title, with one button to clear it.
    final firstPast = rows?.where((b) => b.removable).firstOrNull;
    return FormPage(
      title: st('bookings.mineTitle'),
      gap: 12,
      children: [
        if (_message != null) Notice(_message!.text, tone: _message!.tone),
        if (rows == null)
          for (var i = 0; i < 3; i++) const Skeleton(height: 140, radius: 22)
        else if (rows.isEmpty) ...[
          EmptyState(icon: PhFill.calendarBlank, title: st('bookings.noneMine')),
          PrimaryButton(label: 'ابحث عن ملعب', onPressed: () => context.go('/venues')),
        ] else
          for (final b in rows) ...[
            if (identical(b, firstPast))
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Ends(
                  start: Semantics(header: true, child: T(st('bookings.past'), size: 19, weight: FontWeight.w700)),
                  end: SmallButton(icon: PhBold.trash, label: st('bookings.clear'), tone: ButtonTone.danger, onTap: _delete),
                ),
              ),
            Builder(
              builder: (context) {
                final awaiting = b.status == 'requested' && b.depositStatus == 'pending';
                final reported = b.status == 'requested' && b.depositStatus == 'reported';
                final active = (b.status == 'requested' || b.status == 'confirmed') && DateTime.parse(b.startsAt).isAfter(now);
                final canReview = b.venueId != null && (b.status == 'completed' || (b.status == 'confirmed' && DateTime.parse(b.endsAt).isBefore(now)));
                final chat = _chats[b.id];
                return Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: awaiting ? c.warning : c.line, width: awaiting ? 1.5 : 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Ends(
                        start: T(b.venueName, size: 16, weight: FontWeight.w700, maxLines: 2),
                        end: Tag(
                          st('bookings.status.${b.status}'),
                          tone: switch (b.status) {
                            'confirmed' => c.accentText,
                            'requested' => c.warning,
                            _ => null,
                          },
                        ),
                      ),
                      const SizedBox(height: 6),
                      Facts([
                        (PhRegular.clock, '${formatDateTime(b.startsAt)} – ${formatTime(b.endsAt)}'),
                        if (b.field != null) (PhRegular.court, b.field!),
                        (PhRegular.money, formatPrice(b.price, b.currency)),
                      ]),
                      if (b.depositStatus != null) T(st('bookings.depositStatus.${b.depositStatus}'), muted: true, size: 13),
                      // A match's booking: its deposit is asked for when the match fills (held until the match till then).
                      if (awaiting &&
                          b.depositAmount != null &&
                          b.expiresAt != null &&
                          DateTime.parse(b.expiresAt!).isAtSameMomentAs(DateTime.parse(b.startsAt)))
                        const T('العربون يُطلب عند اكتمال المباراة', muted: true)
                      else if (awaiting && b.depositAmount != null) ...[
                        const SizedBox(height: 8),
                        T(
                          '${st('bookings.awaitingTitle')} · ${st('bookings.depositAmount', {'amount': formatPrice(b.depositAmount!, b.currency)})}',
                          weight: FontWeight.w700,
                          color: c.warning,
                        ),
                        if (b.expiresAt != null) T(st('bookings.sendBy', {'time': formatDateTime(b.expiresAt!)}), muted: true),
                        const SizedBox(height: 10),
                        PrimaryButton(label: 'ادفع العربون', onPressed: b.venueId == null ? null : () => _pay(b)),
                      ],
                      if (reported) T(st('bookings.reported', {'reference': b.depositReference ?? ''}), muted: true),
                      if (canReview || chat != null || active || b.removable) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (canReview)
                              SmallButton(
                                icon: PhBold.star,
                                label: st('bookings.review'),
                                onTap: () => context.push('/venue-review/${b.venueId}', extra: b.id),
                              ),
                            if (chat != null)
                              SmallButton(
                                icon: PhBold.chatsCircle,
                                label: 'مراسلة الملعب',
                                onTap: () => context.push('/chat/$chat', extra: b.venueName),
                              ),
                            if (active) SmallButton(icon: PhBold.x, label: st('bookings.cancel'), tone: ButtonTone.danger, onTap: () => _cancel(b)),
                            if (b.removable) SmallButton(icon: PhBold.trash, label: st('bookings.delete'), onTap: () => _delete(b)),
                          ],
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
      ],
    );
  }
}
