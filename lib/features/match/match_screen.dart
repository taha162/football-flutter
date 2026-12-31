import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../../core/live.dart';
import '../../core/share.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/match_board.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/live_match.dart' show livePhase;
import '../../data/match_detail.dart';
import '../../data/rating.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/bits.dart';
import '../../ui/celebration.dart';
import '../../ui/fading_header.dart';
import '../../ui/glass.dart';
import '../../ui/form.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/person.dart';
import '../../ui/score.dart';
import '../../ui/match_card.dart' show night;
import 'live_board.dart';
import 'lock_screen_button.dart';
import 'rate_match.dart';

const positions = ['goalkeeper', 'defender', 'midfielder', 'forward'];

IconData positionIcon(String? p) => switch (p) {
  'goalkeeper' => PhFill.shield,
  'defender' => PhFill.strategy,
  'midfielder' => PhFill.personSimpleRun,
  'forward' => PhFill.lightning,
  _ => PhFill.usersThree,
};

/// What the member can do from the bar at the bottom, worked out from their
/// place in the match (the same order as the site's page).
sealed class MainAction {
  const MainAction();
}

class ActionButton extends MainAction {
  const ActionButton(this.kind, this.label, {this.ghost = false});

  /// chat, withdraw, leaveWaitlist, accept, onboarding, join.
  final String kind;
  final String label;
  final bool ghost;
}

class ActionNote extends MainAction {
  const ActionNote(this.text);

  final String text;
}

MainAction? mainActionFor(MatchPage page, {required String me, required bool onboarded, DateTime? now}) {
  final m = page.match;
  final joinable = m.joinableStatus && !m.started(now);
  final isIn = page.myParticipant?.status == 'confirmed';
  if (isIn) return page.conversationId != null ? ActionButton('chat', st('matchDetail.chat')) : null;
  if (page.myParticipant?.status == 'pending') return ActionButton('withdraw', st('matchDetail.withdrawRequest'), ghost: true);
  if (page.waitlistPosition != null) return ActionButton('leaveWaitlist', st('matchDetail.leaveWaitlist'), ghost: true);
  if (page.invitationId != null && joinable) return ActionButton('accept', st('matchDetail.acceptInvitation'));
  if (!joinable) {
    final status = m.over(now) ? 'completed' : m.status;
    return m.active || status == 'completed' ? ActionNote(st('matchDetail.notJoinable', {'status': st('matchDetail.statusLabel.$status')})) : null;
  }
  if (!onboarded) return ActionButton('onboarding', st('matchDetail.completeProfile'));
  if (m.joinPolicy == 'invite_only' && m.matchType != 'team_vs_team') return ActionNote(st('matchDetail.inviteOnly'));
  if (!page.isOrganizer || !page.roster.any((r) => r.userId == me)) {
    final label = m.openSlots > 0 ? (m.joinPolicy == 'approval' ? st('matchDetail.requestToJoin') : st('matchDetail.join')) : st('matchDetail.joinWaitlist');
    return ActionButton('join', label);
  }
  return null;
}

final matchPageProvider = FutureProvider.autoDispose.family<MatchPage?, String>((ref, id) {
  final me = ref.watch(authProvider.select((a) => a.userId));
  if (me == null) throw StateError('signed out');
  return loadMatchPage(id, me);
});

/// A match, everything the site's page has for a member: the board at the
/// top, the facts, the member's place in it (join, a request, the waiting
/// list, an invitation, leaving), the cost, the rules, the result and the
/// scorers, the players, and the organizer's main tools. The main action
/// stays at the bottom of the screen.
class MatchScreen extends ConsumerStatefulWidget {
  const MatchScreen({super.key, required this.id, this.invite});

  final String id;

  /// The code of the match's invite link this page was opened with.
  final String? invite;

  @override
  ConsumerState<MatchScreen> createState() => _MatchScreenState();
}

class _MatchScreenState extends ConsumerState<MatchScreen> {
  String? _busy;
  ({Tone tone, String text})? _notice;

  Future<void> _reload() => ref.refresh(matchPageProvider(widget.id).future);

  /// The match's link; for a private or invite-only match its organizer
  /// shares an invite link: whoever opens it is invited (…0058).
  Future<void> _share(BuildContext context, MatchPage page) async {
    final m = page.match;
    var path = '/matches/${m.id}';
    if (page.isOrganizer && (m.visibility == 'private' || m.joinPolicy == 'invite_only' || m.matchType == 'private')) {
      try {
        final code = await Supabase.instance.client.rpc('match_invite_code', params: {'p_match_id': m.id});
        if (code is String && RegExp(r'^[0-9a-f]{32}$').hasMatch(code)) path = '$path?invite=$code';
      } catch (_) {
        // Before the site's update: the plain link.
      }
    }
    if (context.mounted) await shareLink(context, path: path, title: m.title);
  }

  /// Read again only when the match or its players change (a join, a leave,
  /// the organizer's edit), as the database says.
  late final LiveTopic _live = LiveTopic('match:${widget.id}', () {
    if (mounted) ref.invalidate(matchPageProvider(widget.id));
  });

  @override
  void initState() {
    super.initState();
    _live;
    final code = widget.invite;
    if (code != null) unawaited(_acceptInvite(code));
  }

