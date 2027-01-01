import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/live_hub.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/upload.dart';
import '../../data/match_detail.dart' show searchInvitees;
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../data/teams.dart';
import '../../data/venues.dart' show areas, cities;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/person.dart';
import '../../ui/phone_bars.dart';
import '../../ui/report.dart';
import '../../ui/score.dart';
import '../../ui/soon.dart';

SupabaseClient get _db => Supabase.instance.client;

const _positions = ['goalkeeper', 'defender', 'midfielder', 'forward'];
const _skills = ['beginner', 'intermediate', 'advanced'];

/// Runs a team action and says how it went in the site's words.
Future<({Tone tone, String text})> runTeamAction(Future<void> Function() run, String success) async {
  try {
    await run();
    HapticFeedback.mediumImpact();
    return (tone: Tone.success, text: st('success.$success'));
  } catch (e) {
    return (tone: Tone.danger, text: errorText(dbCode(e)));
  }
}

/// A team's logo, or a crest with its initials when it has none.
class TeamLogo extends StatelessWidget {
  const TeamLogo({super.key, required this.path, required this.name, this.size = 56});

  final String? path;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = publicUrl('team-logos', path);
    final letters = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w.characters.first).join();
    final radius = BorderRadius.circular(size * 0.3);
    if (url != null) {
      return ClipRSuperellipse(
        borderRadius: radius,
        child: CachedNetworkImage(imageUrl: url, width: size, height: size, fit: BoxFit.cover, memCacheWidth: (size * 3).round()),
      );
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: const LinearGradient(colors: [Color(0xFF0F3A1F), Color(0xFF06120B)]),
        border: Border.all(color: const Color(0x55B8F23F), width: 2),
      ),
      child: Text(
        letters,
        style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w700, fontSize: size * 0.34, color: const Color(0xFFB8F23F)),
      ),
    );
  }
}

/// A team in a list.
class TeamTile extends StatelessWidget {
  const TeamTile({super.key, required this.team, this.role});

  final TeamCard team;
  final String? role;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      depth: 0.98,
      onTap: () => context.push('/team/${team.id}'),
      label: team.name,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: c.line),
        ),
        child: Row(
          children: [
            TeamLogo(path: team.logoPath, name: team.name, size: 58),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (role == null)
                    T(team.name, size: 16, weight: FontWeight.w700, maxLines: 2)
                  else
                    Ends(
                      runGap: 0,
                      start: T(team.name, size: 16, weight: FontWeight.w700, maxLines: 2),
                      end: T(st('teams.role.$role'), size: 12, weight: FontWeight.w700, color: c.accentText),
                    ),
                  if (team.place.isNotEmpty) T(team.place, muted: true, size: 13, maxLines: 1),
                  T(
                    [
                      st('teams.memberCount', {'count': team.members}),
                      if (team.skill != null) st('enums.skill.${team.skill}'),
                      if (team.visibility == 'private') st('teams.private'),
                    ].join(' · '),
                    muted: true,
                    size: 12,
                    maxLines: 2,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(PhRegular.caretLeft, size: 16, color: c.faint),
          ],
        ),
      ),
    );
  }
}

/// Teams (the site's /teams and /my/teams): the member's own first, then
/// public teams to join, searched by name, city, format and level.
class TeamsScreen extends ConsumerStatefulWidget {
  const TeamsScreen({super.key});

  @override
  ConsumerState<TeamsScreen> createState() => _TeamsScreenState();
}

