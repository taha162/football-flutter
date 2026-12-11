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
import '../../data/match_detail.dart';
import '../../data/repository.dart' show dbCode;
import '../../ui/toast.dart';
import '../../data/venues.dart' show areas, cities;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

SupabaseClient get _db => Supabase.instance.client;

const _formats = ['5v5', '6v6', '7v7', '8v8', '9v9', '11v11'];
const _skills = ['beginner', 'intermediate', 'advanced'];
const _positions = ['goalkeeper', 'defender', 'midfielder', 'forward'];
const _collectors = ['organizer', 'venue', 'each_player', 'none'];
const _durations = [45, 60, 75, 90, 120, 150, 180];
const _deadlines = [0, 1, 2, 3, 6, 12, 24, 48, 72];

/// Every half hour from 6:00 to 23:30.
final _times = [for (var i = 0; i < 36; i++) '${(6 + i ~/ 2).toString().padLeft(2, '0')}:${i.isEven ? '00' : '30'}'];

int playersOf(String format) => (int.tryParse(format.split('v').first) ?? 5) * 2;

/// The size the database records for a match of [players] (members no longer
/// choose one): the nearest of the sizes it knows.
String formatForPlayers(int players) {
  var best = _formats.first;
  for (final f in _formats) {
    if ((playersOf(f) - players).abs() < (playersOf(best) - players).abs()) best = f;
  }
  return best;
}

/// The site's match form, as values.
class MatchValues {
  MatchValues({
    this.title = '',
    this.description = '',
    this.matchType = 'open',
    this.teamId = '',
    required this.cityId,
    this.areaId = '',
    this.venueId = '',
    this.fieldId = '',
    this.locationNote = '',
    this.externalBooking = false,
    required this.day,
    this.time = '20:00',
    this.duration = 60,
    this.format = '5v5',
    this.totalPlayers = 10,
    this.reservedSpots = 0,
    Map<String, int>? positionsNeeded,
    this.skill = '',
    this.organizerPlays = true,
    this.organizerPosition = '',
    this.totalCost = '',
    this.payingPlayers = '',
    this.pricePerPlayer = '',
    this.costIsEstimate = true,
    this.collector = 'organizer',
    this.paymentNotes = '',
    this.visibility = 'public',
    this.joinPolicy = 'open',
    this.leaveDeadline = 6,
    this.rules = '',
    this.repeatWeeks = 0,
  }) : positionsNeeded = positionsNeeded ?? {};

  String title, description, matchType, teamId, cityId, areaId, venueId, fieldId, locationNote, day, time, format, skill, organizerPosition;
  String totalCost, payingPlayers, pricePerPlayer, collector, paymentNotes, visibility, joinPolicy, rules;
  bool externalBooking, organizerPlays, costIsEstimate;
  int duration, totalPlayers, reservedSpots, leaveDeadline, repeatWeeks;
  Map<String, int> positionsNeeded;

  /// A match being changed, as the form shows it (its times in Baghdad).
  factory MatchValues.of(MatchDetail m) {
    final j = m.j;
    final start = baghdadParts(m.startsAt);
    String? s(String k) => j[k]?.toString();
    return MatchValues(
      title: m.title,
      description: m.description ?? '',
      matchType: m.matchType == 'team_needs_players' || m.matchType == 'private' ? m.matchType : 'open',
      cityId: ((j['city'] as Map?)?['id'] as String?) ?? s('city_id') ?? '',
      areaId: s('area_id') ?? '',
      venueId: m.venueId ?? '',
      fieldId: ((j['field'] as Map?)?['id'] as String?) ?? '',
      locationNote: m.locationNote ?? '',
      externalBooking: m.bookingStatus == 'external',
      day: start.day,
      time: start.time,
      duration: m.minutes,
      format: m.format,
      totalPlayers: m.totalPlayers,
      reservedSpots: m.reservedSpots,
      positionsNeeded: m.positionsNeeded,
      skill: m.skillLevel ?? '',
      totalCost: m.totalCost != null ? '${m.totalCost!.round()}' : '',
      payingPlayers: m.payingPlayers != null ? '${m.payingPlayers}' : '',
      pricePerPlayer: m.totalCost == null && m.pricePerPlayer > 0 ? '${m.pricePerPlayer.round()}' : '',
      costIsEstimate: m.costIsEstimate,
      collector: m.paymentCollector,
      paymentNotes: m.paymentNotes ?? '',
      visibility: s('visibility') == 'private' ? 'private' : 'public',
      joinPolicy: m.joinPolicy,
      leaveDeadline: m.leaveDeadlineHours,
      rules: m.rules ?? '',
    );
  }

