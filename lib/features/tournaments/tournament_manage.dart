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
import '../../data/tournaments.dart';
import '../../data/venues.dart' show cities;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import 'tournaments.dart';

const _formats = ['5v5', '6v6', '7v7', '8v8', '9v9', '11v11'];
final _times = [for (var i = 0; i < 36; i++) '${(6 + i ~/ 2).toString().padLeft(2, '0')}:${i.isEven ? '00' : '30'}'];

/// What the organizer can do next, by the tournament's stage.
({bool canGenerate, bool knockoutNext}) nextStep(Tournament t, List<Fixture> fixtures) {
  final groups = fixtures.where((f) => f.stage == 'group');
  final groupDone = groups.isNotEmpty && groups.every((f) => f.status != 'scheduled');
  final first = t.status == 'registration_closed' && fixtures.isEmpty;
  final knockout = t.status == 'in_progress' && t.structure == 'groups_knockout' && groupDone && !fixtures.any((f) => f.stage == 'knockout');
  return (canGenerate: first || knockout, knockoutNext: knockout);
}

/// A tournament's settings (the site's TournamentForm). Once registration has
/// opened, the structure and points stay as they are (`locked`), as on the site.
class TournamentForm extends StatefulWidget {
  const TournamentForm({super.key, required this.values, required this.busy, required this.onSubmit, this.editing = false, this.locked = false});

  final TournamentValues values;
  final bool busy, editing, locked;
  final VoidCallback onSubmit;

  @override
  State<TournamentForm> createState() => _TournamentFormState();
}