class _TeamsScreenState extends ConsumerState<TeamsScreen> with LiveScreen<TeamsScreen> {
  List<({String role, TeamCard team})>? _mine;
  List<TeamCard>? _items;
  bool _mineFailed = false;
  bool _itemsFailed = false;
  List<({String id, String name})> _cities = const [];
  final _q = TextEditingController();
  late String? _city = ref.read(authProvider).profile?.cityId;
  String? _format, _skill;
  bool _more = false, _loading = false;
  int _page = 0, _gen = 0;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    cities().then((l) => mounted ? setState(() => _cities = l) : null, onError: (_) {});
    _loadMine();
    _load(0);
    // Joined, left, invited, answered: the member's teams read again.
    live(kinds: [(h) => h.teams, (h) => h.invitations], onChange: _loadMine);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _loadMine() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    try {
      final m = await myTeams(me);
      if (mounted) {
        setState(() {
          _mine = m;
          _mineFailed = false;
        });
      }
    } catch (_) {
      if (mounted && _mine == null) setState(() => _mineFailed = true);
    }
  }

  Future<void> _load(int page) async {
    final gen = page == 0 ? ++_gen : _gen;
    _loading = true;
    try {
      final r = await listTeams(page, query: _q.text, cityId: _city, format: _format, skill: _skill);
      if (!mounted || gen != _gen) return;
      setState(() {
        _itemsFailed = false;
        _items = page == 0 ? r.items : [...?_items, ...r.items];
        _more = r.more;
        _page = page;
      });
    } catch (_) {
      if (mounted && _items == null) setState(() => _itemsFailed = true);
    } finally {
      _loading = false;
    }
  }

  void _filter(VoidCallback change) {
    setState(change);
    _load(0);
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    final c = context.colors;
    return Semantics(
      selected: on,
      button: true,
      child: Tap(
        depth: 0.94,
        onTap: onTap,
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? c.ink : c.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? c.ink : c.line),
          ),
          child: T(label, weight: FontWeight.w700, color: on ? c.bg : c.ink),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final items = _items;
    return Scaffold(
      appBar: const PageBar(title: 'الفرق'),
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (_more && !_loading && n.metrics.extentAfter < 500) _load(_page + 1);
          return false;
        },
        child: RefreshIndicator.adaptive(
          color: c.accentText,
          onRefresh: () async {
            await Future.wait([_load(0), _loadMine()]);
          },
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 32 + MediaQuery.paddingOf(context).bottom),
            children: [
              FilledRows(
                children: [
                  PrimaryButton(label: st('teams.create'), onPressed: () => context.push('/team-new')),
                  WideButton(icon: PhFill.megaphone, label: st('teams.recruiting'), onTap: () => openScreen(context, '/recruitment')),
                ],
              ),
              const SizedBox(height: 22),
              T(st('teams.mine'), size: 20, weight: FontWeight.w700),
              const SizedBox(height: 10),
              if (_mine == null && _mineFailed)
                LoadFailed(
                  onRetry: () {
                    setState(() => _mineFailed = false);
                    _loadMine();
                  },
                )
              else if (_mine == null)
                const Skeleton(height: 86, radius: 22)
              else if (_mine!.isEmpty)
                Panel(gap: 4, children: [T(st('teams.noneMine'), weight: FontWeight.w700)])
              else
                for (final m in _mine!) ...[TeamTile(team: m.team, role: m.role), const SizedBox(height: 10)],
              const SizedBox(height: 22),
              T(st('teams.browse'), size: 20, weight: FontWeight.w700),
              const SizedBox(height: 10),
              TextField(
                controller: _q,
                textInputAction: TextInputAction.search,
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 350), () => _load(0));
                },
                decoration: InputDecoration(
                  hint: Hint(st('teams.searchPlaceholder')),
                  prefixIcon: Icon(PhRegular.magnifyingGlass, color: c.muted),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 42,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _chip(_city == null ? 'كل المدن' : (_cities.where((x) => x.id == _city).firstOrNull?.name ?? st('teams.city')), _city != null, () async {
                      final picked = await showGlassSheet<String>(
                        context,
                        builder: (context) => ListView(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                          children: [
                            for (final x in [(id: '', name: 'كل المدن'), ..._cities])
                              ListTile(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                title: T(x.name, size: 16, weight: FontWeight.w600),
                                trailing: (_city ?? '') == x.id ? Icon(PhBold.check, color: c.accentText) : null,
                                onTap: () => Navigator.pop(context, x.id),
                              ),
                          ],
                        ),
                      );
                      if (picked != null) _filter(() => _city = picked.isEmpty ? null : picked);
                    }),
                    for (final s in _skills) ...[
                      const SizedBox(width: 8),
                      _chip(st('enums.skill.$s'), _skill == s, () => _filter(() => _skill = _skill == s ? null : s)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (items == null && _itemsFailed)
                LoadFailed(
                  onRetry: () {
                    setState(() => _itemsFailed = false);
                    _load(0);
                  },
                )
              else if (items == null)
                for (var i = 0; i < 3; i++) ...[const Skeleton(height: 86, radius: 22), const SizedBox(height: 10)]
              else if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: T(st('teams.empty'), muted: true, align: TextAlign.center),
                )
              else
                for (final (i, t) in items.indexed) ...[
                  Rise(
                    key: ValueKey(t.id),
                    index: i % 10,
                    child: TeamTile(team: t),
                  ),
                  const SizedBox(height: 10),
                ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A team (the site's /teams/[id]): its crest on the pitch, record, adverts
/// looking for players (apply from here), matches, members; asking to join,
/// the team chat, challenging it, leaving it, and its management for managers.
class TeamScreen extends ConsumerStatefulWidget {
  const TeamScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends ConsumerState<TeamScreen> with LiveScreen<TeamScreen> {
  Awaited? _page;
  ({Tone tone, String text})? _notice;

  @override
  void initState() {
    super.initState();
    _load();
    // Members, requests, invitations, challenges: the page reads again.
    live(topics: ['team:${widget.id}'], onChange: _load);
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    try {
      final p = await loadTeamPage(widget.id, me);
      if (mounted) setState(() => _page = p);
    } catch (e) {
      if (mounted) setState(() => _notice = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _act(Future<void> Function() run, String success) async {
    setState(() => _notice = null);
    final n = await runTeamAction(run, success);
    if (!mounted) return;
    setState(() => _notice = n);
    await _load();
  }

  Future<void> _apply(TeamDetail team, {Recruitment? recruitment}) async {
    final profile = ref.read(authProvider).profile;
    final res = await showGlassSheet<({String? position, String message})>(
      context,
      builder: (_) => _ApplySheet(
        title: recruitment?.title ?? st('teamPage.requestToJoin'),
        position: recruitment?.positions.firstOrNull ?? profile?.positions.firstOrNull,
      ),
    );
    if (res == null) return;
    await _act(() => TeamActions.requestJoin(team.id, res.position, res.message, recruitment?.id), 'request_sent');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final page = _page;
    final top = MediaQuery.paddingOf(context).top;
    final me = ref.watch(authProvider.select((a) => a.userId));
    Widget body;
    if (page == null) {
      body = ListView(
        padding: EdgeInsets.fromLTRB(20, top + 60, 20, 20),
        children: [
          if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
          const Skeleton(height: 220, radius: 30),
          const SizedBox(height: 14),
          const Skeleton(height: 100, radius: 22),
        ],
      );
    } else if (page.team == null) {
      body = EmptyState(icon: PhFill.usersThree, title: st('errors.team_not_found'));
    } else {
      final team = page.team!;
      final mine = page.members.where((m) => m.userId == me).firstOrNull;
      final record = teamRecord(team.id, page.matches);
      final canRequest = mine == null && page.myRequestId == null && team.visibility == 'public' && team.joinPolicy == 'request' && !team.archived;
      body = RefreshIndicator.adaptive(
        color: c.accentText,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.only(bottom: 48 + MediaQuery.paddingOf(context).bottom),
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(22, top + 56, 22, 26),
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF06120B), Color(0xFF0F3A1F)]),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(34)),
              ),
              child: Column(
                children: [
                  Rise(
                    child: TeamLogo(path: team.logoPath, name: team.name, size: 104),
                  ),
                  const SizedBox(height: 8),
                  T(team.name, size: 28, weight: FontWeight.w700, color: Colors.white, align: TextAlign.center),
                  if (team.place.isNotEmpty) T(team.place, color: Colors.white.withValues(alpha: 0.7)),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (team.formation != null) Tag(team.formation!, onDark: true),
                      if (team.skill != null) Tag(st('enums.skill.${team.skill}'), onDark: true),
                      Tag(st('teamPage.visibility.${team.visibility}'), onDark: true),
                      if (team.homeVenueId != null)
                        Tap(
                          onTap: () => context.push('/venue/${team.homeVenueId}'),
                          child: Tag(st('teamPage.homeVenue', {'name': team.homeVenueName ?? ''}), tone: c.accent),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (team.archived) ...[Notice(st('teamPage.archived'), tone: Tone.info), const SizedBox(height: 12)],
                  if (team.hidden) ...[Notice('${st('teamPage.hidden')}: ${team.hiddenReason ?? ''}', tone: Tone.info), const SizedBox(height: 12)],
                  if (_notice != null) ...[Notice(_notice!.text, tone: _notice!.tone), const SizedBox(height: 12)],
                  if (mine?.manager ?? false) ...[
                    PrimaryButton(label: st('teamPage.manage'), onPressed: () => context.push('/team-manage/${team.id}').then((_) => _load())),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      if (page.conversationId != null)
                        Expanded(
                          child: WideButton(
                            icon: PhFill.chatsCircle,
                            label: st('teamPage.chat'),
                            onTap: () => context.push('/chat/${page.conversationId}', extra: team.name),
                          ),
                        ),
                      if (page.conversationId != null && mine == null && !team.archived) const SizedBox(width: 10),
                      if (mine == null && !team.archived)
                        Expanded(
                          child: WideButton(
                            icon: PhFill.sword,
                            label: st('teamPage.challenge'),
                            onTap: () => openScreen(context, '/opponents', extra: {'target': team.id}),
                          ),
                        ),
                    ],
                  ),
                  if (canRequest) ...[const SizedBox(height: 10), PrimaryButton(label: st('teamPage.requestToJoin'), onPressed: () => _apply(team))],
                  if (page.myRequestId != null) ...[
                    const SizedBox(height: 10),
                    Panel(
                      children: [
                        WithButtons(
                          buttons: [
                            SmallButton(
                              icon: PhBold.x,
                              label: st('teamPage.withdraw'),
                              onTap: () => _act(() => TeamActions.withdraw(page.myRequestId!), 'request_withdrawn'),
                            ),
                          ],
                          child: T(st('teamPage.requestPending')),
                        ),
                      ],
                    ),
                  ],
                  if ((team.description ?? '').trim().isNotEmpty) ...[const SizedBox(height: 18), T(team.description!.trim(), muted: true, size: 15)],
                  const SizedBox(height: 22),
                  Section(
                    title: st('teamPage.record'),
                    index: 1,
                    children: [
                      Row(
                        children: [
                          for (final (i, (v, l)) in [
                            (record.played, st('teamPage.played')),
                            (record.won, st('teamPage.won')),
                            (record.drawn, st('teamPage.drawn')),
                            (record.lost, st('teamPage.lost')),
                          ].indexed) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(
                              child: _Stat(value: v, label: l),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                  if (page.recruitment.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Section(
                      title: st('teamPage.recruiting'),
                      index: 2,
                      children: [
                        for (final r in page.recruitment)
                          Panel(
                            children: [
                              T(r.title, size: 16, weight: FontWeight.w700),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  if (r.positions.isEmpty) Tag(st('teamPage.anyPosition'), tone: c.accentText),
                                  for (final p in r.positions) Tag(st('enums.position.$p'), tone: c.accentText),
                                  Tag(st('teamPage.needed', {'count': r.needed})),
                                ],
                              ),
                              if ((r.description ?? '').trim().isNotEmpty) T(r.description!.trim(), muted: true),
                              T(st('teamPage.expires', {'date': formatDay(r.expiresAt)}), size: 12, color: c.faint),
                              if (mine == null && page.myRequestId == null)
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: SmallButton(
                                    icon: PhBold.userPlus,
                                    label: st('teamPage.apply'),
                                    tone: ButtonTone.accent,
                                    onTap: () => _apply(team, recruitment: r),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 22),
                  Section(
                    title: st('teamPage.members', {'count': page.members.length}),
                    index: 3,
                    children: [
                      Panel(
                        gap: 0,
                        padding: EdgeInsets.zero,
                        children: [
                          for (final (i, m) in page.members.indexed)
                            Tap(
                              depth: 0.99,
                              onTap: () => context.push('/player/${m.userId}'),
                              label: m.name,
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                                ),
                                child: Row(
                                  children: [
                                    Avatar(name: m.name, url: publicUrl('avatars', m.avatar), size: 40),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Ends(
                                        runGap: 4,
                                        start: T(m.name, weight: FontWeight.w600, maxLines: 2),
                                        end: Wrap(
                                          spacing: 4,
                                          runSpacing: 4,
                                          children: [
                                            if (m.role != 'player') Tag(st('teamPage.role.${m.role}'), tone: c.accentText),
                                            if (m.position != null) Tag(st('enums.position.${m.position}')),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (mine != null)
                        Select<String>(
                          label: st('teamPage.yourPosition'),
                          options: [for (final p in _positions) (p, st('enums.position.$p'))],
                          value: mine.position,
                          onChanged: (p) => _act(() => TeamActions.setMyPosition(team.id, p), 'saved'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Section(
                    title: st('teamPage.matches'),
                    index: 4,
                    children: [
                      if (page.matches.isEmpty)
                        T(st('teamPage.noMatches'), muted: true)
                      else
                        Panel(
                          gap: 0,
                          padding: EdgeInsets.zero,
                          children: [
                            for (final (i, m) in page.matches.indexed)
                              Tap(
                                depth: 0.99,
                                onTap: () => context.push('/match/${m.id}'),
                                label: m.title,
                                child: Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(PhRegular.soccerBall, size: 18, color: c.muted),
                                      const SizedBox(width: 10),
                                      Expanded(child: T(m.title, maxLines: 2)),
                                      if (m.result != null)
                                        Padding(
                                          padding: const EdgeInsetsDirectional.only(end: 8),
                                          child: Score(
                                            home: (m.result!['home_score'] as num?)?.toInt() ?? 0,
                                            away: (m.result!['away_score'] as num?)?.toInt() ?? 0,
                                            size: 18,
                                            color: c.ink,
                                          ),
                                        ),
                                      T(formatDay(m.startsAt), muted: true, size: 12),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  if (mine != null)
                    _DangerWide(
                      label: st('teamPage.leave'),
                      onTap: () async {
                        final ok = await confirmDialog(
                          context,
                          title: st('teamPage.leaveTitle'),
                          body: mine.role == 'captain' ? st('teamPage.leaveCaptain') : st('teamPage.leaveDescription'),
                          confirm: st('teamPage.leave'),
                          cancel: st('messages.cancel'),
                          destructive: true,
                        );
                        if (ok) await _act(() => TeamActions.leave(team.id), 'left_team');
                      },
                    )
                  else
                    Center(
                      child: ReportLink(target: 'team', id: team.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leadingWidth: GlassBack.width,
        leading: GlassBack(onTap: () => Navigator.of(context).maybePop()),
      ),
      body: AnnotatedRegion<SystemUiOverlayStyle>(value: phoneBars(context, lightIcons: true), child: body),
    );
  }
}

typedef Awaited = ({
  TeamDetail? team,
  List<Member> members,
  List<TeamMatch> matches,
  List<Recruitment> recruitment,
  String? myRequestId,
  String? conversationId,
});

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.line),
      ),
      child: Column(
        children: [
          Text(
            '$value',
            style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 30, height: 1.2, fontWeight: FontWeight.w700, color: c.ink),
          ),
          T(label, muted: true, size: 12, maxLines: 2, align: TextAlign.center),
        ],
      ),
    );
  }
}

class _DangerWide extends StatelessWidget {
  const _DangerWide({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      onTap: onTap,
      label: label,
      child: Container(
        height: 52,
        decoration: BoxDecoration(color: c.danger.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(999)),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(PhBold.signOut, size: 19, color: c.danger),
            const SizedBox(width: 8),
            T(label, weight: FontWeight.w700, color: c.danger),
          ],
        ),
      ),
    );
  }
}

/// Asking to join: a position and a few words.
class _ApplySheet extends StatefulWidget {
  const _ApplySheet({required this.title, this.position});

  final String title;
  final String? position;

  @override
  State<_ApplySheet> createState() => _ApplySheetState();
}

class _ApplySheetState extends State<_ApplySheet> {
  late String _position = widget.position ?? '';
  final _message = TextEditingController();

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        T(widget.title, size: 18, weight: FontWeight.w700),
        const SizedBox(height: 12),
        T(st('teamPage.yourPosition'), weight: FontWeight.w700),
        const SizedBox(height: 8),
        Choice<String>(
          options: [('', st('teamPage.anyPosition')), for (final p in _positions) (p, st('enums.position.$p'))],
          selected: {_position},
          onChanged: (s) => setState(() => _position = s.first),
        ),
        const SizedBox(height: 12),
        Field(label: st('teamPage.message'), placeholder: st('teamPage.messagePlaceholder'), controller: _message, lines: 3, maxLength: 300),
        const SizedBox(height: 12),
        PrimaryButton(
          label: st('teamPage.sendRequest'),
          onPressed: () => Navigator.pop(context, (position: _position.isEmpty ? null : _position, message: _message.text.trim())),
        ),
      ],
    ),
  );
}

/// A team's details (the site's TeamForm): name, city and area, description,
/// who sees it and how players join, level, format, formation, and (once it
/// exists) its home venue.
class TeamForm extends StatefulWidget {
  const TeamForm({super.key, required this.values, required this.busy, required this.onSubmit, this.editing = false});

  final TeamValues values;
  final bool busy, editing;
  final VoidCallback onSubmit;

  @override
  State<TeamForm> createState() => _TeamFormState();
}

class _TeamFormState extends State<TeamForm> {
  TeamValues get v => widget.values;
  late final _name = TextEditingController(text: v.name);
  late final _description = TextEditingController(text: v.description);
  late final _formation = TextEditingController(text: v.formation);
  List<({String id, String name})> _cities = const [];
  List<({String id, String cityId, String name})> _areas = const [];
  List<({String id, String name})> _venues = const [];
  String? _formationError;

  @override
  void initState() {
    super.initState();
    cities().then((l) => mounted ? setState(() => _cities = l) : null, onError: (_) {});
    areas().then((l) => mounted ? setState(() => _areas = l) : null, onError: (_) {});
    _name.addListener(() => setState(() => v.name = _name.text));
    _loadVenues();
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _formation.dispose();
    super.dispose();
  }

  Future<void> _loadVenues() async {
    if (!widget.editing || v.cityId.isEmpty) return;
    try {
      final rows = await _db.from('venues').select('id, name').eq('city_id', v.cityId).eq('is_hidden', false).order('name').limit(200);
      if (mounted) setState(() => _venues = [for (final r in rows) (id: r['id'] as String, name: r['name'] as String? ?? '')]);
    } catch (_) {}
  }

  void _submit() {
    v
      ..name = _name.text
      ..description = _description.text
      ..formation = _formation.text;
    if (!v.formationValid) return setState(() => _formationError = st('validation.invalid_formation'));
    setState(() => _formationError = null);
    FocusScope.of(context).unfocus();
    widget.onSubmit();
  }

  @override
  Widget build(BuildContext context) {
    final cityAreas = _areas.where((a) => a.cityId == v.cityId).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Field(label: st('teamForm.name'), controller: _name, maxLength: 60),
        const SizedBox(height: 16),
        Select<String>(
          label: st('teams.city'),
          options: [for (final x in _cities) (x.id, x.name)],
          value: v.cityId.isEmpty ? null : v.cityId,
          onChanged: (id) {
            setState(() {
              v
                ..cityId = id
                ..areaId = null
                ..homeVenueId = null;
            });
            _loadVenues();
          },
        ),
        if (cityAreas.isNotEmpty) ...[
          const SizedBox(height: 16),
          Select<String>(
            label: st('teams.area'),
            options: [('', st('teams.anyArea')), for (final a in cityAreas) (a.id, a.name)],
            value: v.areaId ?? '',
            onChanged: (a) => setState(() => v.areaId = a.isEmpty ? null : a),
          ),
        ],
        const SizedBox(height: 16),
        Field(label: st('teamForm.description'), controller: _description, lines: 4, maxLength: 1000),
        const SizedBox(height: 16),
        T(st('teamForm.visibility'), weight: FontWeight.w600, size: 14),
        const SizedBox(height: 8),
        Choice<String>(
          options: [('public', st('teamForm.public')), ('private', st('teamForm.private'))],
          selected: {v.visibility},
          onChanged: (s) => setState(() => v.visibility = s.first),
        ),
        const SizedBox(height: 16),
        T(st('teamForm.joinPolicy'), weight: FontWeight.w600, size: 14),
        const SizedBox(height: 8),
        Choice<String>(
          options: [('request', st('teamForm.policyRequest')), ('invite_only', st('teamForm.policyInvite'))],
          selected: {v.joinPolicy},
          onChanged: (s) => setState(() => v.joinPolicy = s.first),
        ),
        const SizedBox(height: 16),
        T(st('teamForm.skill'), weight: FontWeight.w600, size: 14),
        const SizedBox(height: 8),
        Choice<String>(
          options: [('', st('teamForm.anyLevel')), for (final s in _skills) (s, st('enums.skill.$s'))],
          selected: {v.skill ?? ''},
          onChanged: (s) => setState(() => v.skill = s.first.isEmpty ? null : s.first),
        ),
        const SizedBox(height: 16),
        Field(
          label: st('teamForm.formation'),

          placeholder: '2-2-1',
          controller: _formation,
          ltr: true,
          maxLength: 14,
          keyboardType: TextInputType.datetime,
          error: _formationError,
        ),
        if (widget.editing && _venues.isNotEmpty) ...[
          const SizedBox(height: 16),
          Select<String>(
            label: st('teamForm.homeVenue'),
            options: [('', '-'), for (final x in _venues) (x.id, x.name)],
            value: v.homeVenueId ?? '',
            onChanged: (x) => setState(() => v.homeVenueId = x.isEmpty ? null : x),
          ),
        ],
        const SizedBox(height: 18),
        PrimaryButton(
          label: widget.editing ? st('teamForm.save') : st('teamForm.create'),
          busy: widget.busy,
          onPressed: _name.text.trim().length < 2 || v.cityId.isEmpty ? null : _submit,
        ),
      ],
    );
  }
}

/// A new team (the site's /teams/new): its creator is the captain; then its management opens.
class NewTeamScreen extends ConsumerStatefulWidget {
  const NewTeamScreen({super.key});

  @override
  ConsumerState<NewTeamScreen> createState() => _NewTeamScreenState();
}

class _NewTeamScreenState extends ConsumerState<NewTeamScreen> {
  late final _v = TeamValues(cityId: ref.read(authProvider).profile?.cityId ?? '');
  bool _busy = false;
  String? _error;

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await TeamActions.create(_v);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      context.pushReplacement('/team-manage/$id');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(dbCode(e));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => FormPage(
    title: st('teams.create'),
    children: [
      if (_error != null) Notice(_error!),
      TeamForm(values: _v, busy: _busy, onSubmit: _create),
    ],
  );
}

/// Running a team (the site's /teams/[id]/manage), for its captain and
/// managers: join requests, the squad and roles, inviting players, adverts
/// for missing positions, the crest and details, and archiving. Every action
/// is checked again by the database.
class ManageTeamScreen extends ConsumerStatefulWidget {
  const ManageTeamScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<ManageTeamScreen> createState() => _ManageTeamScreenState();
}

class _ManageTeamScreenState extends ConsumerState<ManageTeamScreen> {
  TeamDetail? _team;
  TeamValues? _values;
  List<Member> _members = const [];
  ({
    List<({String id, String userId, String? position, String? message, String name, String? avatar})> requests,
    List<({String id, String name, String? personId})> invitations,
    List<Recruitment> recruitment,
  })?
  _extra;
  ({Tone tone, String text})? _notice;
  bool _busy = false, _uploading = false;
  final _q = TextEditingController();
  List<({String id, String name, String? avatar})>? _found;
  final _adTitle = TextEditingController();
  final _adPlayers = TextEditingController(text: '1');
  final _adDescription = TextEditingController();
  Set<String> _adPositions = {};
  String _adSkill = '';
  int _adDays = 14;

  @override
  void initState() {
    super.initState();
    _adTitle.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    for (final c in [_q, _adTitle, _adPlayers, _adDescription]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait<dynamic>([getTeam(widget.id), teamMembers(widget.id), loadTeamManage(widget.id)]);
      if (!mounted) return;
      setState(() {
        _team = r[0] as TeamDetail?;
        _values ??= _team == null ? null : TeamValues.of(_team!);
        _members = r[1] as List<Member>;
        _extra = r[2] as dynamic;
      });
    } catch (e) {
      if (mounted) setState(() => _notice = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _act(Future<void> Function() run, String success, [VoidCallback? after]) async {
    setState(() {
      _notice = null;
      _busy = true;
    });
    final n = await runTeamAction(run, success);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = n;
    });
    if (n.tone == Tone.success) after?.call();
    await _load();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.length < 2) return;
    final exclude = {..._members.map((m) => m.userId)};
    try {
      final people = await searchInvitees(q, exclude);
      if (mounted) setState(() => _found = [for (final p in people) (id: p.id, name: p.name, avatar: p.avatarPath)]);
    } catch (_) {}
  }

  Future<void> _uploadLogo(ImageSource source) async {
    final picked = await pickPicture(source, max: 800);
    if (picked == null || !mounted) return;
    setState(() => _uploading = true);
    final res = await siteUpload('/api/app/team-logo', field: 'logo', file: picked, fields: {'team_id': widget.id});
    if (!mounted) return;
    setState(() {
      _uploading = false;
      _notice = res.ok ? (tone: Tone.success, text: st('success.logo_updated')) : (tone: Tone.danger, text: errorText(res.error));
    });
    if (res.ok) {
      HapticFeedback.mediumImpact();
      await _load();
    }
  }

  Future<void> _memberMenu(Member m, bool captain) async {
    final choice = await showSheet<String>(
      context,
      title: m.name,
      builder: (context) => Column(
        children: [
          SheetOption(icon: PhFill.userCircle, label: 'صفحة اللاعب', onTap: () => Navigator.pop(context, 'open')),
          if (captain)
            for (final r in ['player', 'manager', 'captain'])
              if (r != m.role)
                SheetOption(
                  icon: r == 'captain' ? PhFill.crown : (r == 'manager' ? PhFill.shield : PhFill.personSimpleRun),
                  label: '${st('teamManage.setRole')}: ${st('teamManage.role.$r')}',
                  onTap: () => Navigator.pop(context, 'role:$r'),
                ),
          SheetOption(icon: PhFill.userMinus, label: st('teamManage.remove'), onTap: () => Navigator.pop(context, 'remove')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'open') {
      context.push('/player/${m.userId}');
    } else if (choice.startsWith('role:')) {
      await _act(() => TeamActions.setRole(widget.id, m.userId, choice.substring(5)), 'role_updated');
    } else if (choice == 'remove') {
      final ok = await confirmDialog(
        context,
        title: st('teamManage.removeTitle', {'name': m.name}),
        confirm: st('teamManage.remove'),
        cancel: st('messages.cancel'),
        destructive: true,
      );
      if (ok) await _act(() => TeamActions.remove(widget.id, m.userId), 'member_removed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final team = _team;
    final extra = _extra;
    final me = ref.watch(authProvider.select((a) => a.userId));
    if (team == null || extra == null || _values == null) {
      return FormPage(
        title: st('teamPage.manage'),
        children: [
          if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
          const Skeleton(height: 120, radius: 22),
          const Skeleton(height: 220, radius: 22),
        ],
      );
    }
    final mine = _members.where((m) => m.userId == me).firstOrNull;
    // A screen guard only; the database decides who may do what.
    if (mine == null || !mine.manager) {
      return FormPage(
        title: st('teamManage.title', {'name': team.name}),
        children: [Notice(st('errors.forbidden'), tone: Tone.info)],
      );
    }
    final captain = mine.role == 'captain';
    return FormPage(
      title: st('teamManage.title', {'name': team.name}),
      gap: 24,
      children: [
        if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SmallButton(icon: PhBold.usersThree, label: st('teamManage.viewPublic'), onTap: () => context.push('/team/${team.id}')),
            SmallButton(
              icon: PhBold.users,
              label: st('teamManage.needPlayers'),
              onTap: () => context.push('/new-match', extra: team.id),
            ),
            SmallButton(
              icon: PhBold.sword,
              label: st('teamManage.findOpponent'),
              tone: ButtonTone.accent,
              onTap: () => openScreen(context, '/opponents', extra: {'team': team.id}),
            ),
          ],
        ),
        if (extra.requests.isNotEmpty)
          Section(
            title: st('teamManage.requests', {'count': extra.requests.length}),
            children: [
              for (final r in extra.requests)
                Panel(
                  children: [
                    Tap(
                      onTap: () => context.push('/player/${r.userId}'),
                      child: Row(
                        children: [
                          Avatar(name: r.name, url: publicUrl('avatars', r.avatar), size: 38),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                T(r.name, weight: FontWeight.w600),
                                T([if (r.position != null) st('enums.position.${r.position}'), ?r.message].join(' · '), muted: true, size: 12, maxLines: 2),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SmallButton(
                          icon: PhBold.check,
                          label: st('teamManage.approve'),
                          tone: ButtonTone.accent,
                          onTap: () => _act(() => TeamActions.decide(r.id, true), 'saved'),
                        ),
                        SmallButton(icon: PhBold.x, label: st('teamManage.reject'), onTap: () => _act(() => TeamActions.decide(r.id, false), 'saved')),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        Section(
          title: st('teamManage.roster'),
          children: [
            Panel(
              gap: 0,
              padding: EdgeInsets.zero,
              children: [
                for (final (i, m) in _members.indexed)
                  Builder(
                    builder: (context) {
                      final canEdit = m.userId != me && (captain || m.role == 'player');
                      return Tap(
                        depth: 0.99,
                        onTap: () => canEdit ? _memberMenu(m, captain) : context.push('/player/${m.userId}'),
                        label: m.name,
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            border: i == 0 ? null : Border(top: BorderSide(color: c.line)),
                          ),
                          child: Row(
                            children: [
                              PersonTap(
                                id: m.userId,
                                name: m.name,
                                child: Avatar(name: m.name, url: publicUrl('avatars', m.avatar), size: 38),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Ends(
                                  runGap: 4,
                                  start: T(m.name, weight: FontWeight.w600, maxLines: 2),
                                  end: Tag(st('teamManage.role.${m.role}'), tone: m.role == 'player' ? null : c.accentText),
                                ),
                              ),
                              if (canEdit) ...[const SizedBox(width: 6), Icon(PhRegular.slidersHorizontal, size: 18, color: c.faint)],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
        Section(
          title: st('teamManage.invite'),
          children: [
            TextField(
              controller: _q,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hint: Hint(st('teamManage.searchPlayers')),
                prefixIcon: Icon(PhRegular.magnifyingGlass, color: c.muted),
                suffixIcon: IconButton(
                  icon: Icon(PhBold.arrowLeft, color: c.accentText),
                  tooltip: st('teamManage.search'),
                  onPressed: _search,
                ),
              ),
            ),
            if (_found != null && _found!.isEmpty) T(st('teamManage.noPlayersFound'), muted: true),
            for (final p in _found ?? const <({String id, String name, String? avatar})>[])
              WithButtons(
                buttons: [
                  SmallButton(
                    icon: PhBold.userPlus,
                    label: st('teamManage.sendInvite'),
                    tone: ButtonTone.accent,
                    onTap: () => _act(
                      () => TeamActions.invite(team.id, p.id),
                      'invitation_sent',
                      () => setState(() => _found = _found?.where((x) => x.id != p.id).toList()),
                    ),
                  ),
                ],
                child: PersonTap(
                  id: p.id,
                  name: p.name,
                  child: Row(
                    children: [
                      Avatar(name: p.name, url: publicUrl('avatars', p.avatar), size: 34),
                      const SizedBox(width: 10),
                      Expanded(child: T(p.name, maxLines: 2)),
                    ],
                  ),
                ),
              ),
            for (final i in extra.invitations)
              WithButtons(
                buttons: [SmallButton(icon: PhBold.x, label: st('teamManage.revoke'), onTap: () => _act(() => TeamActions.revoke(i.id), 'invitation_revoked'))],
                child: PersonTap(id: i.personId, name: i.name, child: T(st('teamManage.invited', {'name': i.name}), muted: true)),
              ),
          ],
        ),
        Section(
          title: st('teamManage.recruitment'),
          children: [
            Panel(
              gap: 14,
              children: [
                Field(label: st('teamManage.recruitTitle'), placeholder: st('teamManage.recruitTitlePlaceholder'), controller: _adTitle, maxLength: 100),
                T(st('teamManage.recruitPositions'), weight: FontWeight.w600, size: 14),
                Choice<String>(
                  multiple: true,
                  options: [for (final p in _positions) (p, st('enums.position.$p'))],
                  selected: _adPositions,
                  onChanged: (s) => setState(() => _adPositions = s),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Field(
                        label: st('teamManage.playersNeeded'),
                        controller: _adPlayers,
                        keyboardType: TextInputType.number,
                        formatters: [FilteringTextInputFormatter.digitsOnly],
                        maxLength: 2,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Select<int>(
                        label: st('teamManage.expiresIn'),
                        wheel: true,
                        options: [
                          for (final d in const [3, 7, 14, 30, 60]) (d, st('teamManage.days', {'count': d})),
                        ],
                        value: _adDays,
                        onChanged: (d) => setState(() => _adDays = d),
                      ),
                    ),
                  ],
                ),
                T(st('teamManage.skill'), weight: FontWeight.w600, size: 14),
                Choice<String>(
                  options: [('', st('teamManage.anyLevel')), for (final s in _skills) (s, st('enums.skill.$s'))],
                  selected: {_adSkill},
                  onChanged: (s) => setState(() => _adSkill = s.first),
                ),
                Field(label: st('teamManage.recruitDescription'), controller: _adDescription, lines: 3, maxLength: 1000),
                PrimaryButton(
                  label: st('teamManage.publishRecruitment'),
                  busy: _busy,
                  onPressed: _adTitle.text.trim().length < 3
                      ? null
                      : () => _act(
                          () => TeamActions.recruit(
                            team.id,
                            title: _adTitle.text.trim(),
                            description: _adDescription.text.trim().isEmpty ? null : _adDescription.text.trim(),
                            positions: [
                              for (final p in _positions)
                                if (_adPositions.contains(p)) p,
                            ],
                            playersNeeded: (int.tryParse(_adPlayers.text) ?? 1).clamp(1, 30),
                            skill: _adSkill.isEmpty ? null : _adSkill,
                            days: _adDays,
                          ),
                          'recruitment_published',
                          () => setState(() {
                            _adTitle.clear();
                            _adDescription.clear();
                            _adPlayers.text = '1';
                            _adPositions = {};
                            _adSkill = '';
                            _adDays = 14;
                          }),
                        ),
                ),
              ],
            ),
            for (final r in extra.recruitment)
              Panel(
                children: [
                  WithButtons(
                    min: 170,
                    buttons: [
                      if (r.open())
                        SmallButton(
                          icon: PhBold.x,
                          label: st('teamManage.close'),
                          onTap: () => _act(() => TeamActions.closeRecruitment(r.id), 'recruitment_closed'),
                        ),
                    ],
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              T(r.title, weight: FontWeight.w600),
                              T(formatDay(r.expiresAt), muted: true, size: 12),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Tag(r.open() ? st('teamManage.open') : st('teamManage.closed'), tone: r.open() ? c.success : null),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
        Section(
          title: st('teamManage.details'),
          children: [
            Panel(
              children: [
                Row(
                  children: [
                    TeamLogo(path: team.logoPath, name: team.name, size: 72),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T(st('teamManage.logo'), weight: FontWeight.w700),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              SmallButton(icon: PhBold.image, label: 'المعرض', busy: _uploading, onTap: () => _uploadLogo(ImageSource.gallery)),
                              SmallButton(icon: PhBold.camera, label: 'الكاميرا', busy: _uploading, onTap: () => _uploadLogo(ImageSource.camera)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            TeamForm(values: _values!, editing: true, busy: _busy, onSubmit: () => _act(() => TeamActions.update(team.id, _values!), 'team_saved')),
          ],
        ),
        if (captain)
          Section(
            title: st('teamManage.dangerZone'),
            children: [
              _DangerWide(
                label: st('teamManage.archive'),
                onTap: () async {
                  final ok = await confirmDialog(
                    context,
                    title: st('teamManage.archiveTitle'),
                    body: st('teamManage.archiveDescription'),
                    confirm: st('teamManage.archive'),
                    cancel: st('messages.cancel'),
                    destructive: true,
                  );
                  if (ok && mounted) {
                    await _act(() => TeamActions.archive(team.id), 'team_archived', () {
                      if (mounted) context.go('/profile');
                    });
                  }
                },
              ),
            ],
          ),
      ],
    );
  }
}