  bool get valid => title.trim().length >= 3 && cityId.isNotEmpty && totalPlayers >= 2 && (matchType != 'team_needs_players' || teamId.isNotEmpty);
}

int? _money(String s) {
  final digits = s.replaceAll(RegExp(r'[^\d]'), '');
  return digits.isEmpty ? null : int.tryParse(digits);
}

String? _blank(String s) => s.trim().isEmpty ? null : s.trim();

/// Sends the match's venue its booking request (its deposit is asked for
/// when the match fills). Null when sent, else the reason, to show.
Future<String?> requestVenueBooking(String matchId) async {
  try {
    await _db.rpc('request_match_booking', params: {'p_match_id': matchId});
    return null;
  } on PostgrestException catch (e) {
    // Before the site's update (…0055) there is no such request: the match stands alone.
    if (e.code == 'PGRST202') return null;
    return errorText(dbCode(e));
  } catch (e) {
    return errorText(dbCode(e));
  }
}

/// The form's values as create_match / update_match take them (checked again by the database).
Map<String, dynamic> matchArgs(MatchValues v) => {
  'p_title': v.title.trim(),
  'p_description': _blank(v.description),
  'p_area_id': v.areaId.isEmpty ? null : v.areaId,
  'p_venue_id': v.venueId.isEmpty ? null : v.venueId,
  'p_field_id': v.venueId.isNotEmpty && v.fieldId.isNotEmpty ? v.fieldId : null,
  'p_location_note': _blank(v.locationNote),
  'p_start_local': '${v.day} ${v.time}',
  'p_duration_minutes': v.duration,
  'p_total_players': v.totalPlayers,
  'p_reserved_spots': v.reservedSpots,
  'p_positions_needed': {
    for (final e in v.positionsNeeded.entries)
      if (e.value > 0) e.key: e.value,
  },
  'p_skill_level': v.skill.isEmpty ? null : v.skill,
  'p_total_cost': _money(v.totalCost),
  'p_paying_players': _money(v.payingPlayers),
  'p_price_per_player': _money(v.pricePerPlayer),
  'p_cost_is_estimate': v.costIsEstimate,
  'p_payment_collector': v.collector,
  'p_payment_notes': _blank(v.paymentNotes),
  'p_rules': _blank(v.rules),
  'p_visibility': v.matchType == 'private' ? 'private' : v.visibility,
  'p_join_policy': v.joinPolicy,
  'p_leave_deadline_hours': v.leaveDeadline,
  'p_external_booking': v.externalBooking && v.venueId.isEmpty,
}..removeWhere((k, val) => val == null);

/// What each player will pay, as the form shows it while the organizer types.
String costPreview(MatchValues v) {
  final paying = _money(v.payingPlayers) ?? v.totalPlayers;
  final cost = _money(v.totalCost);
  final manual = _money(v.pricePerPlayer);
  if (manual != null && manual > 0) return st('matchForm.sharePreviewOverride', {'amount': formatPrice(manual)});
  if (cost != null && cost > 0 && paying > 0) return st('matchForm.sharePreview', {'players': paying, 'amount': formatPrice((cost / paying).ceil())});
  return st('matchForm.sharePreviewNone');
}

