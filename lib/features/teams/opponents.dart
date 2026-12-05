import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode;
import '../../data/venues.dart' show areas;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

SupabaseClient get _db => Supabase.instance.client;

const _formats = ['5v5', '6v6', '7v7', '8v8', '9v9', '11v11'];
const _skills = ['beginner', 'intermediate', 'advanced'];
final _times = [for (var i = 0; i < 36; i++) '${(6 + i ~/ 2).toString().padLeft(2, '0')}:${i.isEven ? '00' : '30'}'];

typedef _Team = ({String id, String name, String cityId});
typedef _Request = Map<String, dynamic>;
typedef _Challenge = Map<String, dynamic>;

String _name(Object? team) => team is Map ? team['name'] as String? ?? '' : '';

/// Team against team (the site's /opponents): teams looking for a match,
/// challenges received and sent (accepting one schedules the match), the
/// member's teams' own requests, and challenging a team directly. Only
/// captains and managers act; the database checks each step.
class OpponentsScreen extends ConsumerStatefulWidget {
  const OpponentsScreen({super.key, this.teamId, this.targetId});

  /// The member's team to act for (from its management page).
  final String? teamId;

  /// A team to challenge directly (from its page).
  final String? targetId;

  @override
  ConsumerState<OpponentsScreen> createState() => _OpponentsScreenState();
}