class _TournamentFormState extends State<TournamentForm> {
  TournamentValues get v => widget.values;
  late final _name = TextEditingController(text: v.name);
  late final _capacity = TextEditingController(text: '${v.capacity}');
  late final _minSize = TextEditingController(text: '${v.minTeamSize}');
  late final _groups = TextEditingController(text: '${v.groupCount}');
  late final _advance = TextEditingController(text: '${v.advancePerGroup}');
  late final _fee = TextEditingController(text: v.entryFee?.toString() ?? '');
  late final _win = TextEditingController(text: '${v.pointsWin}');
  late final _draw = TextEditingController(text: '${v.pointsDraw}');
  late final _loss = TextEditingController(text: '${v.pointsLoss}');
  late final _texts = {
    'description': TextEditingController(text: v.description),
    'eligibility': TextEditingController(text: v.eligibility),
    'rules': TextEditingController(text: v.rules),
    'prizes': TextEditingController(text: v.prizes),
  };
  List<({String id, String name})> _cities = const [];
  List<({String id, String name})> _venues = const [];
  final _days = comingDays(120);

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() => v.name = _name.text));
    cities().then((l) => mounted ? setState(() => _cities = l) : null, onError: (_) {});
    _loadVenues();
  }

  @override
  void dispose() {
    for (final c in [_name, _capacity, _minSize, _groups, _advance, _fee, _win, _draw, _loss, ..._texts.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadVenues() async {
    if (v.cityId.isEmpty) return;
    try {
      final rows = await Supabase.instance.client.from('venues').select('id, name').eq('city_id', v.cityId).eq('is_hidden', false).order('name').limit(200);
      if (mounted) setState(() => _venues = [for (final r in rows) (id: r['id'] as String, name: r['name'] as String? ?? '')]);
    } catch (_) {}
  }

  int _n(TextEditingController c, int fallback) => int.tryParse(c.text) ?? fallback;

  void _submit() {
    v
      ..name = _name.text
      ..capacity = _n(_capacity, 0)
      ..minTeamSize = _n(_minSize, 0)
      ..groupCount = _n(_groups, 0)
      ..advancePerGroup = _n(_advance, 0)
      ..entryFee = int.tryParse(_fee.text)
      ..pointsWin = _n(_win, 0)
      ..pointsDraw = _n(_draw, 0)
      ..pointsLoss = _n(_loss, 0)
      ..description = _texts['description']!.text
      ..eligibility = _texts['eligibility']!.text
      ..rules = _texts['rules']!.text
      ..prizes = _texts['prizes']!.text;
    FocusScope.of(context).unfocus();
    widget.onSubmit();
  }

  Widget _number(TextEditingController c, String label, {int max = 2, bool enabled = true}) => IgnorePointer(
    ignoring: !enabled,
    child: Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Field(label: label, controller: c, keyboardType: TextInputType.number, formatters: [FilteringTextInputFormatter.digitsOnly], maxLength: max),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final locked = widget.locked;
    final dayOptions = [for (final d in _days) (d.date, d.label)];
    const gap = SizedBox(height: 16);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Field(label: st('tournamentForm.name'), controller: _name, maxLength: 100),
        gap,
        Select<String>(
          label: st('tournamentForm.city'),
          options: [for (final x in _cities) (x.id, x.name)],
          value: v.cityId.isEmpty ? null : v.cityId,
          onChanged: (c) {
            setState(() {
              v
                ..cityId = c
                ..venueId = null;
            });
            _loadVenues();
          },
        ),
        gap,
        Select<String>(
          label: st('tournamentForm.venue'),
          options: [('', st('tournamentForm.noVenue')), for (final x in _venues) (x.id, x.name)],
          value: v.venueId ?? '',
          onChanged: (x) => setState(() => v.venueId = x.isEmpty ? null : x),
        ),
        gap,
        T(st('tournamentForm.matchFormat'), weight: FontWeight.w600, size: 14),
        const SizedBox(height: 8),
        Choice<String>(options: [for (final f in _formats) (f, formatLabel(f))], selected: {v.format}, onChanged: (s) => setState(() => v.format = s.first)),
        gap,
        T(st('tournamentForm.structure'), weight: FontWeight.w600, size: 14),
        const SizedBox(height: 8),
        if (locked)
          T(st('tournament.structureShort.${v.structure}'), weight: FontWeight.w600)
        else
          Choice<String>(
            options: [
              ('round_robin', st('tournamentForm.roundRobin')),
              ('single_elimination', st('tournamentForm.knockout')),
              ('groups_knockout', st('tournamentForm.groupsKnockout')),
            ],
            selected: {v.structure},
            onChanged: (s) => setState(() => v.structure = s.first),
          ),
        gap,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _number(_capacity, st('tournamentForm.capacity'))),
            const SizedBox(width: 10),
            Expanded(child: _number(_minSize, st('tournamentForm.minTeamSize'))),
          ],
        ),
        T(st('tournamentForm.minTeamSizeHint'), muted: true, size: 12),
        if (v.structure == 'groups_knockout') ...[
          gap,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _number(_groups, st('tournamentForm.groups'), enabled: !locked)),
              const SizedBox(width: 10),
              Expanded(child: _number(_advance, st('tournamentForm.advance'), max: 1, enabled: !locked)),
            ],
          ),
        ],
        gap,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 13,
              child: Select<String>(
                label: st('tournamentForm.deadline'),
                wheel: true,
                options: dayOptions,
                value: v.deadlineDay,
                onChanged: (d) => setState(() => v.deadlineDay = d),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 10,
              child: Select<String>(
                label: 'الساعة',
                wheel: true,
                options: [for (final t in _times) (t, clock(t))],
                value: _times.contains(v.deadlineTime) ? v.deadlineTime : '23:00',
                onChanged: (t) => setState(() => v.deadlineTime = t),
              ),
            ),
          ],
        ),
        gap,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Select<String>(
                label: st('tournamentForm.startsOn'),
                wheel: true,
                options: dayOptions,
                value: v.startsOn,
                onChanged: (d) => setState(() => v.startsOn = d),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Select<String>(
                label: st('tournamentForm.endsOn'),
                wheel: true,
                options: dayOptions,
                value: v.endsOn,
                onChanged: (d) => setState(() => v.endsOn = d),
              ),
            ),
          ],
        ),
        gap,
        Field(
          label: st('tournamentForm.entryFee'),
          hint: st('tournamentForm.entryFeeHint'),
          controller: _fee,
          keyboardType: TextInputType.number,
          formatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 9,
        ),
        gap,
        T(st('tournamentForm.points'), weight: FontWeight.w600, size: 14),
        T(st('tournamentForm.tiebreakers'), muted: true, size: 12),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _number(_win, st('tournamentForm.win'), enabled: !locked)),
            const SizedBox(width: 8),
            Expanded(child: _number(_draw, st('tournamentForm.draw'), enabled: !locked)),
            const SizedBox(width: 8),
            Expanded(child: _number(_loss, st('tournamentForm.loss'), enabled: !locked)),
          ],
        ),
        for (final k in ['description', 'eligibility', 'rules', 'prizes']) ...[
          gap,
          Field(label: st('tournamentForm.$k'), controller: _texts[k]!, lines: 4, maxLength: k == 'eligibility' || k == 'prizes' ? 1000 : 3000),
        ],
        const SizedBox(height: 18),
        PrimaryButton(label: widget.editing ? st('tournamentForm.save') : st('tournamentForm.create'), busy: widget.busy, onPressed: v.valid ? _submit : null),
      ],
    );
  }
}

/// A new tournament (the site's /tournaments/new): a draft until registration
/// opens; its management opens next.
class NewTournamentScreen extends ConsumerStatefulWidget {
  const NewTournamentScreen({super.key});

  @override
  ConsumerState<NewTournamentScreen> createState() => _NewTournamentScreenState();
}

