import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/session.dart';
import '../../core/live_hub.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/match_detail.dart';
import '../../data/models.dart';
import '../../data/repository.dart' show dbCode, matchFaces;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/match_card.dart';
import 'rate_match.dart';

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

class _MyMatchesScreenState extends ConsumerState<MyMatchesScreen> with LiveScreen<MyMatchesScreen> {
  bool _past = false;
  List<({MatchCard match, String role})>? _rows;
  Map<String, List<Face>> _faces = const {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    // Invited, a booking answered: the list reads again.
    live(kinds: [(h) => h.invitations, (h) => h.bookings], onChange: _load);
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
          EmptyState(
            icon: PhFill.calendar,
            title: _past ? st('myMatches.emptyPast') : st('myMatches.emptyUpcoming'),
            action: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                SmallButton(icon: PhBold.magnifyingGlass, label: st('myMatches.find'), tone: ButtonTone.accent, onTap: () => context.go('/matches')),
                SmallButton(icon: PhBold.plus, label: st('myMatches.create'), onTap: () => context.push('/new-match')),
              ],
            ),
          )
        else
          for (final (i, x) in (rows ?? const <({MatchCard match, String role})>[]).indexed)
            Rise(
              key: ValueKey(x.match.id),
              index: i % 10,
              child: MatchTicketCard(
                match: x.match,
                faces: _faces[x.match.id] ?? const [],
                onTap: () => context.push('/match/${x.match.id}'),
                tag: Tag(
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
    );
  }
}

/// A venue's rating after a booking there (the site's submitVenueReviewAction);
/// the database checks it was the member's.
class VenueReviewForm extends StatefulWidget {
  const VenueReviewForm({super.key, required this.venueId, this.bookingId, required this.onDone});

  final String venueId;
  final String? bookingId;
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
      await MatchActions.rateVenue(widget.venueId, _rating, bookingId: widget.bookingId, comment: _comment.text.trim());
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
      Panel(
        children: [VenueReviewForm(venueId: widget.venueId, bookingId: widget.bookingId, onDone: () => context.pop(true))],
      ),
    ],
  );
}
