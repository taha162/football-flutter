import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/share.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/live_hub.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/repository.dart' show dbCode;
import '../../data/tournament_logic.dart';
import '../../data/tournaments.dart';
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/layout.dart';
import '../../ui/phone_bars.dart';
import '../../ui/report.dart';
import '../../ui/score.dart';
import '../teams/teams.dart' show TeamLogo;

const _gold = Color(0xFFFFCE54);
const _plate = [Color(0xFF2B1D05), Color(0xFF5C3D07)];
final _times = [for (var i = 0; i < 36; i++) '${(6 + i ~/ 2).toString().padLeft(2, '0')}:${i.isEven ? '00' : '30'}'];

/// Runs a tournament action; the message in the site's words.
Future<({Tone tone, String text})> runTournamentAction(Future<Object?> Function() run, String success) async {
  try {
    final data = await run();
    HapticFeedback.mediumImpact();
    // Registering answers with how it went (approved, pending, waitlisted…).
    final key = data is String && RegExp(r'^[a-z_]+$').hasMatch(data) ? 'registration_$data' : success;
    return (tone: Tone.success, text: st('success.$key'));
  } catch (e) {
    return (tone: Tone.danger, text: errorText(dbCode(e)));
  }
}

/// A tournament in a list: a trophy plate with its name, structure, dates and how full it is.
class TournamentCard extends StatelessWidget {
  const TournamentCard({super.key, required this.t, this.manage = false});