  /// Opened from a match's invite link: the member is invited (as if by
  /// name), then sees the match and can join it.
  Future<void> _acceptInvite(String code) async {
    try {
      await Supabase.instance.client.rpc('accept_match_invite_link', params: {'p_match_id': widget.id, 'p_code': code});
      if (mounted) ref.invalidate(matchPageProvider(widget.id));
    } catch (e) {
      if (!mounted) return;
      final codeOf = dbCode(e);
      // Before the site's update there is no such link: nothing to say.
      if (codeOf != 'generic') setState(() => _notice = (tone: Tone.danger, text: errorText(codeOf)));
    }
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  /// Runs an action, shows the site's message for it, and reloads the page.
  Future<void> _act(String key, Future<dynamic> Function() run, [String? success]) async {
    setState(() {
      _busy = key;
      _notice = null;
    });
    try {
      final data = await run();
      final result = data is Map ? data['result'] as String? : null;
      final textKey = result != null ? 'success.match_$result' : (success != null ? 'success.$success' : null);
      HapticFeedback.mediumImpact();
      if (key == 'join' && mounted) {
        // Joining is a moment of its own on the screen, not a line at the top.
        final joined = result == null || result == 'joined';
        unawaited(
          showCelebration(
            context,
            title: switch (result) {
              'pending' => 'أُرسل طلب انضمامك',
              'waitlisted' || 'full' => 'أنت في قائمة الانتظار',
              _ => 'أنت في المباراة!',
            },
            body: joined ? null : st(textKey ?? 'success.match_joined'),
            big: joined,
          ),
        );
      } else if (textKey != null && hasText(textKey)) {
        _notice = (tone: Tone.success, text: st(textKey));
      }
      await _reload();
    } catch (e) {
      HapticFeedback.heavyImpact();
      _notice = (tone: Tone.danger, text: errorText(dbCode(e)));
    }
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _pickPosition(MatchPage page, String mode) async {
    final m = page.match;
    final current = page.myParticipant?.position ?? ref.read(authProvider).profile?.positions.firstOrNull;
    final picked = await showSheet<({String? value})>(
      context,
      title: st('matchDetail.yourPosition'),
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in [if (mode != 'change') null, ...positions])
            SheetOption(
              icon: positionIcon(p),
              label: p == null ? st('matchDetail.anyPosition') : st('enums.position.$p'),
              selected: current == p,
              onTap: () => Navigator.of(context).pop((value: p)),
            ),
        ],
      ),
    );
    if (picked == null) return;
    final p = picked.value;
    switch (mode) {
      case 'join':
        await _act('join', () => MatchActions.join(m.id, p, waitlist: m.openSlots == 0));
      case 'accept':
        await _act('join', () => MatchActions.answerInvite(page.invitationId!, true, p));
      default:
        await _act('position', () => MatchActions.position(m.id, p!), 'saved');
    }
  }

  Future<void> _confirmLeave(MatchDetail m) async {
    final late = DateTime.now().isAfter(m.leaveDeadline);
    final ok = await confirmDialog(
      context,
      title: st('matchDetail.leaveTitle'),
      body: late ? st('matchDetail.leaveLateWarning') : st('matchDetail.leaveDescription'),
      confirm: st('matchDetail.leaveConfirm'),
      cancel: st('messages.cancel'),
      destructive: true,
    );
    if (ok) await _act('leave', () => MatchActions.leave(m.id), 'match_left');
  }

  void _onMain(MatchPage page, ActionButton a) {
    final m = page.match;
    switch (a.kind) {
      case 'chat':
        context.push('/chat/${page.conversationId}', extra: m.title);
      case 'withdraw':
        _act('leave', () => MatchActions.leave(m.id), 'request_withdrawn');
      case 'leaveWaitlist':
        _act('leave', () => MatchActions.leave(m.id), 'match_left_waitlist');
      case 'accept':
        _pickPosition(page, 'accept');
      case 'onboarding':
        context.push('/onboarding').then((_) => _reload());
      default:
        _pickPosition(page, 'join');
    }
  }

  bool _canLeave(MatchPage page) => page.myParticipant?.status == 'confirmed' && page.match.joinableStatus && !page.match.started();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final async = ref.watch(matchPageProvider(widget.id));
    final page = async.value;
    final top = MediaQuery.of(context).padding.top;

    Widget body;
    if (page == null && async.isLoading) {
      body = ListView(
        padding: EdgeInsets.fromLTRB(20, top + 60, 20, 20),
        children: const [
          Skeleton(height: 260, radius: 30),
          SizedBox(height: 16),
          Skeleton(height: 150, radius: 22),
          SizedBox(height: 16),
          Skeleton(height: 200, radius: 22),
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
                onPressed: _reload,
                child: T('أعد المحاولة', color: c.accentText, weight: FontWeight.w700),
              ),
            ],
          ),
        ),
      );
    } else if (page == null) {
      body = EmptyState(icon: PhFill.soccerBall, title: st('errors.match_not_found'));
    } else {
      body = _Page(page: page, busy: _busy, notice: _notice, onRefresh: _reload, onAct: _act);
    }

    final me = ref.watch(authProvider.select((a) => a.userId)) ?? '';
    final onboarded = ref.watch(authProvider.select((a) => a.profile?.onboarded ?? true));
    final main = page == null ? null : mainActionFor(page, me: me, onboarded: onboarded);

    // The page runs under the glass bar at the bottom; the top bar turns to
    // glass once the board has scrolled away.
    return FadingHeaderScaffold(
      darkTop: page != null,
      title: page?.match.title,
      actionsFor: (onDark) => [
        if (page != null)
          Builder(
            builder: (context) =>
                GlassIconButton(onDark: onDark, icon: PhBold.export, label: 'مشاركة', size: GlassBack.size, onTap: () => _share(context, page)),
          ),
      ],
      body: body,
      bottom: page == null || main == null
          ? null
          : _ActionBar(
              action: main,
              busy: _busy,
              onTap: (a) => _onMain(page, a),
              // In the match and it hasn't started: the position and leaving sit beside the chat.
              onPosition: _canLeave(page) ? () => _pickPosition(page, 'change') : null,
              onLeave: _canLeave(page) ? () => _confirmLeave(page.match) : null,
              // To the venue, in the phone's maps app.
              onDirections: page.match.point == null ? null : () => openDirections(context, page.match.point!.lat, page.match.point!.lng),
            ),
    );
  }
}

