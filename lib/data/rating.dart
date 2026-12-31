import 'match_detail.dart';

/// Somebody a member can rate after a match, or its venue.
class RatingSubject {
  const RatingSubject({required this.id, required this.name, this.avatar, this.venue = false, this.organizer = false});

  final String id, name;
  final String? avatar;
  final bool venue, organizer;

  /// What is rated of them: a player on three things, the organizer on
  /// organising too, a venue as a whole.
  List<String> get parts => venue ? const [] : ['reliability', 'punctuality', 'sportsmanship', if (organizer) 'organization'];
}

/// A match being rated: who, and whom this member has rated already.
class MatchRating {
  const MatchRating({required this.matchId, required this.title, required this.startsAt, required this.subjects, this.done = const {}});

  final String matchId, title, startsAt;
  final List<RatingSubject> subjects;
  final Set<String> done;

  int left([Set<String> sent = const {}]) => subjects.where((s) => !done.contains(s.id) && !sent.contains(s.id)).length;
}

/// What [me] can rate after the match (the site's getMatchRating): the venue
/// unless they run it, the organizer, and every player who came. Null for a
/// match that isn't over, is past the days for rating (the site's
/// reviews.window_days), or that they weren't in. The database checks all of
/// it again when a rating is sent.
MatchRating? ratingOf(MatchPage page, {required String me, DateTime? now, int days = 14}) {
  final m = page.match;
  final at = now ?? DateTime.now();
  if (!m.over(at) || DateTime.parse(m.endsAt).isBefore(at.subtract(Duration(days: days)))) return null;
  final came = page.roster.where((r) => r.status == 'confirmed' && r.attendance != 'no_show').toList();
  if (m.organizerId != me && !came.any((r) => r.userId == me)) return null;
  final organizer = m.organizer;
  final venue = m.venueId;
  final subjects = [
    if (venue != null && !page.runsVenue) RatingSubject(id: venue, name: m.venueName ?? '', venue: true),
    if (organizer != null && m.organizerId != me) RatingSubject(id: m.organizerId, name: organizer.name, avatar: organizer.avatarPath, organizer: true),
    for (final r in came)
      if (r.userId != me && r.userId != m.organizerId) RatingSubject(id: r.userId, name: r.person.name, avatar: r.person.avatarPath),
  ];
  if (subjects.isEmpty) return null;
  return MatchRating(matchId: m.id, title: m.title, startsAt: m.startsAt, subjects: subjects, done: page.rated);
}