  final TournamentRow t;
  final bool manage;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final open = t.status == 'registration_open';
    return Tap(
      depth: 0.98,
      onTap: () => context.push(manage ? '/tournament-manage/${t.id}' : '/tournament/${t.id}'),
      label: t.name,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: c.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _plate),
              ),
              child: Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: _gold.withValues(alpha: 0.18)),
                    child: const Icon(PhFill.trophy, size: 28, color: _gold),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Ends(
                      start: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T(t.name, size: 17, weight: FontWeight.w700, color: Colors.white, maxLines: 2),
                          T(st('tournament.structureShort.${t.structure}'), size: 13, color: Colors.white.withValues(alpha: 0.73)),
                        ],
                      ),
                      end: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(color: open ? c.accent : Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
                        child: T(st('tournament.status.${t.status}'), size: 11, weight: FontWeight.w700, color: open ? c.accentInk : Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(PhRegular.calendar, size: 15, color: c.muted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: T(
                          '${formatDay(dateOnly(t.startsOn))} – ${formatDay(dateOnly(t.endsOn))}${t.city != null ? ' · ${t.city}' : ''}',
                          muted: true,
                          size: 13,
                          maxLines: 2,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: (t.approved / math.max(1, t.capacity)).clamp(0, 1).toDouble(),
                      minHeight: 6,
                      backgroundColor: c.surface3,
                      color: const Color(0xFFD99A0B),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Ends(
                    runGap: 2,
                    start: T(
                      '${st('tournament.teamsCount', {'count': t.approved, 'capacity': t.capacity})}${t.pending > 0 ? ' · ${st('tournament.pendingCount', {'count': t.pending})}' : ''}',
                      size: 13,
                      weight: FontWeight.w600,
                    ),
                    end: open
                        ? T(st('tournament.registerBy', {'date': formatDay(t.deadline)}), size: 12, weight: FontWeight.w700, color: c.accentText)
                        : const SizedBox.shrink(),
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

/// Tournaments (the site's /tournaments): current or past, and the member's own to run.
class TournamentsScreen extends ConsumerStatefulWidget {
  const TournamentsScreen({super.key, this.mine = false});

  final bool mine;

  @override
  ConsumerState<TournamentsScreen> createState() => _TournamentsScreenState();
}

class _TournamentsScreenState extends ConsumerState<TournamentsScreen> with LiveScreen<TournamentsScreen> {
  late String _scope = widget.mine ? 'mine' : 'current';
  List<TournamentRow>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    live(topics: const ['tournaments'], onChange: _load, wait: const Duration(seconds: 2));
  }

  Future<void> _load() async {
    final scope = _scope;
    try {
      final rows = scope == 'mine' ? await myTournaments(ref.read(authProvider).userId ?? '') : await listTournaments(past: scope == 'past');
      if (mounted && scope == _scope) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return FormPage(
      title: 'البطولات',
      gap: 12,
      children: [
        PrimaryButton(label: st('tournament.create'), onPressed: () => context.push('/tournament-new')),
        Segmented<String>(
          // Under the page's title they need no word more.
          options: const [('current', 'الحالية'), ('past', 'السابقة'), ('mine', 'بطولاتي')],
          value: _scope,
          onChanged: (s) {
            setState(() {
              _scope = s;
              _rows = null;
            });
            _load();
          },
        ),
        if (_error != null) Notice(_error!),
        if (rows == null && _error == null)
          for (var i = 0; i < 3; i++) const Skeleton(height: 150, radius: 24)
        else if (rows != null && rows.isEmpty)
          EmptyState(
            icon: PhFill.trophy,
            title: _scope == 'mine' ? st('tournament.noneMine') : st('tournament.empty'),
            body: _scope == 'mine' ? null : st('tournament.emptyBody'),
          )
        else
          for (final (i, t) in (rows ?? const <TournamentRow>[]).indexed)
            Rise(
              key: ValueKey(t.id),
              index: i % 10,
              child: TournamentCard(t: t, manage: _scope == 'mine'),
            ),
      ],
    );
  }
}

/// A group's table: played, won, drawn, lost, goal difference, points; the qualifying places lit.
class StandingsTable extends StatelessWidget {
  const StandingsTable({
    super.key,
    required this.teamIds,
    required this.fixtures,
    required this.names,
    required this.rules,
    required this.order,
    this.highlight = 0,
  });

  final List<String> teamIds, order;
  final List<Fixture> fixtures;
  final Map<String, String> names;
  final PointsRules rules;
  final int highlight;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = computeStandings(teamIds, fixtures.map((f) => f.result).toList(), rules: rules, order: order);
    TextStyle cell([double size = 16]) =>
        TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: size, fontWeight: FontWeight.w700, color: c.ink);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.line),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = textScaleOf(context);
          final place = 22.0 * scale, col = (box.maxWidth < 340 ? 28.0 : 32.0) * scale;
          // A narrow phone, or large text, leaves too little for a name beside
          // six columns: the name takes a line of its own, the figures under it.
          final stacked = box.maxWidth - 24 - place - col * 6 < 92 * scale;
          Widget number(Widget child) => stacked ? Expanded(child: Whole(child)) : SizedBox(width: col, child: Whole(child));
          Widget line({required Widget lead, required Widget name, required List<Widget> figures}) => stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        SizedBox(width: place, child: lead),
                        Expanded(child: name),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(children: figures),
                  ],
                )
              : Row(
                  children: [
                    SizedBox(width: place, child: lead),
                    Expanded(child: name),
                    ...figures,
                  ],
                );
          return Column(
            children: [
              Container(
                color: c.surface2,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: line(
                  lead: const T('#', muted: true, size: 12),
                  name: T(st('tournament.team'), muted: true, size: 12),
                  figures: [
                    for (final k in ['played', 'won', 'drawn', 'lost', 'gd', 'points']) number(T(st('tournament.$k'), muted: true, size: 11, maxLines: 1)),
                  ],
                ),
              ),
              for (final (i, r) in rows.indexed)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: i < highlight ? c.accent.withValues(alpha: 0.11) : Colors.transparent,
                    border: Border(top: BorderSide(color: c.line)),
                  ),
                  child: line(
                    lead: Text('${i + 1}', style: cell().copyWith(color: i < highlight ? c.accentText : c.muted)),
                    name: T(names[r.teamId] ?? '-', weight: FontWeight.w600, maxLines: 2),
                    figures: [
                      for (final n in [r.played, r.won, r.drawn, r.lost]) number(Text('$n', style: cell())),
                      number(Text(r.goalDifference > 0 ? '+${r.goalDifference}' : '${r.goalDifference}', textDirection: TextDirection.ltr, style: cell())),
                      number(Text('${r.points}', style: cell(18))),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

typedef FixtureActions = ({
  void Function(Fixture f, int home, int away, int? hp, int? ap) result,
  void Function(Fixture f) confirm,
  void Function(Fixture f, String reason) dispute,
  void Function(Fixture f, String? when, String note) schedule,
});

/// The fixtures by round (groups, then the knockout rounds by name), each with
/// its score; the organizer records results and schedules, a team's manager
/// sends their result or disputes one.
class FixtureList extends StatelessWidget {
  const FixtureList({
    super.key,
    required this.fixtures,
    required this.names,
    required this.organizer,
    required this.managedTeamIds,
    required this.inProgress,
    required this.actions,
  });

  final List<Fixture> fixtures;
  final Map<String, String> names;
  final bool organizer, inProgress;
  final List<String> managedTeamIds;
  final FixtureActions actions;

  /// Fixtures grouped as the page shows them, in order: "g:A:1", "k:2"…
  static Map<String, List<Fixture>> grouped(List<Fixture> fixtures) {
    final groups = <String, List<Fixture>>{};
    for (final f in fixtures) {
      (groups[f.stage == 'group' ? 'g:${f.groupLabel ?? '-'}:${f.round}' : 'k:${f.round}'] ??= []).add(f);
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final knockoutRounds = fixtures.where((f) => f.stage == 'knockout').fold(0, (m, f) => math.max(m, f.round));
    final multipleGroups = fixtures.where((f) => f.stage == 'group').map((f) => f.groupLabel).toSet().length > 1;
    String label(String key) {
      final p = key.split(':');
      if (p[0] == 'k') {
        final n = roundName(int.parse(p[1]), knockoutRounds);
        return n == 'round_of' ? st('tournament.roundOf', {'count': math.pow(2, knockoutRounds - int.parse(p[1]) + 1)}) : st('tournament.$n');
      }
      return p[1] != '-' && multipleGroups
          ? st('tournament.groupRound', {'group': p[1], 'round': int.parse(p[2])})
          : st('tournament.round', {'round': int.parse(p[2])});
    }

    String team(String? id, bool bye) => id != null ? (names[id] ?? '-') : (bye ? st('tournament.bye') : st('tournament.tbd'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in grouped(fixtures).entries) ...[
          T(label(e.key), muted: true, weight: FontWeight.w700, size: 13),
          const SizedBox(height: 8),
          for (final f in e.value) ...[
            Builder(
              builder: (context) {
                final mine = f.home != null && f.away != null && (managedTeamIds.contains(f.home) || managedTeamIds.contains(f.away));
                final canSubmit = !organizer && inProgress && f.status == 'scheduled' && !f.isBye && mine && f.resultStatus != 'confirmed';
                final canDispute = !organizer && f.resultStatus == 'submitted' && mine;
                final canRecord = organizer && inProgress && !f.isBye && f.home != null && f.away != null;
                final done = f.status == 'completed';
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: c.line),
                  ),
                  child: Column(
                    children: [
                      LayoutBuilder(
                        builder: (context, room) {
                          final score = Container(
                            constraints: const BoxConstraints(minWidth: 76),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: ShapeDecoration(
                              color: done ? const Color(0xFF0F3A1F) : c.surface3,
                              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            child: Column(
                              children: [
                                if (f.homeScore != null && f.awayScore != null)
                                  Score(
                                    home: f.homeScore!,
                                    away: f.awayScore!,
                                    size: 22,
                                    color: done ? Colors.white : c.muted,
                                    semantics: '${team(f.home, f.isBye)} ${f.homeScore}، ${team(f.away, f.isBye)} ${f.awayScore}',
                                  )
                                else
                                  Text(
                                    'VS',
                                    style: TextStyle(
                                      fontFamily: Fonts.score,
                                      fontFeatures: Fonts.tabular,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      color: done ? Colors.white : c.muted,
                                    ),
                                  ),
                                if (f.homePens != null)
                                  T(
                                    '(${f.homePens}–${f.awayPens} ${st('tournament.pens')})',
                                    size: 10,
                                    color: done ? Colors.white.withValues(alpha: 0.67) : c.muted,
                                  ),
                              ],
                            ),
                          );
                          Widget side(String? id, TextAlign align) =>
                              T(team(id, f.isBye), weight: f.winner != null && f.winner == id ? FontWeight.w700 : FontWeight.w600, align: align, maxLines: 3);
                          // One above the other where a name wouldn't fit beside the score.
                          return room.maxWidth < 96 + 168 * textScaleOf(context)
                              ? Column(
                                  children: [
                                    side(f.home, TextAlign.center),
                                    const SizedBox(height: 6),
                                    score,
                                    const SizedBox(height: 6),
                                    side(f.away, TextAlign.center),
                                  ],
                                )
                              : Row(
                                  children: [
                                    Expanded(child: side(f.home, TextAlign.end)),
                                    const SizedBox(width: 10),
                                    score,
                                    const SizedBox(width: 10),
                                    Expanded(child: side(f.away, TextAlign.start)),
                                  ],
                                );
                        },
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (f.scheduledAt != null) T(formatDateTime(f.scheduledAt!), muted: true, size: 12),
                          if ((f.locationNote ?? '').isNotEmpty) T('· ${f.locationNote}', muted: true, size: 12),
                          if (f.isBye) Tag(st('tournament.byeAdvance')),
                          if (f.resultStatus == 'submitted') Tag(st('tournament.resultSubmitted'), tone: c.warning),
                          if (f.resultStatus == 'disputed') Tag(st('tournament.resultDisputed'), tone: c.danger),
                        ],
                      ),
                      if (f.disputeReason != null && (organizer || canDispute)) T(f.disputeReason!, color: c.danger, size: 12, align: TextAlign.center),
                      if (canRecord || canSubmit || canDispute) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (canRecord || canSubmit)
                              SmallButton(
                                icon: PhBold.listNumbers,
                                label: organizer ? st('tournament.recordResult') : st('tournament.submitResult'),
                                tone: ButtonTone.accent,
                                onTap: () async {
                                  final r = await showGlassSheet<(int, int, int?, int?)>(
                                    context,
                                    builder: (_) => _ScoreSheet(f: f, names: names),
                                  );
                                  if (r != null) actions.result(f, r.$1, r.$2, r.$3, r.$4);
                                },
                              ),
                            if (organizer && f.resultStatus == 'submitted')
                              SmallButton(icon: PhBold.check, label: st('tournament.confirmSubmitted'), onTap: () => actions.confirm(f)),
                            if (organizer && inProgress)
                              SmallButton(
                                icon: PhBold.calendar,
                                label: st('tournament.saveSchedule'),
                                onTap: () async {
                                  final r = await showGlassSheet<(String?, String)>(context, builder: (_) => _ScheduleSheet(f: f));
                                  if (r != null) actions.schedule(f, r.$1, r.$2);
                                },
                              ),
                            if (canDispute)
                              SmallButton(
                                icon: PhBold.warning,
                                label: st('tournament.dispute'),
                                tone: ButtonTone.danger,
                                onTap: () async {
                                  final reason = await askText(
                                    context,
                                    title: st('tournament.dispute'),
                                    label: st('tournament.disputeReason'),
                                    saveLabel: st('tournament.dispute'),
                                    maxLength: 300,
                                    required: true,
                                  );
                                  if (reason != null && reason.isNotEmpty) actions.dispute(f, reason);
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _ScoreSheet extends StatefulWidget {
  const _ScoreSheet({required this.f, required this.names});

  final Fixture f;
  final Map<String, String> names;

  @override
  State<_ScoreSheet> createState() => _ScoreSheetState();
}

class _ScoreSheetState extends State<_ScoreSheet> {
  late final _h = TextEditingController(text: widget.f.homeScore?.toString() ?? '');
  late final _a = TextEditingController(text: widget.f.awayScore?.toString() ?? '');
  late final _hp = TextEditingController(text: widget.f.homePens?.toString() ?? '');
  late final _ap = TextEditingController(text: widget.f.awayPens?.toString() ?? '');

  @override
  void initState() {
    super.initState();
    _h.addListener(() => setState(() {}));
    _a.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    for (final c in [_h, _a, _hp, _ap]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _box(TextEditingController ctl, String label, {bool big = true}) => Field(
    label: label,
    controller: ctl,
    keyboardType: TextInputType.number,
    formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
    ltr: true,
    style: big ? TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 26, fontWeight: FontWeight.w700, color: context.colors.ink) : null,
  );

  @override
  Widget build(BuildContext context) {
    final home = widget.names[widget.f.home] ?? '';
    final away = widget.names[widget.f.away] ?? '';
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          T(st('tournament.recordResult'), size: 18, weight: FontWeight.w700),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _box(_h, st('tournament.scoreFor', {'team': home}))),
              const SizedBox(width: 10),
              Expanded(child: _box(_a, st('tournament.scoreFor', {'team': away}))),
            ],
          ),
          if (widget.f.stage == 'knockout') ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _box(_hp, st('tournament.pensFor', {'team': home}), big: false)),
                const SizedBox(width: 10),
                Expanded(child: _box(_ap, st('tournament.pensFor', {'team': away}), big: false)),
              ],
            ),
          ],
          const SizedBox(height: 14),
          PrimaryButton(
            label: st('tournament.save'),
            onPressed: _h.text.isEmpty || _a.text.isEmpty
                ? null
                : () => Navigator.pop(context, (int.parse(_h.text), int.parse(_a.text), int.tryParse(_hp.text), int.tryParse(_ap.text))),
          ),
        ],
      ),
    );
  }
}

class _ScheduleSheet extends StatefulWidget {
  const _ScheduleSheet({required this.f});

  final Fixture f;

  @override
  State<_ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<_ScheduleSheet> {
  late String _day = widget.f.scheduledAt == null ? '' : baghdadParts(widget.f.scheduledAt!).day;
  late String _time = widget.f.scheduledAt == null ? '20:00' : baghdadParts(widget.f.scheduledAt!).time;
  late final _note = TextEditingController(text: widget.f.locationNote ?? '');

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final days = comingDays(60);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          T(st('tournament.scheduledAt'), size: 18, weight: FontWeight.w700),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 13,
                child: Select<String>(
                  label: st('tournament.scheduledAt'),
                  wheel: true,
                  options: [('', '-'), for (final d in days) (d.date, d.label)],
                  value: _day,
                  onChanged: (d) => setState(() => _day = d),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 10,
                child: Select<String>(
                  label: 'الساعة',
                  wheel: true,
                  options: [for (final t in _times) (t, clock(t))],
                  value: _times.contains(_time) ? _time : '20:00',
                  onChanged: (t) => setState(() => _time = t),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Field(label: st('tournament.location'), controller: _note, maxLength: 200),
          const SizedBox(height: 14),
          PrimaryButton(
            label: st('tournament.saveSchedule'),
            onPressed: () => Navigator.pop(context, (_day.isEmpty ? null : '$_day $_time', _note.text.trim())),
          ),
        ],
      ),
    );
  }
}

/// A tournament (the site's /tournaments/[id]): its plate, announcements,
/// standings by group, fixtures and results by round, what it's about, the
/// facts, registering one of the member's teams, and the teams in it.
class TournamentScreen extends ConsumerStatefulWidget {
  const TournamentScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<TournamentScreen> createState() => _TournamentScreenState();
}

class _TournamentScreenState extends ConsumerState<TournamentScreen> with LiveScreen<TournamentScreen> {
  TournamentPage? _page;
  String? _team;
  ({Tone tone, String text})? _notice;

  @override
  void initState() {
    super.initState();
    _load();
    // Teams, fixtures, results, announcements: the page reads again.
    live(topics: ['tournament:${widget.id}'], onChange: _load);
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    try {
      final p = await loadTournament(widget.id, me);
      if (mounted) setState(() => _page = p);
    } catch (e) {
      if (mounted) setState(() => _notice = (tone: Tone.danger, text: errorText(dbCode(e))));
    }
  }

  Future<void> _act(Future<Object?> Function() run, String success) async {
    setState(() => _notice = null);
    final n = await runTournamentAction(run, success);
    if (!mounted) return;
    setState(() => _notice = n);
    await _load();
  }

  FixtureActions get _fixtureActions => (
    result: (f, h, a, hp, ap) => _act(() => TournamentActions.result(f.id, h, a, hp, ap), 'result_saved'),
    confirm: (f) => _act(() => TournamentActions.confirm(f.id), 'result_confirmed'),
    dispute: (f, reason) => _act(() => TournamentActions.dispute(f.id, reason), 'result_disputed'),
    schedule: (f, when, note) => _act(() => TournamentActions.schedule(f.id, when, note), 'saved'),
  );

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
          const Skeleton(height: 200, radius: 30),
          const SizedBox(height: 14),
          const Skeleton(height: 240, radius: 22),
        ],
      );
    } else if (page.tournament == null) {
      body = EmptyState(icon: PhFill.trophy, title: st('errors.tournament_not_found'));
    } else {
      final t = page.tournament!;
      final organizer = me == t.organizerId;
      final names = {for (final x in page.teams) x.teamId: x.teamName};
      final approved = page.teams.where((x) => x.status == 'approved').toList();
      final order = approved.map((x) => x.teamId).toList();
      final myIds = page.managed.map((x) => x.id).toList();
      const live = ['pending', 'approved', 'waitlisted'];
      final registrable = page.managed.where((x) => !page.teams.any((r) => r.teamId == x.id && live.contains(r.status))).toList();
      final myRegs = page.teams.where((r) => myIds.contains(r.teamId) && live.contains(r.status)).toList();
      final groupFixtures = page.fixtures.where((f) => f.stage == 'group').toList();
      final groupLabels = approved.map((x) => x.groupLabel).whereType<String>().toSet().toList()..sort();
      final regOpen = t.registrationOpen();
      final chosen = _team ?? registrable.firstOrNull?.id;
      body = RefreshIndicator.adaptive(
        color: c.accentText,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.only(bottom: 48 + MediaQuery.paddingOf(context).bottom),
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(22, top + 56, 22, 24),
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: _plate),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(34)),
              ),
              child: Column(
                children: [
                  Rise(
                    child: Container(
                      width: 92,
                      height: 92,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _gold.withValues(alpha: 0.16),
                        border: Border.all(color: _gold.withValues(alpha: 0.4), width: 2),
                      ),
                      child: const Icon(PhFill.trophy, size: 52, color: _gold),
                    ),
                  ),
                  const SizedBox(height: 8),
                  T(t.name, size: 26, weight: FontWeight.w700, color: Colors.white, align: TextAlign.center),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      Tag(st('tournament.status.${t.status}'), tone: regOpen ? c.accent : null, onDark: !regOpen),
                      Tag(st('tournament.structureShort.${t.structure}'), tone: _gold),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Tap(
                    onTap: () => context.push('/player/${t.organizerId}'),
                    child: Text.rich(
                      TextSpan(
                        style: TextStyle(fontFamily: Fonts.text, color: Colors.white.withValues(alpha: 0.73)),
                        children: [
                          TextSpan(text: '${st('tournament.organizedBy')} '),
                          TextSpan(
                            text: t.organizerName ?? '',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (t.hidden) ...[Notice('${st('tournament.hidden')}: ${t.hiddenReason ?? ''}', tone: Tone.info), const SizedBox(height: 12)],
                  if (_notice != null) ...[Notice(_notice!.text, tone: _notice!.tone), const SizedBox(height: 12)],
                  Row(
                    children: [
                      if (organizer)
                        Expanded(
                          child: PrimaryButton(
                            label: st('tournament.manage'),
                            onPressed: () => context.push('/tournament-manage/${t.id}').then((_) => _load()),
                          ),
                        ),
                      if (organizer && page.conversationId != null) const SizedBox(width: 10),
                      if (page.conversationId != null)
                        Expanded(
                          child: WideButton(
                            icon: PhFill.chatsCircle,
                            label: st('tournament.chat'),
                            onTap: () => context.push('/chat/${page.conversationId}', extra: t.name),
                          ),
                        ),
                    ],
                  ),
                  if (regOpen && registrable.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Panel(
                      children: [
                        T(st('tournament.register'), size: 17, weight: FontWeight.w700),
                        Select<String>(
                          label: st('tournament.chooseTeam'),
                          options: [for (final x in registrable) (x.id, x.name)],
                          value: chosen,
                          onChanged: (v) => setState(() => _team = v),
                        ),
                        T(st('tournament.minTeamSize', {'count': t.minTeamSize}), muted: true, size: 12),
                        PrimaryButton(
                          label: st('tournament.submitRegistration'),
                          onPressed: () => _act(() => TournamentActions.register(t.id, chosen!), 'registration_sent'),
                        ),
                      ],
                    ),
                  ],
                  if (regOpen && page.managed.isEmpty) ...[
                    const SizedBox(height: 14),
                    Panel(
                      children: [
                        WithButtons(
                          buttons: [
                            SmallButton(icon: PhBold.plus, label: st('tournament.createTeam'), tone: ButtonTone.accent, onTap: () => context.push('/team-new')),
                          ],
                          child: T(st('tournament.needTeam')),
                        ),
                      ],
                    ),
                  ],
                  for (final r in myRegs) ...[
                    const SizedBox(height: 10),
                    Panel(
                      children: [
                        if (const ['draft', 'registration_open', 'registration_closed'].contains(t.status))
                          WithButtons(
                            buttons: [
                              SmallButton(
                                icon: PhBold.x,
                                label: st('tournament.withdraw'),
                                onTap: () => _act(() => TournamentActions.withdraw(t.id, r.teamId), 'registration_withdrawn'),
                              ),
                            ],
                            child: T('${r.teamName} · ${st('tournament.registration.${r.status}')}'),
                          )
                        else
                          T('${r.teamName} · ${st('tournament.registration.${r.status}')}'),
                      ],
                    ),
                  ],
                  if (page.announcements.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Section(
                      title: st('tournament.announcements'),
                      index: 1,
                      children: [
                        for (final a in page.announcements)
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: c.accent.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: c.accent.withValues(alpha: 0.25)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                T(a.title, weight: FontWeight.w700),
                                T(a.body, muted: true),
                                T(formatDateTime(a.createdAt), size: 12, color: c.faint),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (groupFixtures.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Section(
                      title: st('tournament.standings'),
                      index: 2,
                      children: [
                        if (groupLabels.isNotEmpty)
                          for (final g in groupLabels) ...[
                            T(st('tournament.group', {'group': g}), muted: true, weight: FontWeight.w700, size: 13),
                            StandingsTable(
                              teamIds: approved.where((x) => x.groupLabel == g).map((x) => x.teamId).toList(),
                              fixtures: groupFixtures.where((f) => f.groupLabel == g).toList(),
                              names: names,
                              rules: t.points,
                              order: order,
                              highlight: t.structure == 'groups_knockout' ? t.advancePerGroup : 0,
                            ),
                          ]
                        else
                          StandingsTable(teamIds: order, fixtures: groupFixtures, names: names, rules: t.points, order: order),
                      ],
                    ),
                  ],
                  const SizedBox(height: 22),
                  Section(
                    title: st('tournament.fixtures'),
                    index: 3,
                    children: [
                      if (page.fixtures.isEmpty)
                        T(st('tournament.noFixtures'), muted: true)
                      else
                        FixtureList(
                          fixtures: page.fixtures,
                          names: names,
                          organizer: organizer,
                          managedTeamIds: myIds,
                          inProgress: t.status == 'in_progress',
                          actions: _fixtureActions,
                        ),
                    ],
                  ),
                  if ([t.description, t.eligibility, t.rules, t.prizes].any((x) => (x ?? '').trim().isNotEmpty)) ...[
                    const SizedBox(height: 22),
                    Section(
                      title: st('tournament.about'),
                      index: 4,
                      children: [
                        Panel(
                          children: [
                            if ((t.description ?? '').trim().isNotEmpty) T(t.description!.trim()),
                            for (final (k, v) in [('eligibility', t.eligibility), ('rules', t.rules), ('prizes', t.prizes)])
                              if ((v ?? '').trim().isNotEmpty) ...[T(st('tournament.$k'), weight: FontWeight.w700), T(v!.trim(), muted: true)],
                          ],
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 22),
                  Section(
                    title: st('tournament.dates'),
                    index: 5,
                    children: [
                      Panel(
                        gap: 12,
                        children: [
                          for (final (k, v) in [
                            (st('tournament.city'), t.city ?? '-'),
                            (st('tournament.dates'), '${formatDay(dateOnly(t.startsOn))} – ${formatDay(dateOnly(t.endsOn))}'),
                            (st('tournament.deadline'), formatDateTime(t.deadline)),
                            (st('tournament.venue'), t.venueName ?? '-'),
                            (st('tournament.capacityLabel'), st('tournament.teamsCount', {'count': approved.length, 'capacity': t.capacity})),
                            (st('tournament.entryFee'), t.entryFee != null && t.entryFee! > 0 ? formatPrice(t.entryFee!, t.currency) : st('tournament.free')),
                            (st('tournament.pointsLabel'), st('tournament.pointsValue', {'win': t.points.win, 'draw': t.points.draw, 'loss': t.points.loss})),
                          ])
                            Fact(label: k, value: v),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Section(
                    title: st('tournament.teams'),
                    index: 6,
                    children: [
                      if (approved.isEmpty) T(st('tournament.noTeams'), muted: true),
                      for (final r in approved)
                        Tap(
                          depth: 0.98,
                          onTap: () => context.push('/team/${r.teamId}'),
                          label: r.teamName,
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: c.surface,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: c.line),
                            ),
                            child: Row(
                              children: [
                                TeamLogo(path: r.logo, name: r.teamName, size: 36),
                                const SizedBox(width: 10),
                                Expanded(child: T(r.teamName, weight: FontWeight.w600, maxLines: 2)),
                                if (r.groupLabel != null) Tag(st('tournament.group', {'group': r.groupLabel})),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (!organizer)
                    Center(
                      child: ReportLink(target: 'tournament', id: t.id),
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
        actions: [
          if (page?.tournament != null)
            Builder(
              builder: (context) => GlassIconButton(
                icon: PhBold.export,
                label: 'مشاركة',
                size: GlassBack.size,
                onTap: () => shareLink(context, path: '/tournaments/${widget.id}', title: page!.tournament!.name),
              ),
            ),
          const SizedBox(width: GlassBack.inset),
        ],
      ),
      body: AnnotatedRegion<SystemUiOverlayStyle>(value: phoneBars(context, lightIcons: true), child: body),
    );
  }
}