/// Organising a match (the site's /matches/new): every option of the site's
/// form; from a team's page it starts as «فريق يحتاج لاعبين». Saved with the
/// same create_match, which checks everything again; the match opens after.
class NewMatchScreen extends ConsumerStatefulWidget {
  const NewMatchScreen({super.key, this.teamId});

  final String? teamId;

  @override
  ConsumerState<NewMatchScreen> createState() => _NewMatchScreenState();
}

class _NewMatchScreenState extends ConsumerState<NewMatchScreen> {
  late final MatchValues _v;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final p = ref.read(authProvider).profile;
    _v = MatchValues(cityId: p?.cityId ?? '', day: comingDays(2)[1].date, organizerPosition: p?.positions.firstOrNull ?? '');
    if (widget.teamId != null) {
      _v
        ..matchType = 'team_needs_players'
        ..teamId = widget.teamId!;
    }
  }

  Future<void> _submit(bool publish) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final v = _v;
    try {
      final id = await _db.rpc(
        'create_match',
        params: {
          ...matchArgs(v),
          'p_city_id': v.cityId,
          'p_format': v.format,
          'p_match_type': v.matchType,
          if (v.matchType == 'team_needs_players') 'p_team_id': v.teamId,
          'p_organizer_plays': v.organizerPlays,
          if (v.organizerPlays && v.organizerPosition.isNotEmpty) 'p_organizer_position': v.organizerPosition,
          'p_publish': publish,
          'p_repeat_weeks': v.repeatWeeks,
        },
      );
      // A venue and a court chosen: the venue gets the booking request now
      // (its deposit is asked for when the match fills).
      final bookingProblem = v.venueId.isNotEmpty && id is String ? await requestVenueBooking(id) : null;
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      if (bookingProblem != null) showToast(context, 'لم يُرسل طلب حجز الملعب: $bookingProblem', tone: Tone.danger);
      context.pushReplacement('/match/$id');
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
  Widget build(BuildContext context) {
    return FormPage(
      title: st('matchForm.createTitle'),
      gap: 14,
      children: [MatchForm(values: _v, busy: _busy, error: _error, onSubmit: _submit)],
    );
  }
}

/// Changing a match (the site's /matches/[id]/edit), before it starts;
/// update_match checks it again.
class EditMatchScreen extends ConsumerStatefulWidget {
  const EditMatchScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<EditMatchScreen> createState() => _EditMatchScreenState();
}

class _EditMatchScreenState extends ConsumerState<EditMatchScreen> {
  MatchValues? _v;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final me = ref.read(authProvider).userId;
    if (me != null) {
      loadMatchPage(widget.id, me).then((page) {
        if (mounted && page != null) setState(() => _v = MatchValues.of(page.match));
      }, onError: (e) => mounted ? setState(() => _error = errorText(dbCode(e))) : null);
    }
  }

  Future<void> _submit(bool _) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _db.rpc('update_match', params: {'p_match_id': widget.id, ...matchArgs(_v!)});
      // A venue chosen now: its booking request goes out (the same one if already sent).
      final bookingProblem = _v!.venueId.isNotEmpty ? await requestVenueBooking(widget.id) : null;
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      if (bookingProblem != null) showToast(context, 'لم يُرسل طلب حجز الملعب: $bookingProblem', tone: Tone.danger);
      context.pop(true);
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
  Widget build(BuildContext context) {
    final v = _v;
    return FormPage(
      title: st('matchForm.editTitle'),
      gap: 14,
      children: [
        if (v == null) ...[
          if (_error != null) Notice(_error!),
          const Skeleton(height: 200, radius: 22),
          const Skeleton(height: 300, radius: 22),
        ] else
          MatchForm(values: v, editing: true, busy: _busy, error: _error, onSubmit: _submit),
      ],
    );
  }
}

/// Every field of the site's match form, grouped so the common case is short:
/// the basics and the time are open; players, cost and rules open on a tap.
class MatchForm extends ConsumerStatefulWidget {
  const MatchForm({super.key, required this.values, required this.busy, required this.error, required this.onSubmit, this.editing = false});

