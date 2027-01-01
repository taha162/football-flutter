import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/live.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/live_hub.dart';
import '../../core/theme.dart';
import '../../core/unread.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../ui/glass_tab_bar.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/match_card.dart';
import '../../ui/scoreboard.dart';
import '../../ui/venue_card.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/motion_icons.dart';
import '../../ui/player_card.dart' show CardFoil, CardGlyph;
import '../../core/home_widget_sync.dart';
import '../../core/match_board.dart';
import '../season/season_layer.dart' show SeasonTop;
import 'banners.dart';

final homeProvider = FutureProvider.autoDispose<HomeData>((ref) {
  final auth = ref.watch(authProvider);
  final id = auth.userId;
  if (id == null) throw StateError('signed out');
  return loadHome(id, auth.profile?.cityId).then((data) {
    // The home-screen widget shows the same next match as the scoreboard.
    unawaited(syncHomeWidget(data.upcoming.isEmpty ? null : data.upcoming.first));
    // And the iPhone's lock screen, once it is near.
    unawaited(MatchBoards.follow(data.upcoming));
    return data;
  });
});

/// Good morning or evening, by Baghdad's clock.
String greeting([DateTime? now]) {
  final hour = ((now ?? DateTime.now()).toUtc().hour + 3) % 24;
  return hour >= 4 && hour < 12 ? 'صباح الخير' : 'مساء الخير';
}