class _OpponentsScreenState extends ConsumerState<OpponentsScreen> {
  List<_Team>? _teams;
  List<_Request> _open = const [], _mine = const [];
  List<_Challenge> _incoming = const [], _outgoing = const [];
  ({String id, String name})? _target;
  Map<String, String> _convs = const {};
  List<({String id, String cityId, String name})> _areas = const [];
  List<({String id, String name})> _venues = const [];
  String _tab = 'open';
  ({Tone tone, String text})? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    try {
      final managed = await _db.from('team_members').select('team:teams(id, name, city_id, is_archived)').eq('user_id', me).inFilter('role', [
        'captain',
        'manager',
      ]);
      final teams = <_Team>[
        for (final r in managed)
          if (r['team'] is Map && (r['team'] as Map)['is_archived'] != true)
            (id: (r['team'] as Map)['id'] as String, name: (r['team'] as Map)['name'] as String? ?? '', cityId: (r['team'] as Map)['city_id'] as String? ?? ''),
      ];
      final ids = teams.map((t) => t.id).toList();
      const ch = '*, challenger:teams!opponent_challenges_challenger_team_id_fkey(id, name), target:teams!opponent_challenges_target_team_id_fkey(id, name)';
      Future<dynamic> none() async => const [];
      final target = widget.targetId;
      final r = await Future.wait<dynamic>([
        _db
            .from('opponent_requests')
            .select('*, team:teams(id, name, skill_level), venue:venues(id, name)')
            .eq('status', 'open')
            .gt('latest_start', DateTime.now().toUtc().toIso8601String())
            .order('earliest_start')
            .limit(40),
        ids.isEmpty
            ? none()
            : _db.from('opponent_requests').select('*, team:teams(id, name)').inFilter('team_id', ids).order('created_at', ascending: false).limit(20),
        ids.isEmpty ? none() : _db.from('opponent_challenges').select(ch).inFilter('target_team_id', ids).order('created_at', ascending: false).limit(30),
        ids.isEmpty ? none() : _db.from('opponent_challenges').select(ch).inFilter('challenger_team_id', ids).order('created_at', ascending: false).limit(30),
        target != null && RegExp(r'^[0-9a-f-]{36}$').hasMatch(target)
            ? _db.from('teams').select('id, name').eq('id', target).maybeSingle()
            : Future.value(null),
        areas(),
        teams.isEmpty
            ? none()
            : _db
                  .from('venues')
                  .select('id, name')
                  .eq('city_id', (teams.where((t) => t.id == widget.teamId).firstOrNull ?? teams.first).cityId)
                  .eq('is_hidden', false)
                  .order('name')
                  .limit(200),
      ]);
      final incoming = (r[2] as List).whereType<Map<String, dynamic>>().toList();
      final outgoing = (r[3] as List).whereType<Map<String, dynamic>>().toList();
      final all = [...incoming, ...outgoing].map((c) => c['id'] as String).toList();
      var convs = <String, String>{};
      if (all.isNotEmpty) {
        final cs = await _db.from('conversations').select('id, challenge_id').inFilter('challenge_id', all);
        convs = {for (final x in cs) x['challenge_id'] as String: x['id'] as String};
      }
      if (!mounted) return;
      final t = r[4] as Map?;
      setState(() {
        _teams = teams;
        _open = (r[0] as List).whereType<Map<String, dynamic>>().where((x) => !ids.contains(x['team_id'])).toList();
        _mine = (r[1] as List).whereType<Map<String, dynamic>>().toList();
        _incoming = incoming;
        _outgoing = outgoing;
        _target = t == null ? null : (id: t['id'] as String, name: t['name'] as String? ?? '');
        _areas = r[5] as List<({String id, String cityId, String name})>;
        _venues = [for (final v in (r[6] as List).whereType<Map>()) (id: v['id'] as String, name: v['name'] as String? ?? '')];
        _convs = convs;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _teams ??= const [];
          _notice = (tone: Tone.danger, text: errorText(dbCode(e)));
        });
      }
    }
  }

  Future<void> _rpc(String fn, Map<String, dynamic> params, String success, [void Function(Object?)? then]) async {
    setState(() => _notice = null);
    try {
      final data = await _db.rpc(fn, params: params);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      setState(() => _notice = (tone: Tone.success, text: st('success.$success')));
      then?.call(data);
      await _load();
    } catch (e) {
      if (mounted) setState(() => _notice = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _challenge({_Request? request, ({String id, String name})? target}) async {
    final args = await showGlassSheet<Map<String, dynamic>>(
      context,
      builder: (_) => _ChallengeSheet(teams: _teams!, preferred: widget.teamId, venues: _venues, request: request, target: target),
    );
    if (args == null) return;
    await _rpc('send_challenge', args, 'challenge_sent', (_) => setState(() => _tab = 'outgoing'));
  }

  Future<void> _publish() async {
    final args = await showGlassSheet<Map<String, dynamic>>(
      context,
      builder: (_) => _RequestSheet(teams: _teams!, preferred: widget.teamId, venues: _venues, areas: _areas),
    );
    if (args == null) return;
    await _rpc('create_opponent_request', args, 'opponent_request_published');
  }

  Widget _line(IconData icon, String text) {
    final c = context.colors;
    return Row(
      children: [
        Icon(icon, size: 15, color: c.muted),
        const SizedBox(width: 6),
        Expanded(child: T(text, muted: true, size: 13)),
      ],
    );
  }

  Widget _challengeCard(_Challenge ch, List<Widget> actions) {
    final c = context.colors;
    final status = ch['status'] as String? ?? '';
    final conv = _convs[ch['id']];
    return Panel(
      children: [
        Row(
          children: [
            Expanded(child: T(st('opponents.challengeFrom', {'from': _name(ch['challenger']), 'to': _name(ch['target'])}), weight: FontWeight.w700)),
            Tag(
              st('opponents.status.$status'),
              tone: switch (status) {
                'accepted' => c.success,
                'pending' => c.warning,
                _ => null,
              },
            ),
          ],
        ),
        T(
          '${formatDateTime(ch['proposed_starts_at'] as String)} · ${st('opponents.minutes', {'count': ch['duration_minutes'] ?? 60})} · ${formatLabel(ch['format'] as String? ?? '')}',
          muted: true,
          size: 13,
        ),
        if ((ch['message'] as String? ?? '').isNotEmpty) T(ch['message'] as String, size: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ...actions,
            if (ch['match_id'] != null)
              SmallButton(icon: PhBold.soccerBall, label: st('opponents.viewMatch'), onTap: () => context.push('/match/${ch['match_id']}')),
            if (conv != null) SmallButton(icon: PhBold.chatsCircle, label: st('opponents.negotiate'), onTap: () => context.push('/chat/$conv')),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final teams = _teams;
    if (teams == null) {
      return FormPage(title: st('opponents.title'), children: [for (var i = 0; i < 4; i++) const Skeleton(height: 120, radius: 22)]);
    }
    final counts = {
      'open': _open.length,
      'incoming': _incoming.where((x) => x['status'] == 'pending').length,
      'outgoing': _outgoing.length,
      'mine': _mine.length,
    };
    final tabs = [
      'open',
      if (teams.isNotEmpty) ...['incoming', 'outgoing', 'mine'],
    ];
    String tabLabel(String x) => switch (x) {
      'open' => st('opponents.openRequests'),
      'incoming' => st('opponents.incoming'),
      'outgoing' => st('opponents.outgoing'),
      _ => st('opponents.myRequests'),
    };
    return FormPage(
      title: st('opponents.title'),
      gap: 16,
      children: [
        T(st('opponents.description'), muted: true),
        if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
        if (teams.isEmpty)
          Panel(
            children: [
              T(st('opponents.needTeamTitle'), weight: FontWeight.w700),
              T(st('opponents.needTeamBody'), muted: true),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SmallButton(icon: PhBold.plus, label: st('opponents.createTeam'), tone: ButtonTone.accent, onTap: () => context.push('/team-new')),
              ),
            ],
          ),
        if (_target != null && teams.isNotEmpty)
          PrimaryButton(
            label: st('opponents.directChallenge', {'name': _target!.name}),
            onPressed: () => _challenge(target: _target),
          ),
        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final x in tabs) ...[
                Semantics(
                  selected: _tab == x,
                  button: true,
                  child: Tap(
                    depth: 0.95,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _tab = x);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _tab == x ? c.ink : c.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: _tab == x ? c.ink : c.line),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          T(tabLabel(x), weight: FontWeight.w700, color: _tab == x ? c.bg : c.ink),
                          if (counts[x]! > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              constraints: const BoxConstraints(minWidth: 20),
                              height: 20,
                              padding: const EdgeInsets.symmetric(horizontal: 5),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: _tab == x ? c.accent : c.surface3, borderRadius: BorderRadius.circular(10)),
                              child: T('${counts[x]}', size: 11, weight: FontWeight.w700, color: _tab == x ? c.accentInk : c.muted),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        if (_tab == 'open')
          if (_open.isEmpty)
            EmptyState(icon: PhFill.sword, title: st('opponents.noOpenRequests'), body: st('opponents.noOpenRequestsBody'))
          else
            for (final r in _open)
              Panel(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Tap(
                          onTap: () => r['team'] is Map ? context.push('/team/${(r['team'] as Map)['id']}') : null,
                          child: T(_name(r['team']), size: 17, weight: FontWeight.w700),
                        ),
                      ),
                      Tag(formatLabel(r['format'] as String? ?? '')),
                      if ((r['team'] as Map?)?['skill_level'] is String) ...[
                        const SizedBox(width: 4),
                        Tag(st('enums.skill.${(r['team'] as Map)['skill_level']}'), tone: c.info),
                      ],
                    ],
                  ),
                  _line(
                    PhRegular.calendar,
                    st('opponents.window', {'from': formatDateTime(r['earliest_start'] as String), 'to': formatDateTime(r['latest_start'] as String)}),
                  ),
                  if ((r['area_ids'] as List? ?? const []).isNotEmpty)
                    _line(
                      PhRegular.mapPin,
                      '${st('opponents.areas')}: ${[for (final a in r['area_ids'] as List) ?_areas.where((x) => x.id == a).firstOrNull?.name].join('، ')}',
                    ),
                  if (r['venue'] is Map)
                    _line(PhRegular.mapTrifold, '${st('opponents.venue')}: ${_name(r['venue'])}')
                  else if ((r['venue_note'] as String? ?? '').isNotEmpty)
                    _line(PhRegular.mapTrifold, r['venue_note'] as String),
                  if (r['cost_per_team'] != null)
                    _line(PhRegular.money, st('opponents.costPerTeam', {'amount': formatPrice(r['cost_per_team'] as num, r['currency'] as String? ?? 'IQD')})),
                  if ((r['rules'] as String? ?? '').isNotEmpty) T(r['rules'] as String, muted: true, size: 13),
                  if (teams.isNotEmpty)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SmallButton(
                        icon: PhBold.sword,
                        label: st('opponents.challenge'),
                        tone: ButtonTone.accent,
                        onTap: () => _challenge(request: r),
                      ),
                    ),
                ],
              ),
        if (_tab == 'incoming')
          if (_incoming.isEmpty)
            EmptyState(icon: PhFill.sword, title: st('opponents.noIncoming'))
          else
            for (final ch in _incoming)
              _challengeCard(ch, [
                if (ch['status'] == 'pending') ...[
                  SmallButton(
                    icon: PhBold.check,
                    label: st('opponents.accept'),
                    tone: ButtonTone.accent,
                    // Accepting schedules the match; it opens.
                    onTap: () => _rpc('respond_challenge', {'p_challenge_id': ch['id'], 'p_accept': true}, 'saved', (match) {
                      if (match is String && mounted) context.push('/match/$match');
                    }),
                  ),
                  SmallButton(
                    icon: PhBold.x,
                    label: st('opponents.decline'),
                    onTap: () => _rpc('respond_challenge', {'p_challenge_id': ch['id'], 'p_accept': false}, 'challenge_declined'),
                  ),
                ],
              ]),
        if (_tab == 'outgoing')
          if (_outgoing.isEmpty)
            EmptyState(icon: PhFill.sword, title: st('opponents.noOutgoing'))
          else
            for (final ch in _outgoing)
              _challengeCard(ch, [
                if (ch['status'] == 'pending')
                  SmallButton(
                    icon: PhBold.x,
                    label: st('opponents.withdraw'),
                    onTap: () => _rpc('withdraw_challenge', {'p_challenge_id': ch['id']}, 'challenge_withdrawn'),
                  ),
              ]),
        if (_tab == 'mine') ...[
          PrimaryButton(label: st('opponents.publishRequest'), onPressed: _publish),
          for (final r in _mine)
            Panel(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T('${_name(r['team'])} · ${formatLabel(r['format'] as String? ?? '')}', weight: FontWeight.w700),
                          T(formatDateTime(r['earliest_start'] as String), muted: true, size: 12),
                        ],
                      ),
                    ),
                    Tag(st('opponents.requestStatus.${r['status']}'), tone: r['status'] == 'open' ? c.success : null),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    if (r['status'] == 'open')
                      SmallButton(
                        icon: PhBold.x,
                        label: st('opponents.close'),
                        onTap: () => _rpc('close_opponent_request', {'p_request_id': r['id']}, 'opponent_request_closed'),
                      ),
                    if (r['match_id'] != null)
                      SmallButton(icon: PhBold.soccerBall, label: st('opponents.viewMatch'), onTap: () => context.push('/match/${r['match_id']}')),
                  ],
                ),
              ],
            ),
        ],
      ],
    );
  }
}