class _NewTournamentScreenState extends ConsumerState<NewTournamentScreen> {
  late final TournamentValues _v;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final days = comingDays(30);
    _v = TournamentValues(cityId: ref.read(authProvider).profile?.cityId ?? '', deadlineDay: days[7].date, startsOn: days[14].date, endsOn: days[21].date);
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await TournamentActions.upsert(null, _v);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      context.pushReplacement('/tournament-manage/$id');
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
    title: st('tournament.create'),
    children: [
      T(st('tournamentForm.createDescription'), muted: true),
      if (_error != null) Notice(_error!),
      TournamentForm(values: _v, busy: _busy, onSubmit: _create),
    ],
  );
}

/// Running a tournament (the site's /tournaments/[id]/manage), its organizer
/// only: the stage it is at and the next step, registrations, fixtures and
/// results, announcements, and its settings while they can still change.
class ManageTournamentScreen extends ConsumerStatefulWidget {
  const ManageTournamentScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<ManageTournamentScreen> createState() => _ManageTournamentScreenState();
}

class _ManageTournamentScreenState extends ConsumerState<ManageTournamentScreen> {
  TournamentPage? _page;
  TournamentValues? _values;
  ({Tone tone, String text})? _notice;
  bool _busy = false;
  final _title = TextEditingController();
  final _body = TextEditingController();