class _Page extends ConsumerWidget {
  const _Page({required this.page, required this.busy, required this.notice, required this.onRefresh, required this.onAct});

  final MatchPage page;
  final String? busy;
  final ({Tone tone, String text})? notice;
  final Future<void> Function() onRefresh;
  final Future<void> Function(String key, Future<dynamic> Function() run, [String? success]) onAct;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final m = page.match;
    final me = ref.watch(authProvider.select((a) => a.userId)) ?? '';
    final started = m.started();
    final joinable = m.joinableStatus && !started;
    final isIn = page.myParticipant?.status == 'confirmed';
    final confirmed = page.roster.where((r) => r.status == 'confirmed').toList();
    final pending = page.roster.where((r) => r.status == 'pending').toList();
    final result = m.result;
    final place = [m.area, m.city].whereType<String>().join('، ');
    final homeLabel = m.homeTeamName ?? st('result.home');
    final awayLabel = m.awayTeamName ?? st('result.away');
    // Played out: whoever was in it rates it here (the sheet that comes after a match leads to the same).
    final rating = ratingOf(page, me: me);

    ({IconData icon, String title, String? body, Color tone})? myState;
    if (isIn) {
      final pos = page.myParticipant?.position;
      myState = (
        icon: PhBold.check,
        title: st('matchDetail.youreIn'),
        body: pos != null ? st('enums.position.$pos') : st('matchDetail.anyPosition'),
        tone: c.success,
      );
    } else if (page.myParticipant?.status == 'pending') {
      myState = (icon: PhBold.timer, title: st('matchDetail.pendingTitle'), body: null, tone: c.info);
    } else if (page.waitlistPosition != null) {
      myState = (icon: PhBold.usersThree, title: st('matchDetail.waitlistTitle', {'position': page.waitlistPosition}), body: null, tone: c.warning);
    } else if (page.invitationId != null && joinable) {
      myState = (icon: PhBold.ticket, title: st('matchDetail.invitedTitle'), body: null, tone: c.accentText);
    }

    // Being played: the running score takes the result's place until the whistle.
    final play = livePhase(startsAt: m.startsAt, endsAt: m.endsAt, status: m.status);
    final liveBoard = play.inPlay && (page.live != null || (page.isOrganizer && play.canStart))
        ? Rise(
            child: LiveBoard(key: const ValueKey('live'), page: page, home: homeLabel, away: awayLabel, onChanged: onRefresh),
          )
        : null;