/// A day and an hour, side by side (Apple's wheel on iPhone).
class _When extends StatelessWidget {
  const _When({required this.label, required this.day, required this.time, required this.onDay, required this.onTime});

  final String label, day, time;
  final ValueChanged<String> onDay, onTime;

  @override
  Widget build(BuildContext context) {
    final days = comingDays(30);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 13,
          child: Select<String>(label: label, wheel: true, options: [for (final d in days) (d.date, d.label)], value: day, onChanged: onDay),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 10,
          child: Select<String>(label: 'الساعة', wheel: true, options: [for (final t in _times) (t, clock(t))], value: time, onChanged: onTime),
        ),
      ],
    );
  }
}

class _ChallengeSheet extends StatefulWidget {
  const _ChallengeSheet({required this.teams, required this.venues, this.preferred, this.request, this.target});

  final List<_Team> teams;
  final List<({String id, String name})> venues;
  final String? preferred;
  final _Request? request;
  final ({String id, String name})? target;

  @override
  State<_ChallengeSheet> createState() => _ChallengeSheetState();
}

class _ChallengeSheetState extends State<_ChallengeSheet> {
  late String _team = widget.teams.where((t) => t.id == widget.preferred).firstOrNull?.id ?? widget.teams.firstOrNull?.id ?? '';
  late String _day, _time;
  int _duration = 60;
  late String _format = widget.request?['format'] as String? ?? '5v5';
  String _venue = '';
  final _cost = TextEditingController();
  final _message = TextEditingController();