  @override
  void initState() {
    super.initState();
    _title.addListener(() => setState(() {}));
    _body.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    try {
      final p = await loadTournament(widget.id, me);
      if (!mounted) return;
      final t = p.tournament;
      setState(() {
        _page = p;
        if (t != null) {
          final deadline = baghdadParts(t.deadline);
          _values ??= TournamentValues(
            name: t.name,
            cityId: t.cityId,
            venueId: t.venueId,
            format: t.format,
            structure: t.structure,
            capacity: t.capacity,
            groupCount: t.groupCount,
            advancePerGroup: t.advancePerGroup,
            minTeamSize: t.minTeamSize,
            deadlineDay: deadline.day,
            deadlineTime: deadline.time,
            startsOn: t.startsOn,
            endsOn: t.endsOn,
            entryFee: t.entryFee?.toInt(),
            description: t.description ?? '',
            eligibility: t.eligibility ?? '',
            rules: t.rules ?? '',
            prizes: t.prizes ?? '',
            pointsWin: t.points.win,
            pointsDraw: t.points.draw,
            pointsLoss: t.points.loss,
          );
        }
      });
    } catch (e) {
      if (mounted) setState(() => _notice = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _act(Future<Object?> Function() run, String success, [VoidCallback? after]) async {
    setState(() {
      _notice = null;
      _busy = true;
    });
    final n = await runTournamentAction(run, success);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = n;
    });
    if (n.tone == Tone.success) after?.call();
    await _load();
  }

  Future<void> _generate(Tournament t, TournamentPage page) async {
    final g = fixturesToGenerate(t, page.teams, page.fixtures);
    if (g == null) return setState(() => _notice = (tone: Tone.danger, text: errorText('not_enough_teams')));
    await _act(() => TournamentActions.saveFixtures(t.id, g), 'fixtures_generated');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final page = _page;
    final t = page?.tournament;
    final me = ref.watch(authProvider.select((a) => a.userId));
    if (page == null || t == null) {
      return FormPage(
        title: st('tournament.manage'),
        children: [
          if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
          const Skeleton(height: 140, radius: 22),
          const Skeleton(height: 240, radius: 22),
        ],
      );
    }
    // A screen guard only; every step is checked again by the database.
    if (t.organizerId != me) {
      return FormPage(
        title: t.name,
        children: [Notice(st('errors.forbidden'), tone: Tone.info)],
      );
    }
    final s = t.status;
    final names = {for (final x in page.teams) x.teamId: x.teamName};
    final approved = page.teams.where((x) => x.status == 'approved').length;
    final step = nextStep(t, page.fixtures);
    void setStatus(String status) => _act(() => TournamentActions.status(t.id, status), 'tournament_status_updated');
    return FormPage(
      title: t.name,
      gap: 24,
      children: [
        if (_notice != null) Notice(_notice!.text, tone: _notice!.tone),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SmallButton(icon: PhBold.trophy, label: st('tournamentManage.viewPublic'), onTap: () => context.push('/tournament/${t.id}')),
        ),
        Section(
          title: st('tournamentManage.lifecycle'),
          children: [
            Panel(
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Tag(st('tournament.status.$s'), tone: c.accentText),
                ),
                T(st('tournamentManage.statusHelp.$s'), muted: true),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (s == 'draft' || s == 'registration_closed')
                      SmallButton(
                        icon: PhBold.flag,
                        label: st('tournamentManage.openRegistration'),
                        tone: ButtonTone.accent,
                        onTap: () => setStatus('registration_open'),
                      ),
                    if (s == 'registration_open')
                      SmallButton(icon: PhBold.lock, label: st('tournamentManage.closeRegistration'), onTap: () => setStatus('registration_closed')),
                    if (step.canGenerate)
                      SmallButton(
                        icon: PhBold.treeStructure,
                        label: step.knockoutNext ? st('tournamentManage.generateKnockout') : st('tournamentManage.generateFixtures', {'count': approved}),
                        tone: ButtonTone.accent,
                        busy: _busy,
                        onTap: () => _generate(t, page),
                      ),
                    if (s == 'in_progress') SmallButton(icon: PhBold.medal, label: st('tournamentManage.complete'), onTap: () => setStatus('completed')),
                    if (s != 'completed' && s != 'cancelled')
                      SmallButton(
                        icon: PhBold.prohibit,
                        label: st('tournamentManage.cancel'),
                        tone: ButtonTone.danger,
                        onTap: () async {
                          if (await confirmDialog(
                            context,
                            title: st('tournamentManage.cancelTitle'),
                            body: st('tournamentManage.cancelDescription'),
                            confirm: st('tournamentManage.cancel'),
                            cancel: st('messages.cancel'),
                            destructive: true,
                          )) {
                            setStatus('cancelled');
                          }
                        },
                      ),
                  ],
                ),
                if (step.canGenerate) Notice(st('tournamentManage.generateNote'), tone: Tone.info),
              ],
            ),
          ],
        ),
        Section(
          title: st('tournamentManage.registrations', {'approved': approved, 'capacity': t.capacity}),
          children: [
            if (page.teams.isEmpty) T(st('tournamentManage.noRegistrations'), muted: true),
            for (final r in page.teams)
              Panel(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Tap(
                          onTap: () => context.push('/team/${r.teamId}'),
                          child: T(r.teamName, weight: FontWeight.w600),
                        ),
                      ),
                      Tag(
                        st('tournament.registration.${r.status}'),
                        tone: switch (r.status) {
                          'approved' => c.success,
                          'pending' => c.warning,
                          _ => null,
                        },
                      ),
                    ],
                  ),
                  if ((r.status == 'pending' || r.status == 'waitlisted') && (s == 'registration_open' || s == 'registration_closed'))
                    Wrap(
                      spacing: 8,
                      children: [
                        SmallButton(
                          icon: PhBold.check,
                          label: st('tournamentManage.approve'),
                          tone: ButtonTone.accent,
                          onTap: () => _act(() => TournamentActions.decide(r.id, true), 'saved'),
                        ),
                        SmallButton(
                          icon: PhBold.x,
                          label: st('tournamentManage.reject'),
                          onTap: () => _act(() => TournamentActions.decide(r.id, false), 'saved'),
                        ),
                      ],
                    ),
                ],
              ),
          ],
        ),
        if (page.fixtures.isNotEmpty)
          Section(
            title: st('tournamentManage.fixtures'),
            children: [
              FixtureList(
                fixtures: page.fixtures,
                names: names,
                organizer: true,
                managedTeamIds: const [],
                inProgress: s == 'in_progress',
                actions: (
                  result: (f, h, a, hp, ap) => _act(() => TournamentActions.result(f.id, h, a, hp, ap), 'result_saved'),
                  confirm: (f) => _act(() => TournamentActions.confirm(f.id), 'result_confirmed'),
                  dispute: (f, reason) => _act(() => TournamentActions.dispute(f.id, reason), 'result_disputed'),
                  schedule: (f, when, note) => _act(() => TournamentActions.schedule(f.id, when, note), 'saved'),
                ),
              ),
            ],
          ),
        Section(
          title: st('tournamentManage.announce'),
          children: [
            Panel(
              gap: 12,
              children: [
                Field(label: st('tournamentManage.announcementTitle'), controller: _title, maxLength: 120),
                Field(label: st('tournamentManage.announcementBody'), controller: _body, lines: 4, maxLength: 3000),
                PrimaryButton(
                  label: st('tournamentManage.post'),
                  busy: _busy,
                  onPressed: _title.text.trim().length < 3 || _body.text.trim().isEmpty
                      ? null
                      : () => _act(() => TournamentActions.announce(t.id, _title.text.trim(), _body.text.trim()), 'announcement_posted', () {
                          _title.clear();
                          _body.clear();
                        }),
                ),
              ],
            ),
          ],
        ),
        if ((s == 'draft' || s == 'registration_open' || s == 'registration_closed') && _values != null)
          Section(
            title: st('tournamentManage.settings'),
            children: [
              TournamentForm(
                values: _values!,
                editing: true,
                locked: s != 'draft',
                busy: _busy,
                onSubmit: () => _act(() => TournamentActions.upsert(t.id, _values!), 'tournament_saved'),
              ),
            ],
          ),
      ],
    );
  }
}
