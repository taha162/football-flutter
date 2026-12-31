import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/upload.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../data/venue_manage.dart';
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart' show confirmDialog;
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/person.dart';
import '../../ui/toast.dart';
import '../../data/deposit.dart' show bookingReceiptUrl;
import '../../ui/media_player.dart' show openImage;
import 'deposit_methods_editor.dart';
import 'manage_venues.dart';
import '../../core/live_hub.dart';

const dashboardTabs = ['bookings', 'fields', 'hours', 'profile', 'staff', 'reports'];
const _days = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];

/// The week as Iraq counts it: Saturday first.
const _week = [6, 0, 1, 2, 3, 4, 5];

/// Every half hour of the day, as the site's pickers offer them.
final _times = [for (var i = 0; i < 48; i++) '${(i ~/ 2).toString().padLeft(2, '0')}:${i.isOdd ? '30' : '00'}'];
List<(String, String)> get _timeOptions => [for (final t in _times) (t, clock(t))];

/// Runs an action and says how it went; true when it succeeded.
typedef StaffAct = Future<bool> Function(Future<void> Function() run, String success);

/// The tabs a role sees: staff only the bookings.
List<String> tabsFor(String? role, {bool moderating = false}) =>
    role == 'owner' || role == 'manager' ? dashboardTabs : (role == null && !moderating ? const [] : const ['bookings']);

/// A venue's dashboard (the site's /manage/venues/[id]): bookings to answer
/// and the day's calendar, courts and prices, opening hours, the deposit,
/// the photos and the details, the staff, and the last 30 days. Staff see
/// the bookings only; every action is checked again by the database.
class ManageVenueScreen extends ConsumerStatefulWidget {
  const ManageVenueScreen({super.key, required this.id, this.tab, this.preview});

  final String id;
  final String? tab;

  /// Data to show instead of loading it (render checks).
  @visibleForTesting
  final ManagedData? preview;

  @override
  ConsumerState<ManageVenueScreen> createState() => _ManageVenueScreenState();
}

class _ManageVenueScreenState extends ConsumerState<ManageVenueScreen> with LiveScreen<ManageVenueScreen> {
  late ManagedData? _data = widget.preview;
  late String _tab = dashboardTabs.contains(widget.tab) ? widget.tab! : 'bookings';
  ({Tone tone, String text})? _notice;
  String? _loadError;
  int _version = 0;

  /// Goes up on every live change, for the tabs that read their own lists.
  final _tick = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _load();
    // A booking request, a court, the hours, the staff changed (by anyone):
    // the dashboard and its open tab read again; a form being filled keeps
    // what was typed.
    if (widget.preview == null) {
      live(
        topics: ['venue:${widget.id}'],
        onChange: () {
          _tick.value++;
          _load(keepForm: true);
        },
      );
    }
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  Future<void> _load({bool keepForm = false}) async {
    final me = ref.read(authProvider).userId;
    if (me == null || widget.preview != null) return;
    try {
      final d = await loadManagedVenue(widget.id, me);
      if (mounted) {
        setState(() {
          _data = d;
          _loadError = null;
          if (!keepForm) _version++;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = errorText(dbCode(e)));
    }
  }

  Future<bool> _act(Future<void> Function() run, String success) async {
    setState(() => _notice = null);
    try {
      await run();
      HapticFeedback.mediumImpact();
      if (mounted) setState(() => _notice = (tone: Tone.success, text: st('success.$success')));
      await _load();
      return true;
    } catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) setState(() => _notice = (tone: Tone.danger, text: errorText(dbCode(e))));
      return false;
    }
  }

  void _say(Tone tone, String text) => setState(() => _notice = (tone: tone, text: text));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final data = _data;
    if (data == null) {
      return FormPage(
        title: st('venueDashboard.title'),
        children: [
          if (_loadError != null) Notice(_loadError!) else ...const [Skeleton(height: 120, radius: 22), Skeleton(height: 260, radius: 22)],
        ],
      );
    }
    final v = data.venue;
    if (v == null) {
      return FormPage(
        title: st('venueDashboard.title'),
        children: const [Notice('لم نجد هذا الملعب', tone: Tone.info)],
      );
    }
    final roles = ref.watch(authProvider.select((a) => a.profile?.roles ?? const <String>[]));
    final moderating = data.role == null && roles.any((r) => r == 'admin' || r == 'moderator');
    final tabs = tabsFor(data.role, moderating: moderating);
    // A screen guard only; the database decides who may do what.
    if (tabs.isEmpty) {
      return FormPage(
        title: v.name,
        children: [Notice(st('errors.forbidden'), tone: Tone.info)],
      );
    }
    final canManage = data.role == 'owner' || data.role == 'manager';
    final tab = tabs.contains(_tab) ? _tab : 'bookings';
    final depositMissing = v.bookingMode == 'platform' && data.deposit > 0 && (v.depositInstructions?.trim().isEmpty ?? true);