  final MatchValues values;
  final bool busy, editing;
  final String? error;
  final ValueChanged<bool> onSubmit;

  @override
  ConsumerState<MatchForm> createState() => _MatchFormState();
}

class _MatchFormState extends ConsumerState<MatchForm> {
  MatchValues get v => widget.values;
  final _open = {'when': true, 'players': false, 'cost': false, 'rules': false};
  List<({String id, String name})> _cities = const [];
  List<({String id, String cityId, String name})> _areas = const [];
  List<({String id, String name, List<({String id, String name})> fields})> _venues = const [];
  List<({String id, String name})> _teams = const [];
  String? _venuesCity;
  late final _title = TextEditingController(text: v.title);
  late final _description = TextEditingController(text: v.description);
  late final _note = TextEditingController(text: v.locationNote);
  late final _total = TextEditingController(text: '${v.totalPlayers}');
  late final _reserved = TextEditingController(text: '${v.reservedSpots}');
  late final _cost = TextEditingController(text: v.totalCost);
  late final _paying = TextEditingController(text: v.payingPlayers);
  late final _price = TextEditingController(text: v.pricePerPlayer);
  late final _payNotes = TextEditingController(text: v.paymentNotes);
  late final _rules = TextEditingController(text: v.rules);
  final _days = comingDays(30);