  @override
  void initState() {
    super.initState();
    final start = widget.request != null ? baghdadParts(widget.request!['earliest_start'] as String) : (day: comingDays(2)[1].date, time: '20:00');
    _day = start.day;
    _time = _times.contains(start.time) ? start.time : '20:00';
  }

  @override
  void dispose() {
    _cost.dispose();
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          T(
            widget.target != null ? st('opponents.directChallenge', {'name': widget.target!.name}) : '${st('opponents.challenge')} · ${_name(r?['team'])}',
            size: 18,
            weight: FontWeight.w700,
          ),
          const SizedBox(height: 14),
          T(st('opponents.yourTeam'), weight: FontWeight.w600, size: 14),
          const SizedBox(height: 8),
          Choice<String>(options: [for (final t in widget.teams) (t.id, t.name)], selected: {_team}, onChanged: (s) => setState(() => _team = s.first)),
          if (r != null) ...[
            const SizedBox(height: 10),
            T(
              st('opponents.window', {'from': formatDateTime(r['earliest_start'] as String), 'to': formatDateTime(r['latest_start'] as String)}),
              muted: true,
              size: 13,
            ),
          ],
          const SizedBox(height: 14),
          _When(label: st('opponents.proposedStart'), day: _day, time: _time, onDay: (d) => setState(() => _day = d), onTime: (t) => setState(() => _time = t)),
          const SizedBox(height: 14),
          T(st('opponents.duration'), weight: FontWeight.w600, size: 14),
          const SizedBox(height: 8),
          Choice<int>(
            options: [
              for (final d in const [60, 90, 120]) (d, st('opponents.minutes', {'count': d})),
            ],
            selected: {_duration},
            onChanged: (s) => setState(() => _duration = s.first),
          ),
          if (r == null) ...[
            const SizedBox(height: 14),
            T(st('opponents.format'), weight: FontWeight.w600, size: 14),
            const SizedBox(height: 8),
            Choice<String>(options: [for (final f in _formats) (f, formatLabel(f))], selected: {_format}, onChanged: (s) => setState(() => _format = s.first)),
          ],
          const SizedBox(height: 14),
          Select<String>(
            label: st('opponents.venue'),
            options: [('', st('opponents.noVenue')), for (final v in widget.venues) (v.id, v.name)],
            value: _venue,
            onChanged: (v) => setState(() => _venue = v),
          ),
          const SizedBox(height: 14),
          Field(
            label: st('opponents.costPerTeamLabel'),
            hint: st('opponents.currencyHint'),
            controller: _cost,
            keyboardType: TextInputType.number,
            formatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 9,
          ),
          const SizedBox(height: 14),
          Field(label: st('opponents.message'), controller: _message, lines: 3, maxLength: 1000),
          const SizedBox(height: 14),
          PrimaryButton(
            label: st('opponents.sendChallenge'),
            onPressed: _team.isEmpty
                ? null
                : () => Navigator.pop(context, <String, dynamic>{
                    'p_challenger_team_id': _team,
                    'p_request_id': ?r?['id'],
                    'p_target_team_id': ?widget.target?.id,
                    'p_start_local': '$_day $_time',
                    'p_duration_minutes': _duration,
                    if (r == null) 'p_format': _format,
                    if (_venue.isNotEmpty) 'p_venue_id': _venue,
                    if (_cost.text.isNotEmpty) 'p_cost_per_team': int.tryParse(_cost.text),
                    if (_message.text.trim().isNotEmpty) 'p_message': _message.text.trim(),
                  }),
          ),
        ],
      ),
    );
  }
}