    return FormPage(
      title: v.name,
      gap: 18,
      children: [
        // Side by side, or the button under the role when the name of the
        // button doesn't fit beside it (a small phone, large text).
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Tag(data.role != null ? st('venueDashboard.role.${data.role}') : st('venueDashboard.role.platform'), tone: c.accentText),
            SmallButton(icon: PhFill.court, label: st('venueDashboard.viewPublic'), onTap: () => context.push('/venue/${v.id}')),
          ],
        ),
        if (moderating) Notice(st('venueDashboard.platformNote'), tone: Tone.info),
        if (v.verification != 'verified')
          _Alert(
            color: v.verification == 'rejected' ? c.danger : c.info,
            title: st('venuePage.verification.${v.verification}'),
            body: v.verificationNote,
            action: canManage && (v.verification == 'unverified' || v.verification == 'rejected')
                ? SmallButton(
                    icon: PhFill.sealCheck,
                    label: st('venueDashboard.requestVerification'),
                    tone: ButtonTone.accent,
                    onTap: () => _act(() => VenueActions.requestVerification(v.id), 'verification_requested'),
                  )
                : null,
          ),
        if (v.hours.isEmpty)
          _Alert(
            color: c.warning,
            title: st('venueDashboard.hoursMissingTitle'),

            action: canManage
                ? SmallButton(
                    icon: PhFill.clock,
                    label: st('venueDashboard.hoursMissingAction'),
                    tone: ButtonTone.accent,
                    onTap: () => setState(() => _tab = 'hours'),
                  )
                : null,
          ),
        if (depositMissing)
          _Alert(
            color: c.warning,
            title: st('venueDashboard.depositMissingTitle'),

            action: canManage
                ? SmallButton(
                    icon: PhFill.money,
                    label: st('venueDashboard.depositMissingAction'),
                    tone: ButtonTone.accent,
                    onTap: () => setState(() => _tab = 'profile'),
                  )
                : null,
          ),
        if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
        PillTabs<String>(
          tabs: [for (final t in tabs) (t, t == 'fields' && v.fields.length <= 1 ? st('venueDashboard.tabs.court') : st('venueDashboard.tabs.$t'))],
          value: tab,
          onChanged: (t) => setState(() => _tab = t),
        ),
        AnimatedSwitcher(
          duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 200),
          child: KeyedSubtree(
            key: ValueKey(tab),
            child: switch (tab) {
              'fields' => _FieldsTab(venue: v, act: _act),
              'hours' => _HoursTab(venue: v, act: _act),
              'profile' => _ProfileTab(key: ValueKey('profile$_version'), venue: v, deposit: data.deposit, act: _act, reload: _load, say: _say),
              'staff' => _StaffTab(venueId: v.id, owner: data.role == 'owner', act: _act, tick: _tick),
              'reports' => _ReportsTab(venueId: v.id, currency: v.currency),
              _ => _BookingsTab(venue: v, canManage: canManage, act: _act, tick: _tick),
            },
          ),
        ),
      ],
    );
  }
}

/// Something the venue still needs, with what to do about it.
class _Alert extends StatelessWidget {
  const _Alert({required this.color, required this.title, this.body, this.action});

  final Color color;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.6), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          T(title, weight: FontWeight.w700),
          const SizedBox(height: 4),
          if (body != null) T(body!, muted: true),
          if (action != null) ...[const SizedBox(height: 10), action!],
        ],
      ),
    );
  }
}

/// Requests to answer, deposits to give back, a day's calendar by court, and
/// recording a booking by hand.
class _BookingsTab extends StatefulWidget {
  const _BookingsTab({required this.venue, required this.canManage, required this.act, this.tick});

  final ManagedVenue venue;

  /// The owner and managers: they alone delete past bookings.
  final bool canManage;
  final StaffAct act;

  /// The dashboard's live changes.
  final ValueListenable<int>? tick;

  @override
  State<_BookingsTab> createState() => _BookingsTabState();
}

