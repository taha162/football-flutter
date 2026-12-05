import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/match_detail.dart';
import '../../data/models.dart';
import '../../data/repository.dart' show dbCode, matchFaces, publicUrl;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/match_card.dart';

SupabaseClient get _db => Supabase.instance.client;

/// The member's matches: organised, joined (or asked to join), or waiting
/// for a place; upcoming ones soonest first, past ones latest first.
Future<List<({MatchCard match, String role})>> myMatches(String userId, {required bool past, DateTime? now}) async {
  final r = await Future.wait<dynamic>([
    _db.from('matches').select(matchCardSelect).eq('organizer_id', userId),
    _db.from('match_participants').select('status, match:matches($matchCardSelect)').eq('user_id', userId).inFilter('status', ['confirmed', 'pending']),
    _db.from('match_waitlist').select('match:matches($matchCardSelect)').eq('user_id', userId).eq('status', 'waiting'),
  ]);
  final byId = <String, ({MatchCard match, String role})>{};
  for (final m in (r[0] as List).whereType<Map<String, dynamic>>()) {
    final card = MatchCard.fromJson(m);
    byId[card.id] = (match: card, role: 'organizer');
  }
  for (final row in (r[1] as List).whereType<Map<String, dynamic>>()) {
    final m = row['match'];
    if (m is Map<String, dynamic>) {
      byId.putIfAbsent(m['id'] as String, () => (match: MatchCard.fromJson(m), role: row['status'] == 'pending' ? 'pending' : 'participant'));
    }
  }
  for (final row in (r[2] as List).whereType<Map<String, dynamic>>()) {
    final m = row['match'];
    if (m is Map<String, dynamic>) byId.putIfAbsent(m['id'] as String, () => (match: MatchCard.fromJson(m), role: 'waitlisted'));
  }
  return sortMine(byId.values, past: past, now: now);
}

/// Past: finished, cancelled, or over; the rest are upcoming.
List<({MatchCard match, String role})> sortMine(Iterable<({MatchCard match, String role})> all, {required bool past, DateTime? now}) {
  final at = (now ?? DateTime.now()).toUtc();
  bool isPast(MatchCard m) => m.status == 'completed' || m.status == 'cancelled' || DateTime.parse(m.endsAt).isBefore(at);
  final list = all.where((x) => isPast(x.match) == past).toList()
    ..sort((a, b) => past ? b.match.startsAt.compareTo(a.match.startsAt) : a.match.startsAt.compareTo(b.match.startsAt));
  return list;
}

/// The member's matches (the site's /my/matches): coming, or the record of past ones.
class MyMatchesScreen extends ConsumerStatefulWidget {
  const MyMatchesScreen({super.key});

  @override
  ConsumerState<MyMatchesScreen> createState() => _MyMatchesScreenState();
}