class _RequestSheet extends StatefulWidget {
  const _RequestSheet({required this.teams, required this.venues, required this.areas, this.preferred});

  final List<_Team> teams;
  final List<({String id, String name})> venues;
  final List<({String id, String cityId, String name})> areas;
  final String? preferred;

  @override
  State<_RequestSheet> createState() => _RequestSheetState();
}

class _RequestSheetState extends State<_RequestSheet> {
  late String _team = widget.teams.where((t) => t.id == widget.preferred).firstOrNull?.id ?? widget.teams.firstOrNull?.id ?? '';
  String _format = '5v5';
  final _days = comingDays(30);
  late var _from = (day: _days[1].date, time: '18:00');
  late var _to = (day: _days[7].date, time: '23:00');
  String _skill = '', _venue = '';
  Set<String> _picked = {};
  final _cost = TextEditingController();
  final _venueNote = TextEditingController();
  final _rules = TextEditingController();

  @override
  void dispose() {
    for (final c in [_cost, _venueNote, _rules]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final city = widget.teams.where((t) => t.id == _team).firstOrNull?.cityId;
    final cityAreas = widget.areas.where((a) => a.cityId == city).toList();
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          T(st('opponents.publishRequest'), size: 18, weight: FontWeight.w700),
          const SizedBox(height: 14),
          T(st('opponents.yourTeam'), weight: FontWeight.w600, size: 14),
          const SizedBox(height: 8),
          Choice<String>(options: [for (final t in widget.teams) (t.id, t.name)], selected: {_team}, onChanged: (s) => setState(() => _team = s.first)),
          const SizedBox(height: 14),
          T(st('opponents.format'), weight: FontWeight.w600, size: 14),
          const SizedBox(height: 8),
          Choice<String>(options: [for (final f in _formats) (f, formatLabel(f))], selected: {_format}, onChanged: (s) => setState(() => _format = s.first)),
          const SizedBox(height: 14),
          _When(
            label: st('opponents.earliest'),
            day: _from.day,
            time: _from.time,
            onDay: (d) => setState(() => _from = (day: d, time: _from.time)),
            onTime: (t) => setState(() => _from = (day: _from.day, time: t)),
          ),
          const SizedBox(height: 14),
          _When(
            label: st('opponents.latest'),
            day: _to.day,
            time: _to.time,
            onDay: (d) => setState(() => _to = (day: d, time: _to.time)),
            onTime: (t) => setState(() => _to = (day: _to.day, time: t)),
          ),
          const SizedBox(height: 14),
          T(st('opponents.skill'), weight: FontWeight.w600, size: 14),
          const SizedBox(height: 8),
          Choice<String>(
            options: [('', st('opponents.anyLevel')), for (final s in _skills) (s, st('enums.skill.$s'))],
            selected: {_skill},
            onChanged: (s) => setState(() => _skill = s.first),
          ),
          const SizedBox(height: 14),
          Field(
            label: st('opponents.costPerTeamLabel'),
            hint: st('opponents.currencyHint'),
            controller: _cost,
            keyboardType: TextInputType.number,
            formatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 9,
          ),
          const SizedBox(height: 14),
          Select<String>(
            label: st('opponents.venue'),
            options: [('', st('opponents.noVenue')), for (final v in widget.venues) (v.id, v.name)],
            value: _venue,
            onChanged: (v) => setState(() => _venue = v),
          ),
          const SizedBox(height: 14),
          Field(label: st('opponents.venueNote'), controller: _venueNote, maxLength: 300),
          if (cityAreas.isNotEmpty) ...[
            const SizedBox(height: 14),
            T(st('opponents.acceptableAreas'), weight: FontWeight.w600, size: 14),
            const SizedBox(height: 8),
            Choice<String>(
              multiple: true,
              options: [for (final a in cityAreas) (a.id, a.name)],
              selected: _picked,
              onChanged: (s) => setState(() => _picked = s),
            ),
          ],
          const SizedBox(height: 14),
          Field(label: st('opponents.rules'), controller: _rules, lines: 3, maxLength: 1000),
          const SizedBox(height: 14),
          PrimaryButton(
            label: st('opponents.publish'),
            onPressed: _team.isEmpty
                ? null
                : () => Navigator.pop(context, <String, dynamic>{
                    'p_team_id': _team,
                    'p_earliest_local': '${_from.day} ${_from.time}',
                    'p_latest_local': '${_to.day} ${_to.time}',
                    'p_format': _format,
                    'p_area_ids': _picked.toList(),
                    if (_skill.isNotEmpty) 'p_skill_level': _skill,
                    if (_venue.isNotEmpty) 'p_venue_id': _venue,
                    if (_venueNote.text.trim().isNotEmpty) 'p_venue_note': _venueNote.text.trim(),
                    if (_cost.text.isNotEmpty) 'p_cost_per_team': int.tryParse(_cost.text),
                    if (_rules.text.trim().isNotEmpty) 'p_rules': _rules.text.trim(),
                  }),
          ),
        ],
      ),
    );
  }
}
