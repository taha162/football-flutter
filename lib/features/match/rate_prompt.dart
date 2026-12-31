import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/match_detail.dart';
import '../../data/rating.dart';
import 'rate_match.dart';

/// The match this phone has already asked about.
const _askedKey = 'rate.asked';

/// Asked of the database at most this often (the app comes back to the front many times a day).
const _every = Duration(minutes: 5);
DateTime? _last;
bool _asking = false;

/// After a match: rating it, in a sheet over the app's first pages. Once per
/// match on a phone; put off, the rating stays on the match's own page.
/// [contextOf] gives where to show it, or null while something else is open.
Future<void> askToRate(String me, BuildContext? Function() contextOf, {DateTime? now}) async {
  final at = now ?? DateTime.now();
  if (_asking || (_last != null && at.difference(_last!) < _every) || contextOf() == null) return;
  _asking = true;
  _last = at;
  try {
    // The member's latest match with nothing rated yet (the site's 0068).
    final id = await Supabase.instance.client.rpc('match_to_rate') as String?;
    if (id == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_askedKey) == id) return;
    final page = await loadMatchPage(id, me);
    final rating = page == null ? null : ratingOf(page, me: me, now: now);
    if (rating == null || rating.left() == 0) return;
    final context = contextOf();
    if (context == null || !context.mounted) return;
    await prefs.setString(_askedKey, id);
    if (context.mounted) await showRateSheet(context, rating);
  } catch (_) {
    // Offline, or the database isn't there yet: asked again later.
  } finally {
    _asking = false;
  }
}