    // The result, first on the page once the match is over.
    final resultSection = (!started && result == null) || (play.inPlay && page.live != null)
        ? null
        : Section(
            index: 5,
            title: st('result.title'),
            children: [
              _ResultBoard(result: result, home: homeLabel, away: awayLabel, teamMatch: m.matchType == 'team_vs_team', scorers: scorers(page.events)),
              if (m.matchType == 'team_vs_team' && result?.status == 'reported' && page.mySide != null && page.mySide != result?.reportedSide)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SmallButton(
                      icon: PhBold.check,
                      label: st('result.confirm'),
                      tone: ButtonTone.accent,
                      busy: busy == 'confirm-result',
                      onTap: () => onAct('confirm-result', () => MatchActions.respondResult(m.id, true), 'saved'),
                    ),
                    SmallButton(
                      icon: PhBold.warning,
                      label: st('result.dispute'),
                      tone: ButtonTone.danger,
                      busy: busy == 'dispute',
                      onTap: () async {
                        final reason = await askText(
                          context,
                          title: st('result.dispute'),
                          label: st('result.disputeReason'),
                          saveLabel: st('result.dispute'),
                          required: true,
                        );
                        if (reason != null && reason.isNotEmpty) await onAct('dispute', () => MatchActions.respondResult(m.id, false, reason), 'saved');
                      },
                    ),
                  ],
                ),
              if (page.isOrganizer && started && m.status != 'cancelled')
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SmallButton(
                    icon: PhBold.trophy,
                    label: result != null ? st('result.correct') : st('result.report'),
                    tone: ButtonTone.accent,
                    busy: busy == 'score',
                    onTap: () async {
                      final score = await _askScore(context, homeLabel, awayLabel, result);
                      if (score != null) await onAct('score', () => MatchActions.reportResult(m.id, score.$1, score.$2), 'result_reported');
                    },
                  ),
                ),
            ],
          );
    final resultFirst = result != null || m.over();

    final sections = <Widget>[
      if (notice != null) Notice(notice!.text, tone: notice!.tone),
      if (m.status == 'cancelled') Notice('${st('matchDetail.cancelledTitle')}: ${m.cancelledReason ?? st('matchDetail.cancelledNoReason')}'),
      if (m.isHidden) Notice('${st('matchDetail.hiddenTitle')}: ${m.hiddenReason ?? ''}'),
      if (m.status == 'draft') Notice('${st('matchDetail.draftTitle')}: ${st('matchDetail.draftBody')}', tone: Tone.info),
      ?liveBoard,
      if (resultFirst) ?resultSection,
      if (rating != null && rating.left() > 0) RateSection(key: const ValueKey('rate'), rating: rating),

      // Where the member stands.
      if (myState != null)
        Rise(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: myState.tone.withValues(alpha: 0.4), width: 1.5),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(color: myState.tone.withValues(alpha: 0.13), shape: BoxShape.circle),
                      child: Icon(myState.icon, size: 24, color: myState.tone),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T(myState.title, size: 16, weight: FontWeight.w700),
                          if (myState.body != null) T(myState.body!, muted: true),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (isIn && joinable) ...[const SizedBox(height: 8)],
              if (page.invitationId != null && joinable && !isIn) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SmallButton(
                    icon: PhBold.x,
                    label: st('matchDetail.declineInvitation'),
                    busy: busy == 'decline',
                    onTap: () => onAct('decline', () => MatchActions.answerInvite(page.invitationId!, false, null), 'saved'),
                  ),
                ),
              ],
            ],
          ),
        ),
      if (page.isOrganizer) T(st('matchDetail.youOrganize'), weight: FontWeight.w600, color: c.accentText),

      // The facts, in one card.
      Rise(
        index: 1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (MatchBoards.offered(startsAt: m.startsAt, endsAt: m.endsAt, status: m.status)) LockScreenButton(match: m),
            _Facts(
              rows: [
                _FactRow(
                  icon: PhFill.calendar,
                  label: st('matchDetail.when'),
                  value: formatDateTime(m.startsAt),
                  sub: st('matchDetail.until', {'time': formatTime(m.endsAt)}),
                ),
                _FactRow(icon: PhFill.timer, label: st('matchDetail.duration'), value: st('matchDetail.minutes', {'count': m.minutes})),
                _FactRow(
                  icon: PhFill.mapPin,
                  label: st('matchDetail.where'),
                  // The venue's own place when the match is at one.
                  value: m.venueName ?? (place.isEmpty ? '-' : place),
                  sub: (m.venueName != null ? [m.fieldName, m.venueAddress ?? place] : [m.locationNote])
                      .whereType<String>()
                      .where((s) => s.trim().isNotEmpty)
                      .join(' · '),
                  onTap: m.venueId == null ? null : () => context.push('/venue/${m.venueId}'),
                ),
                _FactRow(
                  icon: PhFill.calendarCheck,
                  label: st('matchDetail.bookingStatus'),
                  value: st('match.booking.${m.bookingStatus}'),
                  tone: m.bookingStatus == 'confirmed' ? c.success : null,
                  // The organizer's booking (and its deposit, once due) is in their bookings.
                  onTap: page.isOrganizer && m.bookingStatus == 'requested' ? () => context.push('/bookings') : null,
                ),
                if (m.pricePerPlayer > 0)
                  _FactRow(
                    icon: PhFill.money,
                    label: st('matchDetail.costTitle'),
                    value: '${formatPrice(m.pricePerPlayer, m.currency)} ${st('match.perPlayer')}',
                    sub: st('matchDetail.collector.${m.paymentCollector}'),
                  ),
              ],
            ),
          ],
        ),
      ),
      if ((m.description ?? '').isNotEmpty || (m.rules ?? '').isNotEmpty)
        Section(
          index: 3,
          title: st('matchDetail.about'),
          children: [
            Panel(
              children: [
                if ((m.description ?? '').isNotEmpty)
                  SelectableText(
                    m.description!,
                    style: TextStyle(fontFamily: Fonts.text, fontSize: 15, color: c.ink, height: 1.5),
                  ),
                if ((m.rules ?? '').isNotEmpty) ...[
                  T(st('matchDetail.rules'), weight: FontWeight.w700),
                  SelectableText(
                    m.rules!,
                    style: TextStyle(fontFamily: Fonts.text, fontSize: 15, color: c.muted, height: 1.5),
                  ),
                ],
              ],
            ),
          ],
        ),

      if (m.positionsNeeded.isNotEmpty)
        Section(
          index: 4,
          title: st('matchDetail.positionsNeeded'),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final e in m.positionsNeeded.entries) Tag('${st('enums.position.${e.key}')} × ${e.value}', tone: c.info)],
            ),
          ],
        ),

      if (!resultFirst) ?resultSection,

      // The players.
      Section(
        index: 6,
        title: st('matchDetail.roster', {'count': m.confirmedCount + m.reservedSpots, 'total': m.totalPlayers}),
        children: [
          if (m.reservedSpots > 0) T(st('matchDetail.reservedNote', {'count': m.reservedSpots}), muted: true, size: 13),
          if (page.isOrganizer && pending.isNotEmpty) ...[
            T(st('roster.pending', {'count': pending.length}), weight: FontWeight.w700),
            for (final r in pending)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: ShapeDecoration(
                  color: c.surface2,
                  shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(18)),
                ),
                child: WithButtons(
                  buttons: [
                    SmallButton(
                      icon: PhBold.check,
                      label: st('roster.approve'),
                      tone: ButtonTone.accent,
                      busy: busy == 'ok-${r.id}',
                      onTap: () => onAct('ok-${r.id}', () => MatchActions.decide(r.id, true), 'match_confirmed'),
                    ),
                    SmallButton(
                      icon: PhBold.x,
                      label: st('roster.reject'),
                      busy: busy == 'no-${r.id}',
                      onTap: () => onAct('no-${r.id}', () => MatchActions.decide(r.id, false), 'match_rejected'),
                    ),
                  ],
                  child: PersonTap(
                    id: r.userId,
                    name: r.person.name,
                    child: Row(
                      children: [
                        Avatar(name: r.person.name, url: publicUrl('avatars', r.person.avatarPath), size: 36),
                        const SizedBox(width: 10),
                        Expanded(child: T(r.person.name, weight: FontWeight.w600, maxLines: 2)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
          _Roster(rows: confirmed, organizerId: m.organizerId, showPayment: page.isOrganizer),
          if (page.isOrganizer && page.waitlist.isNotEmpty) ...[
            T(st('roster.waitlist', {'count': page.waitlist.length}), weight: FontWeight.w700),
            for (var i = 0; i < page.waitlist.length; i++)
              PersonTap(
                id: page.waitlist[i].person.id,
                name: page.waitlist[i].person.name,
                depth: 0.99,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: ShapeDecoration(
                    color: c.surface2,
                    shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: 18, color: c.muted),
                        ),
                      ),
                      Avatar(name: page.waitlist[i].person.name, url: publicUrl('avatars', page.waitlist[i].person.avatarPath), size: 30),
                      const SizedBox(width: 10),
                      Expanded(child: T(page.waitlist[i].person.name, maxLines: 2)),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),

      if (page.conversationId != null && !isIn)
        WideButton(
          icon: PhFill.chatsCircle,
          label: st('matchDetail.chat'),
          onTap: () => context.push('/chat/${page.conversationId}', extra: m.title),
        ),

      if (page.isOrganizer) _OrganizerTools(page: page, busy: busy, onAct: onAct),
    ];

    return RefreshIndicator.adaptive(
      color: c.accentText,
      onRefresh: onRefresh,
      child: ListView(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        children: [
          _Hero(match: m),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < sections.length; i++) ...[if (i > 0) const SizedBox(height: 22), sections[i]],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The board: the match on the pitch at night.
class _Hero extends StatelessWidget {
  const _Hero({required this.match});

  final MatchDetail match;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final m = match;
    final top = MediaQuery.of(context).padding.top;
    final time = formatTime(m.startsAt).split(RegExp(r'\s'));
    return Container(
      // The page's top padding already counts the bar (its back and share
      // buttons): the board starts right under them.
      padding: EdgeInsets.fromLTRB(20, top + 6, 20, 30),
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: night),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(34)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Tag(st('matchStatus.${m.phase()}'), tone: m.status == 'cancelled' ? c.danger : c.accent),
              if (hasText('match.type.${m.matchType}')) Tag(st('match.type.${m.matchType}'), onDark: true),
              Tag(m.skillLevel != null ? st('enums.skill.${m.skillLevel}') : st('matchDetail.allLevels'), onDark: true),
              if (m.joinPolicy != 'open') Tag(st('matchDetail.policy.${m.joinPolicy}'), tone: c.warning),
            ],
          ),
          const SizedBox(height: 14),
          T(m.title, size: 30, weight: FontWeight.w700, color: Colors.white, height: 1.45),
          if (m.homeTeamName != null && m.awayTeamName != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Flexible(
                    child: T(m.homeTeamName!, size: 17, weight: FontWeight.w700, color: Colors.white, maxLines: 2),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      'VS',
                      style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: 20, color: c.accent),
                    ),
                  ),
                  Flexible(
                    child: T(m.awayTeamName!, size: 17, weight: FontWeight.w700, color: Colors.white, maxLines: 2),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, box) => Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * 0.62),
                  child: Whole(
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        time.first,
                        style: TextStyle(
                          fontFamily: Fonts.score,
                          fontFeatures: Fonts.tabular,
                          fontWeight: FontWeight.w700,
                          fontSize: 56,
                          height: 1.05,
                          color: c.accent,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T(time.last == 'م' ? 'مساءً' : 'صباحاً', weight: FontWeight.w700, color: Colors.white, maxLines: 1),
                        T(formatDay(m.startsAt), color: Colors.white.withValues(alpha: 0.75), maxLines: 2),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (m.organizer != null) ...[
            const SizedBox(height: 14),
            PersonTap(
              id: m.organizer!.id,
              name: m.organizer!.name,
              child: Row(
                children: [
                  Avatar(name: m.organizer!.name, url: publicUrl('avatars', m.organizer!.avatarPath), size: 28),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        style: TextStyle(fontFamily: Fonts.text, color: Colors.white.withValues(alpha: 0.75), fontSize: 14),
                        children: [
                          TextSpan(text: '${st('matchDetail.organizedBy')} '),
                          TextSpan(
                            text: m.organizer!.name,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                          if (m.teamName != null) TextSpan(text: ' · ${m.teamName}'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(PhRegular.caretLeft, size: 13, color: Colors.white.withValues(alpha: 0.5)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One fact of the match: an icon, what it is, its value.
class _FactRow {
  const _FactRow({required this.icon, required this.label, required this.value, this.sub, this.onTap, this.tone});

  final IconData icon;
  final String label, value;
  final String? sub;
  final VoidCallback? onTap;
  final Color? tone;
}

/// The match's facts in one card, a hairline between them.
class _Facts extends StatelessWidget {
  const _Facts({required this.rows});

  final List<_FactRow> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      decoration: ShapeDecoration(
        color: c.surface,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: c.line),
        ),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, indent: 52, color: c.line),
            Tap(
              onTap: rows[i].onTap,
              depth: 0.99,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Icon(rows[i].icon, size: 22, color: c.accentText),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T(rows[i].label, muted: true, size: 12),
                          T(rows[i].value, weight: FontWeight.w700, color: rows[i].tone),
                          if (rows[i].sub != null && rows[i].sub!.isNotEmpty) T(rows[i].sub!, muted: true, size: 12),
                        ],
                      ),
                    ),
                    if (rows[i].onTap != null) Icon(PhRegular.caretLeft, size: 14, color: c.faint),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ResultBoard extends StatelessWidget {
  const _ResultBoard({required this.result, required this.home, required this.away, required this.teamMatch, required this.scorers});

  final MatchResult? result;
  final String home, away;
  final bool teamMatch;
  final List<({String id, String name, int goals})> scorers;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final r = result;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF0F3A1F), Color(0xFF06120B)]),
      ),
      child: Column(
        children: [
          if (r == null)
            T(st('result.none'), color: Colors.white.withValues(alpha: 0.75), align: TextAlign.center)
          else ...[
            // A half for each team, its name over its goals: even on both
            // sides, whatever the names' lengths or the screen's width.
            Semantics(
              label: '$home ${r.home}، $away ${r.away}',
              excludeSemantics: true,
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: T(home, weight: FontWeight.w700, color: Colors.white70, align: TextAlign.center, maxLines: 2),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: T(away, weight: FontWeight.w700, color: Colors.white70, align: TextAlign.center, maxLines: 2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Center(child: ScoreFigure(r.home, size: 64, color: r.home > r.away ? c.accent : Colors.white)),
                      ),
                      Container(
                        width: 16,
                        height: 5,
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(3)),
                      ),
                      Expanded(
                        child: Center(child: ScoreFigure(r.away, size: 64, color: r.away > r.home ? c.accent : Colors.white)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Tag(st('result.status.${r.status}'), tone: r.status == 'confirmed' ? c.accent : (r.status == 'disputed' ? c.danger : c.warning)),
            if (r.status == 'reported')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: T(
                  teamMatch ? st('result.awaitingOpponent') : st('result.organizerReported'),
                  size: 13,
                  color: Colors.white.withValues(alpha: 0.65),
                  align: TextAlign.center,
                ),
              ),
            if (r.status == 'disputed' && r.disputeReason != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: T(r.disputeReason!, color: c.danger, align: TextAlign.center),
              ),
          ],
          if (scorers.isNotEmpty) ...[
            const SizedBox(height: 12),
            Divider(color: Colors.white.withValues(alpha: 0.1), height: 1),
            const SizedBox(height: 10),
            for (final s in scorers)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: PersonTap(
                  id: s.id,
                  name: s.name,
                  child: Row(
                    children: [
                      Icon(PhFill.soccerBall, size: 14, color: c.accent),
                      const SizedBox(width: 6),
                      Flexible(child: T(s.goals > 1 ? '${s.name} × ${s.goals}' : s.name, color: Colors.white)),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _Roster extends StatelessWidget {
  const _Roster({required this.rows, required this.organizerId, required this.showPayment});

  final List<RosterRow> rows;
  final String organizerId;
  final bool showPayment;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (rows.isEmpty) Padding(padding: const EdgeInsets.all(16), child: T(st('roster.empty'), muted: true)),
          for (var i = 0; i < rows.length; i++)
            PersonTap(
              id: rows[i].userId,
              name: rows[i].person.name,
              depth: 0.99,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                ),
                child: Row(
                  children: [
                    Avatar(name: rows[i].person.name, url: publicUrl('avatars', rows[i].person.avatarPath), size: 42),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T(rows[i].person.name.isEmpty ? st('messages.deletedUser') : rows[i].person.name, weight: FontWeight.w600),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              if (rows[i].userId == organizerId) Tag(st('roster.organizer'), tone: c.accentText),
                              if (rows[i].position != null) Tag(st('enums.position.${rows[i].position}')),
                              if (rows[i].teamSide != null) Tag(st('roster.side.${rows[i].teamSide}'), tone: c.info),
                              if (rows[i].promoted) Tag(st('roster.fromWaitlist'), tone: c.warning),
                              if (showPayment && rows[i].paymentStatus != 'unpaid') Tag(st('roster.payment.${rows[i].paymentStatus}'), tone: c.success),
                              if (rows[i].attendance != null)
                                Tag(st('roster.attendance.${rows[i].attendance}'), tone: rows[i].attendance == 'no_show' ? c.danger : null),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (rows[i].person.name.isNotEmpty) ...[const SizedBox(width: 8), Icon(PhRegular.caretLeft, size: 16, color: c.faint)],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The organizer's main tools: the match's life (publish, confirm, start,
/// finish, cancel) and invitations. Editing, the venue booking, and each
/// player's details stay on the site for now.
class _OrganizerTools extends StatelessWidget {
  const _OrganizerTools({required this.page, required this.busy, required this.onAct});

  final MatchPage page;
  final String? busy;
  final Future<void> Function(String key, Future<dynamic> Function() run, [String? success]) onAct;

  @override
  Widget build(BuildContext context) {
    final m = page.match;
    final started = m.started();
    final soon = DateTime.parse(m.startsAt).difference(DateTime.now()) < const Duration(minutes: 30);
    Future<void> life(String op, [String? reason]) => onAct(op, () => MatchActions.lifecycle(m.id, op, reason), 'match_$op');
    return Section(
      index: 8,
      title: st('organizer.title'),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (m.active && !started)
              SmallButton(
                icon: PhBold.pencilSimple,
                label: st('organizer.edit'),
                onTap: () {
                  final scope = ProviderScope.containerOf(context, listen: false);
                  context.push('/match-edit/${m.id}').then((_) => scope.invalidate(matchPageProvider(m.id)));
                },
              ),
            if (m.status == 'draft')
              SmallButton(
                icon: PhBold.megaphone,
                label: st('organizer.publish'),
                tone: ButtonTone.accent,
                busy: busy == 'publish_match',
                onTap: () => life('publish_match'),
              ),
            if (['open', 'full', 'confirmed'].contains(m.status) && soon)
              SmallButton(icon: PhBold.play, label: st('organizer.start'), busy: busy == 'start_match', onTap: () => life('start_match')),
            if (m.active && started && m.status != 'draft')
              SmallButton(icon: PhBold.flag, label: st('organizer.complete'), busy: busy == 'complete_match', onTap: () => life('complete_match')),
            if (m.active)
              SmallButton(
                icon: PhBold.prohibit,
                label: st('organizer.cancel'),
                tone: ButtonTone.danger,
                busy: busy == 'cancel_match',
                onTap: () async {
                  final reason = await askText(
                    context,
                    title: st('organizer.cancelTitle'),
                    label: st('organizer.cancelReason'),
                    hint: m.bookingStatus == 'confirmed' ? st('organizer.cancelWithBooking') : st('organizer.cancelDescription'),
                    saveLabel: st('organizer.cancelConfirm'),
                  );
                  if (reason != null) await life('cancel_match', reason);
                },
              ),
          ],
        ),
        if (m.active && !started)
          _InviteBox(
            exclude: {...page.roster.map((r) => r.userId), m.organizerId, ...page.invitations.map((i) => i.person.id)},
            onInvite: (uid) => onAct('invite', () => MatchActions.invite(m.id, uid), 'invitation_sent'),
          ),
        if (m.active && page.invitations.isNotEmpty) ...[
          T(st('organizer.pendingInvitations'), muted: true),
          for (final i in page.invitations)
            WithButtons(
              buttons: [
                SmallButton(
                  icon: PhBold.x,
                  label: st('organizer.revoke'),
                  busy: busy == 'rv-${i.id}',
                  onTap: () => onAct('rv-${i.id}', () => MatchActions.revoke(i.id), 'invitation_revoked'),
                ),
              ],
              child: PersonTap(
                id: i.person.id,
                name: i.person.name,
                child: Row(
                  children: [
                    Avatar(name: i.person.name, url: publicUrl('avatars', i.person.avatarPath), size: 30),
                    const SizedBox(width: 10),
                    Expanded(child: T(i.person.name, maxLines: 2)),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// Inviting members by name (the site's organizer search).
class _InviteBox extends StatefulWidget {
  const _InviteBox({required this.exclude, required this.onInvite});

  final Set<String> exclude;
  final Future<void> Function(String userId) onInvite;

  @override
  State<_InviteBox> createState() => _InviteBoxState();
}

class _InviteBoxState extends State<_InviteBox> {
  final _q = TextEditingController();
  List<Person>? _found;
  bool _searchFailed = false;
  final _sent = <String>{};
  bool _searching = false;

  @override
  void dispose() {
    _wait?.cancel();
    _q.dispose();
    super.dispose();
  }

  Timer? _wait;

  /// Looked up as it is typed, a moment after the last letter.
  void _typed(String _) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 450), _search);
  }

  Future<void> _search() async {
    final name = _q.text.trim().replaceFirst(RegExp(r'^@+'), '');
    if (name.length < 3) {
      setState(() => _found = null);
      return;
    }
    setState(() {
      _searching = true;
      _searchFailed = false;
    });
    try {
      final found = await searchInvitees(name, widget.exclude);
      if (mounted && _q.text.trim().replaceFirst(RegExp(r'^@+'), '') == name) setState(() => _found = found);
    } catch (_) {
      if (mounted) {
        setState(() {
          _found = null;
          _searchFailed = true;
        });
      }
    }
    if (mounted) setState(() => _searching = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Panel(
      children: [
        T(st('organizer.invite'), weight: FontWeight.w700),
        // One field, searched as it is typed: by the player's username.
        TextField(
          controller: _q,
          textInputAction: TextInputAction.search,
          textDirection: TextDirection.ltr,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: _typed,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            hint: const Hint('اسم المستخدم'),
            hintTextDirection: TextDirection.rtl,
            isDense: true,
            prefixIcon: Padding(
              padding: const EdgeInsetsDirectional.only(start: 14, end: 6),
              child: T('@', size: 17, weight: FontWeight.w700, color: c.muted),
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
            suffixIcon: _searching
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : Icon(PhRegular.magnifyingGlass, color: c.muted, size: 18),
          ),
        ),
        if (_searchFailed) const Notice('تعذّر البحث. تحقّق من الاتصال وأعد المحاولة.'),
        if (_found != null && _found!.isEmpty) T(st('organizer.noPlayersFound'), muted: true),
        for (final p in _found ?? const <Person>[])
          WithButtons(
            buttons: [
              SmallButton(
                icon: _sent.contains(p.id) ? PhBold.check : PhBold.paperPlaneRight,
                label: _sent.contains(p.id) ? '✓' : st('organizer.sendInvite'),
                tone: _sent.contains(p.id) ? ButtonTone.plain : ButtonTone.accent,
                onTap: _sent.contains(p.id)
                    ? null
                    : () {
                        setState(() => _sent.add(p.id));
                        widget.onInvite(p.id);
                      },
              ),
            ],
            child: PersonTap(
              id: p.id,
              name: p.name,
              child: Row(
                children: [
                  Avatar(name: p.name, url: publicUrl('avatars', p.avatarPath), size: 34),
                  const SizedBox(width: 10),
                  Expanded(child: T(p.name, maxLines: 2)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Recording or correcting the score: two counters on the night pitch.
Future<(int, int)?> _askScore(BuildContext context, String home, String away, MatchResult? initial) {
  var h = initial?.home ?? 0;
  var a = initial?.away ?? 0;
  return showSheet<(int, int)>(
    context,
    title: initial != null ? st('result.correct') : st('result.report'),
    builder: (context) => StatefulBuilder(
      builder: (context, set) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF0F3A1F), Color(0xFF06120B)]),
              ),
              child: Column(
                children: [
                  _ScoreRow(label: home, value: h, onChanged: (v) => set(() => h = v)),
                  const SizedBox(height: 18),
                  _ScoreRow(label: away, value: a, onChanged: (v) => set(() => a = v)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            PrimaryButton(label: st('result.save'), onPressed: () => Navigator.of(context).pop((h, a))),
          ],
        ),
      ),
    ),
  );
}

class _ScoreRow extends StatelessWidget {
  const _ScoreRow({required this.label, required this.value, required this.onChanged});

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget step(String sign, int to, String hint) => Tap(
      onTap: () {
        HapticFeedback.selectionClick();
        onChanged(to.clamp(0, 99));
      },
      label: '$label $hint',
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), shape: BoxShape.circle),
        child: Text(
          sign,
          style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700, height: 1),
        ),
      ),
    );
    return Row(
      children: [
        Expanded(
          child: T(label, weight: FontWeight.w700, color: Colors.white, maxLines: 1),
        ),
        step('−', value - 1, 'ناقص'),
        SizedBox(
          width: 64,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            semanticsLabel: '$label: $value',
            style: const TextStyle(
              fontFamily: Fonts.score,
              fontFeatures: Fonts.tabular,
              fontWeight: FontWeight.w700,
              fontSize: 48,
              height: 1.1,
              color: Colors.white,
            ),
          ),
        ),
        step('+', value + 1, 'زائد'),
      ],
    );
  }
}

/// The main action, always at hand: the price and places on one side, the action on the other.
/// The bar at the bottom: the main action; for a member who is in, the chat
/// with their position and leaving beside it.
class _ActionBar extends StatelessWidget {
  const _ActionBar({required this.action, required this.busy, required this.onTap, this.onPosition, this.onLeave, this.onDirections});

  final MainAction action;
  final String? busy;
  final ValueChanged<ActionButton> onTap;
  final VoidCallback? onPosition, onLeave, onDirections;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final a = action;
    Widget side(IconData icon, String label, VoidCallback? tap, {bool danger = false, bool working = false}) => Tap(
      onTap: working || busy != null ? null : tap,
      haptic: true,
      label: label,
      child: SizedBox(
        width: 64,
        height: 52,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            working
                ? SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: danger ? c.danger : c.ink))
                : Icon(icon, size: 22, color: danger ? c.danger : c.ink),
            const SizedBox(height: 2),
            Whole(T(label, size: 11, weight: FontWeight.w600, color: danger ? c.danger : c.ink, maxLines: 1)),
          ],
        ),
      ),
    );
    final sides = [
      if (onDirections != null) side(PhBold.navigationArrow, 'الاتجاهات', onDirections),
      if (onPosition != null) side(PhBold.personSimpleRun, st('matchDetail.yourPosition'), onPosition, working: busy == 'position'),
      if (onLeave != null) side(PhBold.signOut, 'مغادرة', onLeave, danger: true, working: busy == 'leave'),
    ];
    final main = switch (a) {
      ActionButton() => Tap(
        onTap: busy != null ? null : () => onTap(a),
        haptic: true,
        label: a.label,
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: a.ghost ? c.surface2 : c.accent, borderRadius: BorderRadius.circular(999)),
          child: busy != null && busy != 'position' && !(onLeave != null && busy == 'leave')
              ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: a.ghost ? c.ink : c.accentInk))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (a.kind == 'chat') ...[Icon(PhFill.chatsCircle, size: 20, color: c.accentInk), const SizedBox(width: 8)],
                    Flexible(
                      child: Whole(T(a.label, size: 16, weight: FontWeight.w700, color: a.ghost ? c.ink : c.accentInk, maxLines: 1)),
                    ),
                  ],
                ),
        ),
      ),
      ActionNote() => Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), child: T(a.text, muted: true, size: 13)),
    };
    // The room its words need beside the others: on a narrow phone, or with
    // large text, the others go in a line under it rather than cut it.
    final want = switch (a) {
      ActionButton() => lineWidth(context, a.label, size: 16, weight: FontWeight.w700) * 0.86 + 36 + (a.kind == 'chat' ? 28 : 0),
      ActionNote() => 150 * textScaleOf(context),
    };
    final under = sides.isNotEmpty && want > MediaQuery.sizeOf(context).width - 24 - 16 - 4 - 64 * sides.length;
    return BottomGlassBar(
      child: under
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                main,
                const SizedBox(height: 4),
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: sides),
              ],
            )
          : Row(
              children: [
                Expanded(child: main),
                if (sides.isNotEmpty) const SizedBox(width: 4),
                ...sides,
              ],
            ),
    );
  }
}