/// Home: a matchday board. The next match on a floodlit pitch counting down
/// to kick-off; shortcuts; what waits for an answer; the member's coming
/// matches; matches that suit them; venues in their city; their numbers.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with LiveScreen<HomeScreen> {
  String? _answering;
  String? _error;

  // Read again when a match of the city changes or a notification arrives
  // (an invitation, a booking answered): never on a timer.
  LiveTopic? _live;
  ValueNotifier<int>? _arrived;

  void _refresh() {
    if (mounted) ref.invalidate(homeProvider);
  }

  @override
  void initState() {
    super.initState();
    final city = ref.read(authProvider).profile?.cityId;
    if (city != null) _live = LiveTopic('matches:$city', _refresh, wait: const Duration(seconds: 2));
    _arrived = ref.read(unreadProvider).notificationArrived..addListener(_refresh);
    // The admins' banners, and what concerns the member (an invitation, a
    // booking answered, a team): the board reads again.
    live(kinds: [(h) => h.banners, (h) => h.invitations, (h) => h.bookings, (h) => h.teams], onChange: _refresh, wait: const Duration(seconds: 1));
  }

  @override
  void dispose() {
    _live?.dispose();
    try {
      _arrived?.removeListener(_refresh);
    } catch (_) {}
    super.dispose();
  }

  Future<void> _answer(Invitation inv, bool accept) async {
    setState(() {
      _answering = inv.id;
      _error = null;
    });
    try {
      await answerInvitation(inv, accept);
      if (accept) HapticFeedback.mediumImpact();
      ref.invalidate(homeProvider);
    } catch (e) {
      _error = errorText(dbCode(e));
    }
    if (mounted) setState(() => _answering = null);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final auth = ref.watch(authProvider);
    final home = ref.watch(homeProvider);
    final top = MediaQuery.of(context).padding.top + SeasonTop.roomOf(context);
    final profile = auth.profile;

    final children = <Widget>[
      // Who.
      Rise(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Tap(
                onTap: () => context.go('/profile'),
                label: 'حسابي',
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: c.accent, width: 2),
                  ),
                  child: Avatar(name: profile?.displayName ?? '?', url: publicUrl('avatars', profile?.avatarPath), size: 44),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    T(greeting(), muted: true, weight: FontWeight.w600, size: 13),
                    Whole(alignment: AlignmentDirectional.centerStart, T(profile?.firstName ?? '', size: 22, weight: FontWeight.w700, maxLines: 1)),
                  ],
                ),
              ),
              if (auth.userId case final me?) ...[
                _RoundButton(
                  glyph: const CardGlyph(),
                  label: 'كارت اللاعب الخاص بك',
                  onTap: () {
                    // The foil is readied while the page comes in.
                    unawaited(CardFoil.load());
                    context.push('/card/$me');
                  },
                ),
                const SizedBox(width: 10),
              ],
              _RoundButton(
                icon: PhRegular.bell,
                label: 'الإشعارات',
                count: ref.watch(unreadProvider.select((u) => u.notifications)),
                onTap: () => context.push('/notifications'),
              ),
            ],
          ),
        ),
      ),
    ];

    home.when(
      loading: () => children.add(const _Loading()),
      error: (e, _) => children.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              Notice(errorText(dbCode(e))),
              TextButton(
                onPressed: () => ref.invalidate(homeProvider),
                child: T('أعد المحاولة', color: c.accentText, weight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
      data: (data) {
        // The board shows only a match the member joined or organizes: never a suggestion in its place.
        final hero = data.upcoming.isEmpty ? null : data.upcoming.first;
        final others = data.suggested.where((m) => m.id != hero?.id).take(4).toList();
        void openMatch(MatchCard m) => context.push('/match/${m.id}');

        children.addAll([
          // A search field, as on booking apps: it opens the venues to search.
          Rise(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Tap(
                onTap: () => context.push('/search'),
                label: 'ابحث عن ملعب أو مباراة',
                child: LiquidGlass(
                  radius: null,
                  child: SizedBox(
                    height: 52,
                    child: Row(
                      children: [
                        const SizedBox(width: 16),
                        Icon(PhRegular.magnifyingGlass, color: c.muted, size: 20),
                        const SizedBox(width: 10),
                        Expanded(child: Whole(alignment: AlignmentDirectional.centerStart, T('ابحث عن ملعب أو مباراة…', muted: true, size: 15, maxLines: 1))),
                        const SizedBox(width: 16),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Rise(
            index: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: hero == null
                  // «تصفّح المباريات»: the Matches tab.
                  ? EmptyBoard(onCreate: () => context.go('/matches'))
                  : Scoreboard(match: hero, faces: data.faces[hero.id] ?? const [], kicker: 'مباراتك القادمة', onTap: () => openMatch(hero)),
            ),
          ),
          Rise(
            index: 2,
            child: _Shortcuts(
              onTap: (q) => switch (q) {
                0 => context.push('/new-match'),
                1 => context.push('/people'),
                2 => context.push('/opponents'),
                _ => context.go('/venues'),
              },
            ),
          ),
          // The admins' picture banners (…0058).
          if (data.banners.isNotEmpty)
            Rise(
              index: 3,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: HomeBanners(banners: data.banners),
              ),
            ),
          if (data.invitations.isNotEmpty || data.pendingBookings > 0)
            _Section(
              index: 3,
              title: 'ينتظر ردّك',
              count: data.invitations.length + (data.pendingBookings > 0 ? 1 : 0),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Notice(_error!)),
                    for (final inv in data.invitations)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _InvitationCard(inv: inv, busy: _answering == inv.id, onAnswer: (a) => _answer(inv, a)),
                      ),
                    if (data.pendingBookings > 0)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: c.warning.withValues(alpha: 0.33)),
                        ),
                        child: Row(
                          children: [
                            Icon(PhFill.calendarCheck, size: 26, color: c.warning),
                            const SizedBox(width: 12),
                            Expanded(
                              child: T(
                                data.pendingBookings == 1 ? 'حجز واحد ينتظر موافقتك' : '${data.pendingBookings} حجوزات تنتظر موافقتك',
                                weight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (data.upcoming.length > 1)
            _Section(
              index: 4,
              title: 'مبارياتك القادمة',
              count: data.upcoming.length,
              // As tall as the tallest ticket needs, whatever the text size.
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, m) in data.upcoming.skip(1).indexed) ...[
                        if (i > 0) const SizedBox(width: 12),
                        SizedBox(
                          width: 280,
                          child: MatchTicketSmall(match: m, faces: data.faces[m.id] ?? const [], onTap: () => openMatch(m)),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          _Section(
            index: 5,
            title: hero != null ? 'مباريات تناسبك' : 'مباريات قريبة منك',
            action: ('تصفّح', () => context.go('/matches')),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                children: [
                  for (final m in others)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: MatchTicketCard(match: m, faces: data.faces[m.id] ?? const [], onTap: () => openMatch(m)),
                    ),
                  if (others.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: c.line),
                      ),
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [T('لا مباريات مفتوحة الآن في مدينتك', weight: FontWeight.w700)],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (data.venues.isNotEmpty)
            _Section(
              index: 6,
              title: 'مقترح لك',
              child: Column(
                children: [
                  // The first venue large, the others in a row under it.
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: SizedBox(
                      height: 210,
                      child: VenueTile(venue: data.venues.first, onTap: () => context.push('/venue/${data.venues.first.id}')),
                    ),
                  ),
                  if (data.venues.length > 1) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 150 + 60 * (textScaleOf(context) - 1),
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        itemCount: data.venues.length - 1,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (_, i) => SizedBox(
                          width: 220,
                          child: VenueTile(venue: data.venues[i + 1], onTap: () => context.push('/venue/${data.venues[i + 1].id}')),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          Rise(
            index: 7,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: c.line),
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Stat(value: data.played, label: 'مباراة لعبتها'),
                      VerticalDivider(width: 1, color: c.line),
                      _Stat(value: data.friends, label: 'صديق'),
                      VerticalDivider(width: 1, color: c.line),
                      _Stat(value: data.teams, label: 'فريق'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ]);
      },
    );

    return Scaffold(
      body: Stack(
        children: [
          // A wash of lime light from the top, fading into the page.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: top + 340,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -1.1),
                    radius: 1.15,
                    colors: [
                      c.accent.withValues(alpha: c.dark ? 0.09 : 0.16),
                      c.accent.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          RefreshIndicator.adaptive(
            color: c.accentText,
            edgeOffset: top,
            onRefresh: () => ref
                .refresh(homeProvider.future)
                .catchError(
                  (_) =>
                      const HomeData(upcoming: [], suggested: [], faces: {}, invitations: [], pendingBookings: 0, venues: [], played: 0, friends: 0, teams: 0),
                ),
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(top: top + 8, bottom: GlassTabBar.spaceOf(context)),
              itemCount: children.length,
              separatorBuilder: (_, _) => const SizedBox(height: 18),
              itemBuilder: (_, i) => children[i],
            ),
          ),
        ],
      ),
    );
  }
}

const _quick = [
  (icon: PhFill.calendarPlus, label: 'أنشئ مباراة'),
  (icon: PhFill.userCircle, label: 'ابحث عن لاعب'),
  (icon: PhFill.sword, label: 'تحدَّ فريقاً'),
  (icon: PhFill.mapPin, label: 'احجز ملعباً'),
];

/// The four first steps, together in one card: a round lime-tinted icon
/// over its name each, no box of their own.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.onTap});

  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
        decoration: ShapeDecoration(
          color: c.surface,
          shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(24)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < _quick.length; i++)
              Expanded(
                child: Tap(
                  onTap: () => onTap(i),
                  depth: 0.92,
                  label: _quick[i].label,
                  child: Column(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: c.accent.withValues(alpha: c.dark ? 0.16 : 0.32),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(_quick[i].icon, size: 23, color: c.dark ? c.accent : c.pitchDeep),
                      ),
                      const SizedBox(height: 8),
                      // Two lines on a narrow phone; a name under an icon
                      // grows only a little, as the phone's own do.
                      MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.15,
                        child: T(_quick[i].label, size: 12, weight: FontWeight.w700, maxLines: 2, align: TextAlign.center),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, required this.index, this.count, this.action});

  final String title;
  final Widget child;
  final int index;
  final int? count;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Rise(
      index: index,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Ends(
              runGap: 0,
              start: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Semantics(header: true, child: T(title, size: 20, weight: FontWeight.w700)),
                  ),
                  if (count != null && count! > 0) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      constraints: const BoxConstraints(minWidth: 24),
                      decoration: BoxDecoration(color: c.surface3, borderRadius: BorderRadius.circular(999)),
                      child: T('$count', size: 12, weight: FontWeight.w700, muted: true, align: TextAlign.center),
                    ),
                  ],
                ],
              ),
              end: action == null
                  ? const SizedBox.shrink()
                  : Tap(
                      onTap: action!.$2,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          T(action!.$1, weight: FontWeight.w600, color: c.accentText),
                          Icon(PhBold.caretLeft, size: 14, color: c.accentText),
                        ],
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _InvitationCard extends StatelessWidget {
  const _InvitationCard({required this.inv, required this.busy, required this.onAnswer});

  final Invitation inv;
  final bool busy;
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.accent.withValues(alpha: 0.4)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: ShapeDecoration(
                  color: c.accent.withValues(alpha: 0.2),
                  shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(16)),
                ),
                child: Icon(inv.isMatch ? PhFill.ticket : PhFill.usersThree, size: 24, color: c.accentText),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    T(inv.isMatch ? 'دعوة إلى مباراة' : 'دعوة إلى فريق', muted: true, size: 12),
                    T(inv.title, weight: FontWeight.w700, maxLines: 2),
                    if (inv.startsAt != null) T(formatDateTime(inv.startsAt!), muted: true, size: 12),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _Pill(label: 'قبول', bg: c.accent, fg: c.accentInk, onTap: busy ? null : () => onAnswer(true)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Pill(label: 'اعتذار', bg: c.surface2, fg: c.muted, onTap: busy ? null : () => onAnswer(false)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.bg, required this.fg, this.onTap});

  final String label;
  final Color bg, fg;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap,
    haptic: true,
    child: LiquidGlass(
      radius: null,
      tint: onTap == null ? null : bg,
      tintStrength: 0.92,
      interactive: onTap != null,
      child: Container(
        height: 42,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Whole(T(label, weight: FontWeight.w700, color: onTap == null ? context.colors.faint : fg, maxLines: 1)),
      ),
    ),
  );
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Expanded(
      child: Semantics(
        label: '$value $label',
        excludeSemantics: true,
        child: Column(
          children: [
            Text(
              '$value',
              style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: 34, height: 1.15, color: c.ink),
            ),
            T(label, muted: true, weight: FontWeight.w600, size: 12, align: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({this.icon, this.glyph, required this.label, required this.onTap, this.count = 0});

  /// The bell, or [glyph] in its place.
  final IconData? icon;
  final Widget? glyph;
  final String label;
  final VoidCallback onTap;

  /// Unread: a red badge on the corner.
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // The bell rings each time a new notification comes in.
    final inside =
        glyph ??
        RingIcon(
          count: count,
          child: Icon(count > 0 ? PhFill.bell : icon, size: 22, color: c.ink),
        );
    return Tap(
      onTap: onTap,
      label: count > 0 ? '$label، $count جديدة' : label,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          SizedBox.square(
            dimension: 44,
            child: useGlass(context)
                ? LiquidGlass(radius: null, child: Center(child: inside))
                : DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: c.line),
                    ),
                    child: Center(child: inside),
                  ),
          ),
          if (count > 0)
            PositionedDirectional(
              top: -3,
              end: -3,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                constraints: const BoxConstraints(minWidth: 19, minHeight: 19),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.danger,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.bg, width: 1.5),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700, height: 1.2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// While home loads: its own shape in placeholders (the search, the next
/// match, the four shortcuts, the coming matches), a light sweeping across
/// them, so the page is there at once and fills in.
class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Skeleton(height: 52, radius: 26),
          const SizedBox(height: 16),
          const Skeleton(height: 286, radius: 28),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: ShapeDecoration(
              color: c.surface,
              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(24)),
            ),
            child: Row(
              children: [
                for (var i = 0; i < 4; i++)
                  const Expanded(
                    child: Column(children: [Skeleton(height: 48, width: 48, radius: 24), SizedBox(height: 8), Skeleton(height: 10, width: 52, radius: 5)]),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 26),
          const Align(alignment: AlignmentDirectional.centerStart, child: Skeleton(height: 18, width: 140, radius: 9)),
          const SizedBox(height: 14),
          const Row(
            children: [
              Expanded(child: Skeleton(height: 168, radius: 24)),
              SizedBox(width: 12),
              Expanded(child: Skeleton(height: 168, radius: 24)),
            ],
          ),
        ],
      ),
    );
  }
}