class _MyMatchesScreenState extends ConsumerState<MyMatchesScreen> {
  bool _past = false;
  List<({MatchCard match, String role})>? _rows;
  Map<String, List<Face>> _faces = const {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    final past = _past;
    try {
      final list = await myMatches(me, past: past);
      final faces = await matchFaces(list.take(24).map((x) => x.match.id).toList());
      if (!mounted || past != _past) return;
      setState(() {
        _rows = list;
        _faces = faces;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = _rows;
    return FormPage(
      title: st('myMatches.title'),
      gap: 12,
      children: [
        Segmented<bool>(
          options: [(false, st('myMatches.upcoming')), (true, st('myMatches.past'))],
          value: _past,
          onChanged: (p) {
            setState(() {
              _past = p;
              _rows = null;
            });
            _load();
          },
        ),
        if (_error != null) Notice(_error!),
        if (rows == null && _error == null)
          for (var i = 0; i < 3; i++) const Skeleton(height: 132, radius: 24)
        else if (rows != null && rows.isEmpty)
          Column(
            children: [
              EmptyState(icon: PhFill.calendar, title: _past ? st('myMatches.emptyPast') : st('myMatches.emptyUpcoming')),
              Wrap(
                spacing: 8,
                children: [
                  SmallButton(icon: PhBold.magnifyingGlass, label: st('myMatches.find'), tone: ButtonTone.accent, onTap: () => context.go('/matches')),
                  SmallButton(icon: PhBold.plus, label: st('myMatches.create'), onTap: () => context.push('/new-match')),
                ],
              ),
            ],
          )
        else
          for (final (i, x) in (rows ?? const <({MatchCard match, String role})>[]).indexed)
            Rise(
              key: ValueKey(x.match.id),
              index: i % 10,
              child: Stack(
                children: [
                  MatchTicketCard(match: x.match, faces: _faces[x.match.id] ?? const [], onTap: () => context.push('/match/${x.match.id}')),
                  PositionedDirectional(
                    top: 10,
                    end: 12,
                    child: IgnorePointer(
                      child: Tag(
                        st('match.role.${x.role}'),
                        tone: switch (x.role) {
                          'organizer' => c.accentText,
                          'participant' => c.success,
                          _ => c.warning,
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

/// A rating from 1 to 5: five stars that pop as they fill.
class Stars extends StatelessWidget {
  const Stars({super.key, required this.label, required this.value, required this.onChanged, this.size = 34});

  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      label: label,
      value: value == 0 ? '' : '$value من 5',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          T(label, weight: FontWeight.w600),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var n = 1; n <= 5; n++)
                Semantics(
                  button: true,
                  label: '$n من 5',
                  excludeSemantics: true,
                  child: Tap(
                    depth: 0.8,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onChanged(n);
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: AnimatedScale(
                        scale: n <= value ? 1.08 : 1,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.elasticOut,
                        child: Icon(n <= value ? PhFill.star : PhRegular.star, size: size, color: n <= value ? const Color(0xFFF5B301) : c.lineStrong),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A venue's rating, from a match played there or a booking (the site's
/// submitVenueReviewAction); the database checks it was the member's.
class VenueReviewForm extends StatefulWidget {
  const VenueReviewForm({super.key, required this.venueId, this.matchId, this.bookingId, required this.onDone});

  final String venueId;
  final String? matchId, bookingId;
  final VoidCallback onDone;

  @override
  State<VenueReviewForm> createState() => _VenueReviewFormState();
}

class _VenueReviewFormState extends State<VenueReviewForm> {
  int _rating = 0;
  final _comment = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _db.rpc(
        'submit_venue_review',
        params: {
          'p_venue_id': widget.venueId,
          'p_rating': _rating,
          'p_match_id': ?widget.matchId,
          'p_booking_id': ?widget.bookingId,
          if (_comment.text.trim().isNotEmpty) 'p_comment': _comment.text.trim(),
        },
      );
      HapticFeedback.mediumImpact();
      widget.onDone();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_error != null) ...[Notice(_error!), const SizedBox(height: 12)],
      Stars(label: st('review.venueExperience'), value: _rating, onChanged: (n) => setState(() => _rating = n)),
      const SizedBox(height: 14),
      Field(label: st('review.comment'), placeholder: st('review.commentPlaceholder'), controller: _comment, lines: 3, maxLength: 500),
      const SizedBox(height: 14),
      PrimaryButton(label: st('review.submit'), busy: _busy, onPressed: _rating == 0 ? null : _submit),
    ],
  );
}

/// Rating a venue after a booking there (the site's /venues/[id]/review?booking=…).
class VenueReviewScreen extends StatefulWidget {
  const VenueReviewScreen({super.key, required this.venueId, this.bookingId});

  final String venueId;
  final String? bookingId;

  @override
  State<VenueReviewScreen> createState() => _VenueReviewScreenState();
}

class _VenueReviewScreenState extends State<VenueReviewScreen> {
  String _name = '';

  @override
  void initState() {
    super.initState();
    _db.from('venues').select('name').eq('id', widget.venueId).maybeSingle().then((r) {
      if (mounted) setState(() => _name = r?['name'] as String? ?? '');
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) => FormPage(
    title: st('review.venueTitle', {'name': _name}),
    children: [
      T(st('review.privacyNote'), muted: true),
      Panel(
        children: [VenueReviewForm(venueId: widget.venueId, bookingId: widget.bookingId, onDone: () => context.pop(true))],
      ),
    ],
  );
}

/// After a match (the site's /matches/[id]/review): the venue and each player
/// who came, rated from 1 to 5 (reliability, punctuality, sportsmanship, and
/// organisation for the organizer), with an optional private comment.
class ReviewMatchScreen extends ConsumerStatefulWidget {
  const ReviewMatchScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<ReviewMatchScreen> createState() => _ReviewMatchScreenState();
}

class _ReviewMatchScreenState extends ConsumerState<ReviewMatchScreen> {
  MatchPage? _page;
  Set<String> _done = const {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = ref.read(authProvider).userId;
    if (me == null) return;
    try {
      final r = await Future.wait<dynamic>([
        loadMatchPage(widget.id, me),
        _db.from('reviews').select('subject_user_id, venue_id').eq('reviewer_id', me).eq('match_id', widget.id),
      ]);
      if (!mounted) return;
      setState(() {
        _page = r[0] as MatchPage?;
        _done = {for (final x in (r[1] as List).whereType<Map>()) (x['subject_user_id'] as String?) ?? 'venue:${x['venue_id']}'};
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final page = _page;
    final me = ref.watch(authProvider.select((a) => a.userId)) ?? '';
    if (page == null) {
      return FormPage(
        title: st('review.title'),
        children: [if (_error != null) Notice(_error!), const Skeleton(height: 180, radius: 22), const Skeleton(height: 180, radius: 22)],
      );
    }
    final m = page.match;
    final people = <({String id, String name, String? avatar, bool organizer})>[
      if (m.organizerId != me && m.organizer != null) (id: m.organizerId, name: m.organizer!.name, avatar: m.organizer!.avatarPath, organizer: true),
      for (final r in page.roster)
        if (r.status == 'confirmed' && r.userId != me && r.userId != m.organizerId && r.attendance != 'no_show')
          (id: r.userId, name: r.person.name, avatar: r.person.avatarPath, organizer: false),
    ];
    final completed = m.status == 'completed';
    final venueId = m.venueId;
    return FormPage(
      title: st('review.title'),
      children: [
        T(m.title, size: 17, weight: FontWeight.w700, color: c.accentText),
        T(st('review.description'), muted: true),
        if (!completed) Notice(st('review.notYet'), tone: Tone.info),
        Notice(st('review.privacyNote'), tone: Tone.info),
        if (completed && venueId != null)
          Panel(
            children: [
              Row(
                children: [
                  Icon(PhFill.mapPinArea, size: 26, color: c.accentText),
                  const SizedBox(width: 10),
                  Expanded(child: T(st('review.venueTitle', {'name': m.venueName ?? ''}), size: 17, weight: FontWeight.w700)),
                ],
              ),
              if (_done.contains('venue:$venueId')) T(st('review.done'), color: c.success) else VenueReviewForm(venueId: venueId, matchId: m.id, onDone: _load),
            ],
          ),
        if (completed && people.isEmpty) T(st('review.nobody'), muted: true),
        if (completed)
          for (final p in people)
            Panel(
              children: [
                Row(
                  children: [
                    Avatar(name: p.name, url: publicUrl('avatars', p.avatar), size: 42),
                    const SizedBox(width: 10),
                    Expanded(child: T(p.name, size: 17, weight: FontWeight.w700)),
                  ],
                ),
                if (_done.contains(p.id))
                  T(st('review.done'), color: c.success)
                else
                  _PlayerReview(matchId: m.id, personId: p.id, organizer: p.organizer, onDone: _load),
              ],
            ),
      ],
    );
  }
}

class _PlayerReview extends StatefulWidget {
  const _PlayerReview({required this.matchId, required this.personId, required this.organizer, required this.onDone});

  final String matchId, personId;
  final bool organizer;
  final VoidCallback onDone;

  @override
  State<_PlayerReview> createState() => _PlayerReviewState();
}

class _PlayerReviewState extends State<_PlayerReview> {
  final _r = {'reliability': 0, 'punctuality': 0, 'sportsmanship': 0, 'organization': 0};
  final _comment = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  bool get _ready => _r['reliability']! > 0 && _r['punctuality']! > 0 && _r['sportsmanship']! > 0;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _db.rpc(
        'submit_player_review',
        params: {
          'p_match_id': widget.matchId,
          'p_subject_user_id': widget.personId,
          'p_reliability': _r['reliability'],
          'p_punctuality': _r['punctuality'],
          'p_sportsmanship': _r['sportsmanship'],
          if (widget.organizer && _r['organization']! > 0) 'p_organization': _r['organization'],
          if (_comment.text.trim().isNotEmpty) 'p_comment': _comment.text.trim(),
        },
      );
      HapticFeedback.mediumImpact();
      widget.onDone();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(dbCode(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_error != null) ...[Notice(_error!), const SizedBox(height: 12)],
      for (final k in ['reliability', 'punctuality', 'sportsmanship', if (widget.organizer) 'organization']) ...[
        Stars(label: st('review.$k'), value: _r[k]!, onChanged: (n) => setState(() => _r[k] = n)),
        const SizedBox(height: 12),
      ],
      Field(label: st('review.comment'), placeholder: st('review.commentPlaceholder'), controller: _comment, lines: 3, maxLength: 500),
      const SizedBox(height: 14),
      PrimaryButton(label: st('review.submit'), busy: _busy, onPressed: _ready ? _submit : null),
    ],
  );
}