  @override
  void initState() {
    super.initState();
    cities().then((l) => mounted ? setState(() => _cities = l) : null, onError: (_) {});
    areas().then((l) => mounted ? setState(() => _areas = l) : null, onError: (_) {});
    _loadVenues();
    if (!widget.editing) {
      final me = ref.read(authProvider).userId;
      if (me != null) {
        _db.from('team_members').select('role, team:teams(id, name, is_archived)').eq('user_id', me).inFilter('role', ['captain', 'manager']).then((rows) {
          if (!mounted) return;
          setState(
            () => _teams = [
              for (final r in rows)
                if (r['team'] is Map && (r['team'] as Map)['is_archived'] != true)
                  (id: (r['team'] as Map)['id'] as String, name: (r['team'] as Map)['name'] as String? ?? ''),
            ],
          );
        }, onError: (_) {});
      }
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _description, _note, _total, _reserved, _cost, _paying, _price, _payNotes, _rules]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadVenues() async {
    final city = v.cityId;
    if (city.isEmpty || city == _venuesCity) return;
    _venuesCity = city;
    try {
      final rows = await _db
          .from('venues')
          .select('id, name, fields:venue_fields(id, name, is_active)')
          .eq('city_id', city)
          .eq('is_hidden', false)
          .order('name')
          .limit(200);
      if (!mounted || city != v.cityId) return;
      setState(
        () => _venues = [
          for (final r in rows)
            (
              id: r['id'] as String,
              name: r['name'] as String? ?? '',
              fields: [
                for (final f in (r['fields'] as List? ?? const []))
                  if (f is Map && f['is_active'] == true) (id: f['id'] as String, name: f['name'] as String? ?? ''),
              ],
            ),
        ],
      );
    } catch (_) {}
  }

  void _set(VoidCallback change) => setState(change);

  /// Reads the text fields into the values, then sends them.
  void _submit(bool publish) {
    final venue = _venues.where((x) => x.id == v.venueId).firstOrNull;
    if (v.venueId.isNotEmpty && v.fieldId.isEmpty && venue != null && venue.fields.isNotEmpty) v.fieldId = venue.fields.first.id;
    v
      ..title = _title.text
      ..description = _description.text
      ..locationNote = _note.text
      ..totalPlayers = int.tryParse(_total.text) ?? 0
      ..reservedSpots = int.tryParse(_reserved.text) ?? 0
      // No size is asked: the database still keeps one, the nearest to the
      // number of players.
      ..format = formatForPlayers(int.tryParse(_total.text) ?? 0)
      ..totalCost = _cost.text
      ..payingPlayers = _paying.text
      ..pricePerPlayer = _price.text
      ..paymentNotes = _payNotes.text
      ..rules = _rules.text;
    FocusScope.of(context).unfocus();
    widget.onSubmit(publish);
  }

  Widget _part(String key, String title, IconData icon, List<Widget> children) {
    final c = context.colors;
    final open = _open[key]!;
    return Panel(
      padding: EdgeInsets.zero,
      gap: 0,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: Tap(
            depth: 0.99,
            onTap: () => setState(() => _open[key] = !open),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: ShapeDecoration(
                      color: c.accent.withValues(alpha: 0.18),
                      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: Icon(icon, size: 20, color: c.accentText),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: T(title, size: 16, weight: FontWeight.w700)),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(PhBold.caretDown, size: 18, color: c.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: open
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 16), children[i]],
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Widget _label(String text, [String? hint]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      T(text, weight: FontWeight.w600, size: 14),
      if (hint != null) T(hint, muted: true, size: 12),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final editing = widget.editing;
    final cityAreas = _areas.where((a) => a.cityId == v.cityId).toList();
    final venue = _venues.where((x) => x.id == v.venueId).firstOrNull;
    final digits = [FilteringTextInputFormatter.digitsOnly];
    v
      ..title = _title.text
      ..totalPlayers = int.tryParse(_total.text) ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.error != null) ...[Notice(widget.error!), const SizedBox(height: 14)],
        Panel(
          gap: 16,
          children: [
            Field(
              label: st('matchForm.title'),
              required: true,

              placeholder: st('matchForm.titlePlaceholder'),
              controller: _title,
              maxLength: 100,
              onChanged: (_) => setState(() {}),
            ),
            if (!editing) ...[
              _label(st('matchForm.matchType'), v.matchType == 'private' ? st('matchForm.privateHint') : null),
              Choice<String>(
                options: [
                  for (final t in const ['open', 'team_needs_players', 'private']) (t, st('match.type.$t')),
                ],
                selected: {v.matchType},
                onChanged: (s) => _set(() => v.matchType = s.first),
              ),
              if (v.matchType == 'team_needs_players')
                _teams.isEmpty
                    ? Notice(st('matchForm.noManagedTeams'), tone: Tone.info)
                    : Select<String>(
                        label: st('matchForm.team'),
                        required: true,
                        options: [for (final t in _teams) (t.id, t.name)],
                        value: v.teamId.isEmpty ? null : v.teamId,
                        onChanged: (t) => _set(() => v.teamId = t),
                      ),
            ],
            Field(label: st('matchForm.description'), controller: _description, lines: 4, maxLength: 2000),
          ],
        ),
        const SizedBox(height: 14),
        _part('when', st('matchForm.whenWhere'), PhFill.calendar, [
          Select<String>(
            label: 'اليوم',

            wheel: true,
            options: [for (final d in _days) (d.date, d.label)],
            value: v.day,
            onChanged: (d) => _set(() => v.day = d),
          ),
          Row(
            children: [
              Expanded(
                child: Select<String>(
                  label: 'الساعة',
                  wheel: true,
                  options: [for (final t in _times) (t, clock(t))],
                  value: v.time,
                  onChanged: (t) => _set(() => v.time = t),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Select<int>(
                  label: st('matchForm.duration'),
                  wheel: true,
                  options: [
                    for (final d in _durations) (d, st('matchForm.minutes', {'count': d})),
                  ],
                  value: v.duration,
                  onChanged: (d) => _set(() => v.duration = d),
                ),
              ),
            ],
          ),
          if (!editing)
            Select<String>(
              label: st('teams.city'),
              required: true,
              options: [for (final c in _cities) (c.id, c.name)],
              value: v.cityId.isEmpty ? null : v.cityId,
              onChanged: (id) {
                _set(() {
                  v
                    ..cityId = id
                    ..areaId = ''
                    ..venueId = ''
                    ..fieldId = '';
                  _venues = const [];
                });
                _loadVenues();
              },
            ),
          if (cityAreas.isNotEmpty)
            Select<String>(
              label: st('matchForm.area'),
              options: [('', st('matchForm.noArea')), for (final a in cityAreas) (a.id, a.name)],
              value: v.areaId,
              onChanged: (a) => _set(() => v.areaId = a),
            ),
          Select<String>(
            label: st('matchForm.venue'),

            options: [('', st('matchForm.noVenue')), for (final x in _venues) (x.id, x.name)],
            value: v.venueId,
            // A venue's pitch is always named: the booking request needs it.
            // One pitch is taken as is; with several, the first until changed.
            onChanged: (id) => _set(() {
              final fields = _venues.where((x) => x.id == id).firstOrNull?.fields ?? const [];
              v
                ..venueId = id
                ..fieldId = fields.isEmpty ? '' : fields.first.id;
            }),
          ),
          if (venue != null && venue.fields.length > 1) ...[
            _label(st('matchForm.field')),
            Choice<String>(options: [for (final f in venue.fields) (f.id, f.name)], selected: {v.fieldId}, onChanged: (s) => _set(() => v.fieldId = s.first)),
          ],
          Field(label: st('matchForm.locationNote'), controller: _note, maxLength: 300),
          if (v.venueId.isEmpty)
            SwitchRow(label: st('matchForm.externalBooking'), value: v.externalBooking, onChanged: (b) => _set(() => v.externalBooking = b)),
        ]),
        const SizedBox(height: 14),
        _part('players', st('matchForm.players'), PhFill.usersThree, [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Field(
                  label: st('matchForm.totalPlayers'),
                  required: true,
                  controller: _total,
                  keyboardType: TextInputType.number,
                  formatters: digits,
                  maxLength: 2,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Field(label: st('matchForm.reservedSpots'), controller: _reserved, keyboardType: TextInputType.number, formatters: digits, maxLength: 2),
              ),
            ],
          ),
          T('${st('matchForm.totalPlayersHint')} ${st('matchForm.reservedSpotsHint')}', muted: true, size: 12),
          _label(st('matchForm.positionsNeeded'), st('matchForm.positionsNeededHint')),
          for (final p in _positions)
            _Counter(
              label: st('enums.position.$p'),
              value: v.positionsNeeded[p] ?? 0,
              onChanged: (n) => _set(() => v.positionsNeeded = {...v.positionsNeeded, p: n}),
            ),
          _label(st('matchForm.skillLevel')),
          Choice<String>(
            options: [('', st('matchForm.allLevels')), for (final s in _skills) (s, st('enums.skill.$s'))],
            selected: {v.skill},
            onChanged: (s) => _set(() => v.skill = s.first),
          ),
          if (!editing) ...[
            SwitchRow(label: st('matchForm.organizerPlays'), value: v.organizerPlays, onChanged: (b) => _set(() => v.organizerPlays = b)),
            if (v.organizerPlays) ...[
              _label(st('matchForm.myPosition')),
              Choice<String>(
                options: [('', st('matchForm.anyPosition')), for (final p in _positions) (p, st('enums.position.$p'))],
                selected: {v.organizerPosition},
                onChanged: (s) => _set(() => v.organizerPosition = s.first),
              ),
            ],
          ],
        ]),
        const SizedBox(height: 14),
        _part('cost', st('matchForm.cost'), PhFill.money, [
          Field(
            label: st('matchForm.totalCost'),
            hint: st('matchForm.currencyHint'),
            controller: _cost,
            keyboardType: TextInputType.number,
            formatters: digits,
            maxLength: 9,
            onChanged: (_) => setState(() => v.totalCost = _cost.text),
          ),
          Field(
            label: st('matchForm.payingPlayers'),

            placeholder: '${v.totalPlayers}',
            controller: _paying,
            keyboardType: TextInputType.number,
            formatters: digits,
            maxLength: 2,
            onChanged: (_) => setState(() => v.payingPlayers = _paying.text),
          ),
          Field(
            label: st('matchForm.pricePerPlayer'),

            controller: _price,
            keyboardType: TextInputType.number,
            formatters: digits,
            maxLength: 9,
            onChanged: (_) => setState(() => v.pricePerPlayer = _price.text),
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: ShapeDecoration(
              color: c.accent.withValues(alpha: 0.14),
              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: T(costPreview(v), weight: FontWeight.w600, color: c.accentText),
          ),
          SwitchRow(label: st('matchForm.costIsEstimate'), value: v.costIsEstimate, onChanged: (b) => _set(() => v.costIsEstimate = b)),
          _label(st('matchForm.paymentCollector')),
          Choice<String>(
            options: [for (final x in _collectors) (x, st('matchForm.collector.$x'))],
            selected: {v.collector},
            onChanged: (s) => _set(() => v.collector = s.first),
          ),
          Field(label: st('matchForm.paymentNotes'), controller: _payNotes, lines: 3, maxLength: 500),
        ]),
        const SizedBox(height: 14),
        _part('rules', st('matchForm.rules'), PhFill.fileText, [
          if (v.matchType != 'private') ...[
            _label(st('matchForm.visibility')),
            Choice<String>(
              options: [('public', st('matchForm.visibilityPublic')), ('private', st('matchForm.visibilityPrivate'))],
              selected: {v.visibility},
              onChanged: (s) => _set(() => v.visibility = s.first),
            ),
          ],
          _label(st('matchForm.joinPolicy')),
          Choice<String>(
            options: [
              for (final p in const ['open', 'approval', 'invite_only']) (p, st('matchForm.policy.$p')),
            ],
            selected: {v.joinPolicy},
            onChanged: (s) => _set(() => v.joinPolicy = s.first),
          ),
          Select<int>(
            label: st('matchForm.leaveDeadline'),

            wheel: true,
            options: [for (final h in _deadlines) (h, '$h')],
            value: v.leaveDeadline,
            onChanged: (h) => _set(() => v.leaveDeadline = h),
          ),
          Field(label: st('matchForm.rulesText'), controller: _rules, lines: 4, maxLength: 1000),
          if (!editing)
            Select<int>(
              label: st('matchForm.repeat'),

              wheel: true,
              options: [
                for (var i = 0; i < 12; i++) (i, i == 0 ? st('matchForm.noRepeat') : st('matchForm.repeatWeeks', {'count': i})),
              ],
              value: v.repeatWeeks,
              onChanged: (w) => _set(() => v.repeatWeeks = w),
            ),
        ]),
        const SizedBox(height: 18),
        if (editing)
          PrimaryButton(label: st('matchForm.saveChanges'), busy: widget.busy, onPressed: v.valid ? () => _submit(true) : null)
        else ...[
          PrimaryButton(label: st('matchForm.publish'), busy: widget.busy, onPressed: v.valid ? () => _submit(true) : null),
          const SizedBox(height: 10),
          WideButton(icon: PhRegular.floppyDisk, label: st('matchForm.saveDraft'), onTap: widget.busy || !v.valid ? () {} : () => _submit(false)),
        ],
      ],
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.label, required this.value, required this.onChanged});

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget button(String sign, int next) => Semantics(
      button: true,
      label: '$label $sign',
      excludeSemantics: true,
      child: Tap(
        depth: 0.9,
        onTap: () {
          HapticFeedback.selectionClick();
          onChanged(next.clamp(0, 11));
        },
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.surface2, shape: BoxShape.circle),
          child: T(sign, size: 20, weight: FontWeight.w700),
        ),
      ),
    );
    return Row(
      children: [
        Expanded(child: T(label, weight: FontWeight.w600)),
        button('−', value - 1),
        SizedBox(
          width: 36,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: Fonts.score,
              fontFeatures: Fonts.tabular,
              fontFamilyFallback: const [Fonts.text],
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
        ),
        button('+', value + 1),
      ],
    );
  }
}