class _BookingsTabState extends State<_BookingsTab> {
  static const _pastStep = 20;
  final _days = comingDays(30);
  late String _date = _days.first.date;
  VenueBookings? _data;
  PastBookings? _past;
  int _pastShown = _pastStep;
  String? _error;
  late String _field = widget.venue.fields.where((f) => f.active).firstOrNull?.id ?? '';
  String _time = '20:00', _kind = 'manual';
  int _duration = 60;
  final _name = TextEditingController();
  final _price = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    widget.tick?.addListener(_load);
  }

  @override
  void dispose() {
    widget.tick?.removeListener(_load);
    _name.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    unawaited(_loadPast());
    try {
      final d = await loadVenueBookings(widget.venue.id, _date);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    }
  }

  Future<void> _loadPast() async {
    try {
      final p = await loadPastBookings(widget.venue.id, _pastShown);
      if (mounted) setState(() => _past = p);
    } catch (_) {
      // The rest of the page says when the bookings can't be read.
    }
  }

  Future<void> _clearPast() async {
    final ok = await confirmDialog(
      context,
      title: st('bookings.clearVenueTitle'),
      body: st('bookings.clearVenueNote'),
      confirm: st('bookings.clear'),
      destructive: true,
    );
    if (ok) await _run(() => VenueActions.removeBookings(widget.venue.id), 'bookings_cleared');
  }

  Future<bool> _run(Future<void> Function() run, String success) async {
    final ok = await widget.act(run, success);
    await _load();
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final data = _data;
    if (data == null) return _error != null ? Notice(_error!) : const Skeleton(height: 200, radius: 22);
    final courts = widget.venue.fields.where((f) => f.active).toList();
    final past = _past;
    Widget row(StaffBooking b) => StaffRow(
      booking: b,
      conversation: data.conversations[b.id] ?? past?.conversations[b.id],
      act: _run,
      onDelete: widget.canManage ? () => _run(() => VenueActions.removeBookings(widget.venue.id, b.id), 'booking_deleted') : null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.refunds.isNotEmpty) ...[
          Section(title: st('venueDashboard.refundsDue', {'count': data.refunds.length}), children: [for (final b in data.refunds) row(b)]),
          const SizedBox(height: 22),
        ],
        Section(
          title: st('venueDashboard.pendingRequests', {'count': data.pending.length}),
          children: [if (data.pending.isEmpty) T(st('venueDashboard.noPending'), muted: true), for (final b in data.pending) row(b)],
        ),
        const SizedBox(height: 22),
        Section(
          title: st('venueDashboard.calendar'),
          children: [
            SizedBox(
              height: 66,
              child: Bleed(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  itemCount: 14,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) {
                    final d = _days[i];
                    final on = d.date == _date;
                    return Semantics(
                      selected: on,
                      button: true,
                      label: d.label,
                      excludeSemantics: true,
                      child: Tap(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _date = d.date);
                          _load();
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 62,
                          decoration: BoxDecoration(
                            color: on ? c.ink : c.surface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: on ? c.ink : c.line),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              T(d.label.split(' ').first, size: 11, color: on ? c.bg : c.muted, maxLines: 1),
                              Text(
                                '${int.parse(d.date.substring(8))}',
                                style: TextStyle(
                                  fontFamily: Fonts.score,
                                  fontFeatures: Fonts.tabular,
                                  fontSize: 22,
                                  height: 1.1,
                                  color: on ? (c.dark ? c.bg : c.accent) : c.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            for (final f in courts)
              Panel(
                children: [
                  if (courts.length > 1) T(f.name, weight: FontWeight.w700),
                  if (!data.day.any((b) => b.fieldId == f.id)) T(st('venueDashboard.free'), muted: true),
                  for (final b in data.day.where((b) => b.fieldId == f.id))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: b.status == 'requested' ? c.warning.withValues(alpha: 0.08) : c.surface2,
                        borderRadius: BorderRadius.circular(12),
                        border: b.status == 'requested' ? Border.all(color: c.warning.withValues(alpha: 0.6)) : null,
                      ),
                      child: Row(
                        children: [
                          T('${formatTime(b.startsAt)} – ${formatTime(b.endsAt)}', weight: FontWeight.w700, size: 13),
                          const SizedBox(width: 8),
                          Expanded(
                            child: T(
                              [
                                b.kind == 'block' ? st('venueDashboard.blocked') : (b.requester ?? b.customerName ?? st('venueDashboard.walkIn')),
                                if (b.status == 'requested') st('venueDashboard.held'),
                              ].join(' · '),
                              muted: true,
                              size: 13,
                              maxLines: 2,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            for (final b in data.day.where((b) => b.status != 'requested')) row(b),
          ],
        ),
        if (courts.isNotEmpty) ...[
          const SizedBox(height: 22),
          Section(
            title: st('venueDashboard.manualBooking'),
            children: [
              Panel(
                gap: 12,
                children: [
                  if (courts.length > 1)
                    Select<String>(
                      label: st('venueDashboard.field'),
                      options: [for (final f in courts) (f.id, f.name)],
                      value: _field,
                      onChanged: (v) => setState(() => _field = v),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Select<String>(
                          label: st('venueDashboard.start'),
                          options: _timeOptions,
                          value: _time,
                          wheel: true,
                          onChanged: (v) => setState(() => _time = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Select<int>(
                          label: st('venueDashboard.duration'),
                          options: [
                            for (final d in const [30, 60, 90, 120, 180, 240]) (d, st('venueDashboard.minutes', {'count': d})),
                          ],
                          value: _duration,
                          wheel: true,
                          onChanged: (v) => setState(() => _duration = v),
                        ),
                      ),
                    ],
                  ),
                  Segmented<String>(
                    options: [('manual', st('venueDashboard.kindManual')), ('block', st('venueDashboard.kindBlock'))],
                    value: _kind,
                    onChanged: (v) => setState(() => _kind = v),
                  ),
                  if (_kind == 'manual') Field(label: st('venueDashboard.customerName'), controller: _name, maxLength: 100),
                  Field(
                    label: st('venueDashboard.priceOverride'),
                    hint: st('venueDashboard.priceOverrideHint'),
                    controller: _price,
                    keyboardType: TextInputType.number,
                    maxLength: 9,
                    formatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                  PrimaryButton(
                    label: st('venueDashboard.record'),
                    onPressed: _field.isEmpty
                        ? null
                        : () => _run(
                            () => VenueActions.manual(
                              _field,
                              start: '$_date $_time',
                              duration: _duration,
                              kind: _kind,
                              customerName: _kind == 'manual' && _name.text.trim().isNotEmpty ? _name.text.trim() : null,
                              price: int.tryParse(_price.text),
                            ),
                            _kind == 'block' ? 'time_blocked' : 'booking_recorded',
                          ),
                  ),
                ],
              ),
            ],
          ),
        ],
        if (past != null) ...[
          const SizedBox(height: 22),
          Section(
            title: st('venueDashboard.pastBookings'),
            action: widget.canManage && past.rows.any((b) => b.removable())
                ? SmallButton(icon: PhBold.trash, label: st('bookings.clear'), tone: ButtonTone.danger, onTap: _clearPast)
                : null,
            children: [
              if (past.rows.isEmpty) T(st('venueDashboard.noPast'), muted: true),
              for (final b in past.rows) row(b),
              if (past.more)
                WideButton(
                  icon: PhBold.caretDown,
                  label: st('venueDashboard.morePast'),
                  onTap: () {
                    _pastShown += _pastStep;
                    _loadPast();
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// One booking, for the venue's staff: answer it, the deposit, the outcome,
/// cancelling, the customer's chat.
class StaffRow extends StatelessWidget {
  const StaffRow({super.key, required this.booking, this.conversation, required this.act, this.onDelete, this.now});

  final StaffBooking booking;

  /// Deletes it from the venue's records once it is over (the owner and managers).
  final VoidCallback? onDelete;
  final String? conversation;
  final StaffAct act;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final b = booking;
    final at = now ?? DateTime.now();
    final started = !DateTime.parse(b.startsAt).isAfter(at);
    final ended = !DateTime.parse(b.endsAt).isAfter(at);
    final deposit = b.depositAmount != null ? formatPrice(b.depositAmount!, b.currency) : null;
    final depositSent = b.depositStatus == 'reported' || b.depositStatus == 'received';
    final showDeposit = b.depositStatus != null && (b.depositStatus != 'pending' || b.status == 'requested');
    final withDeposit = b.depositStatus != null;
    return Panel(
      gap: 8,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PersonTap(
              id: b.kind == 'block' ? null : b.requesterId,
              name: b.requester ?? '',
              child: T(
                b.kind == 'block' ? st('bookings.blocked') : (b.requester ?? b.customerName ?? st('bookings.walkIn')),
                weight: FontWeight.w700,
                size: 16,
              ),
            ),
            Tag(
              st('bookings.status.${b.status}'),
              tone: switch (b.status) {
                'confirmed' => c.success,
                'requested' => c.warning,
                'rejected' || 'no_show' => c.danger,
                _ => null,
              },
            ),
            if (showDeposit) Tag(st('bookings.depositStatus.${b.depositStatus}'), tone: c.info),
            if (b.kind != 'customer') Tag(st('bookings.kind.${b.kind}')),
            if (b.matchId != null)
              Tap(
                onTap: () => context.push('/match/${b.matchId}'),
                child: Tag(st('bookings.linkedMatch'), tone: c.info),
              ),
          ],
        ),
        Facts([
          (PhRegular.clock, '${formatDateTime(b.startsAt)} – ${formatTime(b.endsAt)}'),
          if (b.field != null) (PhRegular.court, b.field!),
          if (b.kind != 'block') (PhRegular.money, formatPrice(b.price, b.currency)),
          if (deposit != null && showDeposit) (PhRegular.receipt, st('bookings.depositAmount', {'amount': deposit})),
        ]),
        if (b.status == 'requested' && b.depositStatus == 'pending' && b.expiresAt != null)
          T(st('bookings.staffPending', {'amount': deposit ?? '', 'time': formatTime(b.expiresAt!)})),
        if (b.status == 'requested' && b.depositStatus == 'reported')
          T(st('bookings.staffReported', {'reference': b.depositReference ?? ''}), weight: FontWeight.w600, color: c.accentText),
        // The site read the receipt and something didn't match the booking: the staff check before confirming.
        if (b.status == 'requested' && b.depositStatus == 'reported' && b.depositCheck == 'flagged') _FlaggedReceipt(notes: b.depositCheckNotes),
        if (b.depositStatus == 'reported' || b.depositStatus == 'received')
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SmallButton(icon: PhBold.receipt, label: 'عرض صورة الوصل', onTap: () => _showReceipt(context, b.id)),
          ),
        if (b.customerNote != null && b.customerNote!.isNotEmpty) T(b.customerNote!),
        if (b.decisionNote == 'slot_taken')
          T(st('bookings.slotTaken'), muted: true)
        else if (b.decisionNote == 'deposit_not_received')
          T(st('bookings.depositNotReceivedNote'), muted: true)
        else if (b.decisionNote != null && b.decisionNote!.isNotEmpty)
          T(b.decisionNote!, muted: true),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (b.status == 'requested' && !started) ...[
              SmallButton(
                icon: PhBold.check,
                label: withDeposit ? st('bookings.depositReceived') : st('bookings.approve'),
                tone: ButtonTone.accent,
                onTap: () => act(() => VenueActions.decide(b.id, true), withDeposit ? 'deposit_recorded' : 'booking_approved'),
              ),
              SmallButton(
                icon: PhBold.x,
                label: withDeposit ? st('bookings.depositMissing') : st('bookings.reject'),
                tone: ButtonTone.danger,
                onTap: () async {
                  final note = await askText(
                    context,
                    title: withDeposit ? st('bookings.depositMissingTitle') : st('bookings.rejectTitle'),
                    label: st('bookings.rejectReason'),
                    hint: withDeposit ? st('bookings.depositMissingNote') : null,
                    saveLabel: withDeposit ? st('bookings.depositMissing') : st('bookings.reject'),
                  );
                  if (note != null) await act(() => VenueActions.decide(b.id, false, note), 'booking_rejected');
                },
              ),
            ],
            if (b.depositStatus == 'refund_due')
              SmallButton(icon: PhFill.money, label: st('bookings.markRefunded'), onTap: () => act(() => VenueActions.refunded(b.id), 'deposit_refunded')),
            if (['confirmed', 'completed', 'no_show'].contains(b.status) && started && b.kind != 'block') ...[
              SmallButton(icon: PhBold.check, label: st('bookings.markCompleted'), onTap: () => act(() => VenueActions.outcome(b.id, 'completed'), 'saved')),
              SmallButton(icon: PhBold.prohibit, label: st('bookings.markNoShow'), onTap: () => act(() => VenueActions.outcome(b.id, 'no_show'), 'saved')),
            ],
            if ((b.status == 'requested' || b.status == 'confirmed') && !ended)
              SmallButton(
                icon: PhBold.trash,
                label: st('bookings.cancel'),
                tone: ButtonTone.danger,
                onTap: () async {
                  final reason = await askText(
                    context,
                    title: st('bookings.cancelTitle'),
                    label: st('bookings.reason'),
                    hint: depositSent ? st('bookings.cancelStaffRefundNote', {'amount': deposit ?? ''}) : st('bookings.cancelStaffNote'),
                    saveLabel: st('bookings.cancel'),
                  );
                  if (reason != null) await act(() => VenueActions.cancel(b.id, reason), 'booking_cancelled');
                },
              ),
            if (conversation != null) SmallButton(icon: PhBold.chatCircle, label: st('bookings.message'), onTap: () => context.push('/chat/$conversation')),
            if (onDelete != null && b.removable(now))
              SmallButton(
                icon: PhBold.trash,
                label: st('bookings.delete'),
                onTap: () async {
                  final ok = await confirmDialog(
                    context,
                    title: st('bookings.deleteTitle'),
                    body: st('bookings.deleteVenueNote'),
                    confirm: st('bookings.delete'),
                    destructive: true,
                  );
                  if (ok) onDelete!();
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// Courts: each one's details and its prices by day and time.
class _FieldsTab extends StatefulWidget {
  const _FieldsTab({required this.venue, required this.act});

  final ManagedVenue venue;
  final StaffAct act;

  @override
  State<_FieldsTab> createState() => _FieldsTabState();
}

class _FieldsTabState extends State<_FieldsTab> {
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    final v = widget.venue;
    final single = v.fields.length <= 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (v.fields.isEmpty)
          Panel(
            children: [
              T(st('venueDashboard.addField'), weight: FontWeight.w700, size: 16),
              _FieldForm(key: const ValueKey('new0'), venueId: v.id, act: widget.act),
            ],
          ),
        for (final f in v.fields) ...[
          Panel(
            gap: 14,
            children: [
              if (!single || !f.active)
                Row(
                  children: [
                    if (!single) Expanded(child: T(f.name, weight: FontWeight.w700, size: 16)),
                    if (!f.active) Tag(st('venueDashboard.inactive')),
                  ],
                ),
              _FieldForm(key: ValueKey('f${f.id}'), venueId: v.id, field: f, single: single, act: widget.act),
              _PricingForm(key: ValueKey('p${f.id}'), field: f, act: widget.act),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (v.fields.isNotEmpty)
          single && !_more
              ? WideButton(icon: PhBold.plus, label: st('venueDashboard.moreCourts'), onTap: () => setState(() => _more = true))
              : Panel(
                  children: [
                    T(st('venueDashboard.addField'), weight: FontWeight.w700, size: 16),
                    _FieldForm(key: ValueKey('new${v.fields.length}'), venueId: v.id, act: widget.act),
                  ],
                ),
      ],
    );
  }
}

class _FieldForm extends StatefulWidget {
  const _FieldForm({super.key, required this.venueId, this.field, this.single = false, required this.act});

  final String venueId;
  final ManagedField? field;
  final bool single;
  final StaffAct act;

  @override
  State<_FieldForm> createState() => _FieldFormState();
}

class _FieldFormState extends State<_FieldForm> {
  late final _name = TextEditingController(text: widget.field?.name);
  late final _price = TextEditingController(text: widget.field == null ? '' : '${widget.field!.price.round()}');
  late String _surface = widget.field?.surface ?? 'artificial_turf';
  late Set<String> _formats = {...?widget.field?.formats};
  late bool _covered = widget.field?.covered ?? false;
  late bool _lights = widget.field?.lights ?? true;
  late bool _active = widget.field?.active ?? true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    _price.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final f = widget.field;
    await widget.act(
      () => VenueActions.upsertField(
        widget.venueId,
        id: f?.id,
        name: widget.single && f != null ? f.name : _name.text.trim(),
        surface: _surface,
        formats: venueFormats.where(_formats.contains).toList(),
        covered: _covered,
        lights: _lights,
        price: int.tryParse(_price.text) ?? 0,
        active: _active,
      ),
      'field_saved',
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.field != null;
    final ready = _price.text.isNotEmpty && (widget.single || _name.text.trim().isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.single) ...[Field(label: st('venueDashboard.fieldName'), controller: _name, maxLength: 60), const SizedBox(height: 12)],
        Field(
          label: st('venueDashboard.pricePerHour'),
          hint: st('venueDashboard.currencyHint'),
          controller: _price,
          keyboardType: TextInputType.number,
          maxLength: 9,
          formatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        const SizedBox(height: 12),
        CourtChoices(
          surface: _surface,
          formats: _formats,
          covered: _covered,
          lights: _lights,
          onSurface: (v) => setState(() => _surface = v),
          onFormats: (v) => setState(() => _formats = v),
          onCovered: (v) => setState(() => _covered = v),
          onLights: (v) => setState(() => _lights = v),
        ),
        if (editing) SwitchRow(label: st('venueDashboard.active'), value: _active, onChanged: (v) => setState(() => _active = v), divider: true),
        const SizedBox(height: 12),
        PrimaryButton(label: editing ? st('venueDashboard.saveField') : st('venueDashboard.addField'), busy: _busy, onPressed: ready && !_busy ? _save : null),
      ],
    );
  }
}

/// Up to six price rules for a court (days, from, to, price); an empty
/// price drops the rule.
class _PricingForm extends StatefulWidget {
  const _PricingForm({super.key, required this.field, required this.act});

  final ManagedField field;
  final StaffAct act;

  @override
  State<_PricingForm> createState() => _PricingFormState();
}

class _RuleDraft {
  _RuleDraft({required this.days, required this.start, required this.end, required String price}) : price = TextEditingController(text: price);

  Set<int> days;
  String start, end;
  final TextEditingController price;
}

class _PricingFormState extends State<_PricingForm> {
  bool _open = false;
  late final List<_RuleDraft> _rules = [
    for (final r in widget.field.rules) _RuleDraft(days: {...r.weekdays}, start: r.start, end: r.end, price: '${r.price.round()}'),
    for (var i = widget.field.rules.length; i < 3; i++) _RuleDraft(days: {}, start: '18:00', end: '00:00', price: ''),
  ].take(6).toList();

  @override
  void dispose() {
    for (final r in _rules) {
      r.price.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _open,
            child: Tap(
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(PhFill.money, size: 18, color: c.accentText),
                    const SizedBox(width: 8),
                    Expanded(child: T(st('venueDashboard.pricingRules', {'count': widget.field.rules.length}), weight: FontWeight.w700)),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(PhRegular.caretDown, size: 16, color: c.muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open) ...[
            const SizedBox(height: 6),
            for (final (i, r) in _rules.indexed) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    T(st('venueDashboard.rule', {'n': i + 1}), muted: true, size: 12),
                    const SizedBox(height: 8),
                    Choice<int>(
                      multiple: true,
                      options: [for (final d in _week) (d, _days[d])],
                      selected: r.days,
                      onChanged: (v) => setState(() => r.days = v),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Select<String>(
                            label: st('venueDashboard.from'),
                            options: _timeOptions,
                            value: r.start,
                            wheel: true,
                            onChanged: (v) => setState(() => r.start = v),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Select<String>(
                            label: st('venueDashboard.to'),
                            options: _timeOptions,
                            value: r.end,
                            wheel: true,
                            onChanged: (v) => setState(() => r.end = v),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Field(
                      label: st('venueDashboard.pricePerHour'),
                      controller: r.price,
                      keyboardType: TextInputType.number,
                      maxLength: 9,
                      formatters: [FilteringTextInputFormatter.digitsOnly],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            PrimaryButton(
              label: st('venueDashboard.savePricing'),
              onPressed: () {
                FocusScope.of(context).unfocus();
                widget.act(
                  () => VenueActions.pricing(widget.field.id, [
                    for (final r in _rules)
                      if (r.price.text.isNotEmpty && r.days.isNotEmpty && r.start != r.end)
                        ManagedRule(weekdays: _week.where(r.days.contains).toList(), start: r.start, end: r.end, price: int.parse(r.price.text)),
                  ]),
                  'pricing_saved',
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// Each day open or closed, with its hours (closing earlier than opening
/// means after midnight).
class _HoursTab extends StatefulWidget {
  const _HoursTab({required this.venue, required this.act});

  final ManagedVenue venue;
  final StaffAct act;

  @override
  State<_HoursTab> createState() => _HoursTabState();
}

class _HoursTabState extends State<_HoursTab> {
  late final Map<int, ({bool open, String opens, String closes})> _hours = {
    for (final d in _week)
      d: () {
        final h = widget.venue.hours.where((x) => x.weekday == d).firstOrNull;
        return (open: h != null, opens: h?.opens ?? '08:00', closes: h?.closes ?? '00:00');
      }(),
  };
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Panel(
      gap: 12,
      children: [
        for (final d in _week)
          Container(
            padding: EdgeInsets.only(top: d == _week.first ? 0 : 10),
            decoration: BoxDecoration(
              border: d == _week.first ? null : Border(top: BorderSide(color: c.line)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchRow(
                  label: _dayName(d),
                  value: _hours[d]!.open,
                  onChanged: (v) => setState(() => _hours[d] = (open: v, opens: _hours[d]!.opens, closes: _hours[d]!.closes)),
                ),
                if (_hours[d]!.open)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Select<String>(
                          label: st('venueDashboard.opensOn', {'day': _dayName(d)}),
                          options: _timeOptions,
                          value: _hours[d]!.opens,
                          wheel: true,
                          onChanged: (v) => setState(() => _hours[d] = (open: true, opens: v, closes: _hours[d]!.closes)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Select<String>(
                          label: st('venueDashboard.closesOn', {'day': _dayName(d)}),
                          options: _timeOptions,
                          value: _hours[d]!.closes,
                          wheel: true,
                          onChanged: (v) => setState(() => _hours[d] = (open: true, opens: _hours[d]!.opens, closes: v)),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SmallButton(
            icon: PhBold.copy,
            label: st('venueDashboard.sameHours', {'day': _dayName(_week.first)}),
            onTap: () => setState(() {
              final first = _hours[_week.first]!;
              for (final d in _week) {
                _hours[d] = first;
              }
            }),
          ),
        ),
        PrimaryButton(
          label: st('venueDashboard.saveHours'),
          busy: _busy,
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  await widget.act(
                    () => VenueActions.hours(widget.venue.id, [
                      for (final d in _week)
                        if (_hours[d]!.open) (weekday: d, opens: _hours[d]!.opens, closes: _hours[d]!.closes),
                    ]),
                    'hours_saved',
                  );
                  if (mounted) setState(() => _busy = false);
                },
        ),
      ],
    );
  }
}

String _dayName(int d) => _days[d];

/// The deposit, the photos, and the venue's details and booking settings.
class _ProfileTab extends StatefulWidget {
  const _ProfileTab({super.key, required this.venue, required this.deposit, required this.act, required this.reload, required this.say});

  final ManagedVenue venue;
  final num deposit;
  final StaffAct act;
  final Future<void> Function() reload;
  final void Function(Tone, String) say;

  @override
  State<_ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<_ProfileTab> {
  late final _instructions = TextEditingController(text: widget.venue.depositInstructions);
  late bool _asCover = widget.venue.coverPath == null;
  bool _uploading = false, _busy = false;
  final _form = GlobalKey<VenueFormState>();
  final _methods = GlobalKey<DepositMethodsEditorState>();
  (VenueInput, VenueFormExtra)? _filled;

  /// The tab's one save: the venue's details and booking settings, the
  /// deposit instructions and the ways to receive the deposit, together.
  Future<void> _saveAll() async {
    final form = _form.currentState;
    if (form == null) return;
    if (!form.valid) return widget.say(Tone.danger, 'اكتب اسم الملعب واختر المدينة.');
    _filled = null;
    form.submit();
    final filled = _filled;
    if (filled == null) return;
    final (input, extra) = filled;
    setState(() => _busy = true);
    await widget.act(() async {
      await VenueActions.update(widget.venue.id, input, extra.settings!);
      await VenueActions.deposit(widget.venue.id, _instructions.text.trim());
      await _methods.currentState?.save();
    }, 'venue_saved');
    if (mounted) setState(() => _busy = false);
  }

  @override
  void dispose() {
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _upload(ImageSource source) async {
    final picked = await pickPicture(source, max: 1920);
    if (picked == null || !mounted) return;
    setState(() => _uploading = true);
    final res = await siteUpload('/api/app/venue-image', field: 'image', file: picked, fields: {'venue_id': widget.venue.id, 'as_cover': _asCover ? '1' : '0'});
    if (!mounted) return;
    setState(() => _uploading = false);
    if (!res.ok) return widget.say(Tone.danger, errorText(res.error));
    HapticFeedback.mediumImpact();
    widget.say(Tone.success, st('success.image_uploaded'));
    await widget.reload();
  }

  Future<void> _remove(String imageId) async {
    final ok = await confirmDialog(
      context,
      title: st('venueDashboard.removePhoto'),
      confirm: st('venueDashboard.removePhoto'),
      cancel: st('messages.cancel'),
      destructive: true,
    );
    if (!ok) return;
    final res = await siteUpload('/api/app/venue-image', field: 'image', fields: {'image_id': imageId});
    if (!res.ok) return widget.say(Tone.danger, errorText(res.error));
    widget.say(Tone.success, st('success.image_removed'));
    await widget.reload();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final v = widget.venue;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Widget photo(String path, {bool cover = false}) => ClipRSuperellipse(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: Container(
          decoration: BoxDecoration(
            color: c.surface2,
            border: Border.all(color: cover ? c.accent : c.line, width: cover ? 2 : 1),
            borderRadius: BorderRadius.circular(16),
          ),
          child: CachedNetworkImage(
            imageUrl: publicUrl('venue-images', path) ?? '',
            fit: BoxFit.cover,
            memCacheWidth: (240 * dpr).round(),
            fadeInDuration: const Duration(milliseconds: 150),
            errorWidget: (_, _, _) => Icon(PhFill.image, color: c.faint),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Section(
          title: st('venueDashboard.photos'),
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 560 ? 3 : 2;
                final w = (box.maxWidth - 10 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    if (v.coverPath != null)
                      SizedBox(
                        width: w,
                        child: Stack(
                          children: [
                            photo(v.coverPath!, cover: true),
                            PositionedDirectional(top: 6, start: 6, child: Tag(st('venueDashboard.cover'), tone: c.accentText)),
                          ],
                        ),
                      ),
                    for (final img in v.images)
                      SizedBox(
                        width: w,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            photo(img.path),
                            const SizedBox(height: 4),
                            SmallButton(icon: PhBold.trash, label: st('venueDashboard.removePhoto'), tone: ButtonTone.danger, onTap: () => _remove(img.id)),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
            Panel(
              children: [
                T(st('venueDashboard.uploadPhoto'), weight: FontWeight.w700),
                SwitchRow(label: st('venueDashboard.useAsCover'), value: _asCover, onChanged: (v) => setState(() => _asCover = v)),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SmallButton(icon: PhFill.images, label: 'المعرض', busy: _uploading, onTap: _uploading ? null : () => _upload(ImageSource.gallery)),
                    SmallButton(icon: PhFill.camera, label: 'الكاميرا', onTap: _uploading ? null : () => _upload(ImageSource.camera)),
                  ],
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 22),
        Section(
          title: st('venueDashboard.depositTitle'),
          children: [
            Panel(
              children: [
                Field(label: st('venueDashboard.depositTitle'), controller: _instructions, lines: 3, maxLength: 500, keyboardType: TextInputType.multiline),
              ],
            ),
            const SizedBox(height: 12),
            DepositMethodsEditor(key: _methods, venueId: v.id),
          ],
        ),
        const SizedBox(height: 22),
        Section(
          title: st('venueDashboard.details'),
          children: [
            VenueForm(
              key: _form,
              showSubmit: false,
              initial: VenueInput(
                name: v.name,
                cityId: v.cityId,
                areaId: v.areaId,
                description: v.description,
                address: v.address,
                latitude: v.latitude?.toDouble(),
                longitude: v.longitude?.toDouble(),
                phone: v.phone,
                whatsapp: v.whatsapp,
                facilities: v.facilities,
              ),
              settings: BookingSettings(
                autoConfirm: v.autoConfirm,
                bufferMinutes: v.bufferMinutes,
                minNoticeMinutes: v.minNoticeMinutes,
                maxAdvanceDays: v.maxAdvanceDays,
                cancellationDeadlineHours: v.cancellationDeadlineHours,
                cancellationPolicy: v.cancellationPolicy,
              ),
              busy: _busy,
              onSubmit: (input, extra) => _filled = (input, extra),
            ),
          ],
        ),
        const SizedBox(height: 22),
        PrimaryButton(label: 'حفظ التغييرات', busy: _busy, onPressed: _busy ? null : _saveAll),
      ],
    );
  }
}

/// The staff: owner, managers (settings and bookings) and staff (bookings);
/// the owner adds and removes.
class _StaffTab extends StatefulWidget {
  const _StaffTab({required this.venueId, required this.owner, required this.act, this.tick});

  final String venueId;
  final bool owner;
  final StaffAct act;

  /// The dashboard's live changes.
  final ValueListenable<int>? tick;

  @override
  State<_StaffTab> createState() => _StaffTabState();
}

class _StaffTabState extends State<_StaffTab> {
  List<({String userId, String role, String name, String? avatar})>? _staff;
  bool _failed = false;
  final _q = TextEditingController();
  List<({String id, String name})>? _found;
  String _role = 'staff';

  @override
  void initState() {
    super.initState();
    _load();
    widget.tick?.addListener(_load);
  }

  @override
  void dispose() {
    widget.tick?.removeListener(_load);
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await venueStaff(widget.venueId);
      if (mounted) {
        setState(() {
          _staff = s;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted && _staff == null) setState(() => _failed = true);
    }
  }

  Future<void> _search() async {
    try {
      final found = await searchMembers(_q.text, {...?_staff?.map((s) => s.userId)});
      if (mounted) setState(() => _found = found);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final staff = _staff;
    if (staff == null && _failed) {
      return LoadFailed(
        onRetry: () {
          setState(() => _failed = false);
          _load();
        },
      );
    }
    if (staff == null) return const Skeleton(height: 160, radius: 22);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: c.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, s) in staff.indexed)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                  ),
                  child: WithButtons(
                    min: 190,
                    buttons: [
                      if (widget.owner && s.role != 'owner')
                        SmallButton(
                          icon: PhBold.userMinus,
                          label: st('venueDashboard.remove'),
                          tone: ButtonTone.danger,
                          onTap: () async {
                            final ok = await confirmDialog(
                              context,
                              title: st('venueDashboard.removeStaff'),
                              confirm: st('venueDashboard.remove'),
                              cancel: st('messages.cancel'),
                              destructive: true,
                            );
                            if (ok && await widget.act(() => VenueActions.removeStaff(widget.venueId, s.userId), 'staff_removed')) await _load();
                          },
                        ),
                    ],
                    child: PersonTap(
                      id: s.userId,
                      name: s.name,
                      child: Row(
                        children: [
                          Avatar(name: s.name, url: publicUrl('avatars', s.avatar), size: 36),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Ends(
                              runGap: 4,
                              start: T(s.name, maxLines: 2),
                              end: Tag(st('venueDashboard.role.${s.role}'), tone: s.role == 'owner' ? c.accentText : null),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (widget.owner) ...[
          const SizedBox(height: 14),
          Panel(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Field(label: st('venueDashboard.searchPeople'), controller: _q, action: TextInputAction.search, onSubmitted: (_) => _search()),
                  ),
                  const SizedBox(width: 8),
                  SmallButton(icon: PhBold.magnifyingGlass, label: st('venueDashboard.search'), onTap: _search),
                ],
              ),
              Segmented<String>(
                options: [('staff', st('venueDashboard.role.staff')), ('manager', st('venueDashboard.role.manager'))],
                value: _role,
                onChanged: (v) => setState(() => _role = v),
              ),
              for (final p in _found ?? const <({String id, String name})>[])
                WithButtons(
                  buttons: [
                    SmallButton(
                      icon: PhBold.userPlus,
                      label: st('venueDashboard.addStaff'),
                      tone: ButtonTone.accent,
                      onTap: () async {
                        if (await widget.act(() => VenueActions.addStaff(widget.venueId, p.id, _role), 'staff_saved')) {
                          setState(() => _found = _found?.where((x) => x.id != p.id).toList());
                          await _load();
                        }
                      },
                    ),
                  ],
                  child: PersonTap(id: p.id, name: p.name, child: T(p.name, maxLines: 2)),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The last 30 days in numbers.
class _ReportsTab extends StatefulWidget {
  const _ReportsTab({required this.venueId, required this.currency});

  final String venueId, currency;

  @override
  State<_ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends State<_ReportsTab> {
  VenueReport? _r;

  @override
  void initState() {
    super.initState();
    venueReport(widget.venueId).then((r) => mounted ? setState(() => _r = r) : null, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final r = _r;
    if (r == null) return const Skeleton(height: 200, radius: 22);
    final stats = [
      ('${r.requests}', 'requests'),
      ('${r.confirmed}', 'confirmed'),
      ('${r.rejected}', 'rejected'),
      ('${r.cancelled}', 'cancelled'),
      ('${r.hours}', 'hours'),
      ('${r.noShowRate}%', 'noShowRate'),
    ];
    return Rise(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          T(st('venueDashboard.reportPeriod'), muted: true),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth >= 560 ? 3 : 2;
              final w = (box.maxWidth - 8 * (columns - 1)) / columns;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, key) in stats)
                    Container(
                      width: w,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: c.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            value,
                            style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 28, height: 1.1, color: c.ink),
                          ),
                          T(st('venueDashboard.stat.$key'), muted: true, size: 12, maxLines: 2),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Panel(
            gap: 4,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  formatPrice(r.value, widget.currency),
                  style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 30, color: c.ink),
                ),
              ),
              T(st('venueDashboard.stat.value'), weight: FontWeight.w600),
            ],
          ),
        ],
      ),
    );
  }
}

/// The member's screenshot of the transfer, whole (only staff and the member can open it).
Future<void> _showReceipt(BuildContext context, String bookingId) async {
  final url = await bookingReceiptUrl(bookingId);
  if (!context.mounted) return;
  if (url == null) return showToast(context, 'لم يرفع صورة للوصل، أرسل رقم العملية فقط.');
  openImage(context, url);
}

/// A deposit receipt the site read and found something off in (the amount, the
/// recipient, the date): the staff see why, and check their wallet before confirming.
class _FlaggedReceipt extends StatelessWidget {
  const _FlaggedReceipt({required this.notes});

  final List<String> notes;

  static const _known = ['amount_low', 'recipient_not_found', 'date_old', 'date_future'];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reasons = _known.where(notes.contains);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.warning.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(
            spacing: 6,
            children: [
              Icon(PhBold.warningCircle, size: 18, color: c.warning),
              Expanded(child: T(st('bookings.checkFlagged'), weight: FontWeight.w700)),
            ],
          ),
          for (final r in reasons) T('• ${st('bookings.checkReasons.$r')}', size: 14),
          T(st('bookings.checkNote'), size: 13, muted: true),
        ],
      ),
    );
  }
}
