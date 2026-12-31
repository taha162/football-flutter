import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart' show publicUrl, searchMatches;
import '../../data/venues.dart' show searchVenues;
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/match_card.dart';
import '../../ui/form.dart';

/// One search for venues and matches together, opened from the home page's
/// search bar with the keyboard up. Results come as the member types.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _q = TextEditingController();
  Timer? _debounce;
  int _gen = 0;
  bool _busy = false, _failed = false;
  List<VenueCard> _venues = const [];
  List<MatchCard> _matches = const [];

  @override
  void initState() {
    super.initState();
    _q.addListener(_changed);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 280), _run);
    setState(() {});
  }

  Future<void> _run() async {
    final text = _q.text.trim();
    final gen = ++_gen;
    if (text.length < 2) {
      setState(() {
        _venues = const [];
        _matches = const [];
        _busy = false;
        _failed = false;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await Future.wait([searchVenues(0, query: text), searchMatches(0, query: text)]);
      if (!mounted || gen != _gen) return;
      setState(() {
        _venues = (r[0] as ({List<VenueCard> items, bool more})).items.take(8).toList();
        _matches = (r[1] as ({List<MatchCard> items, bool more})).items.take(8).toList();
        _busy = false;
        _failed = false;
      });
    } catch (_) {
      if (mounted && gen == _gen) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final typed = _q.text.trim().length >= 2;
    final nothing = typed && !_busy && !_failed && _venues.isEmpty && _matches.isEmpty;
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, top + 10, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: LiquidGlass(
                    radius: null,
                    child: SizedBox(
                      height: 48,
                      child: Row(
                        children: [
                          const SizedBox(width: 14),
                          Icon(PhRegular.magnifyingGlass, color: c.muted, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _q,
                              autofocus: true,
                              textInputAction: TextInputAction.search,
                              style: TextStyle(fontFamily: Fonts.text, fontSize: 16, color: c.ink),
                              decoration: InputDecoration(
                                isCollapsed: true,
                                // No room of its own above and below: the row centres it.
                                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                hint: Hint('ملعب أو مباراة', color: c.muted),
                              ),
                            ),
                          ),
                          if (_q.text.isNotEmpty)
                            IconButton(
                              tooltip: 'مسح',
                              onPressed: _q.clear,
                              icon: Icon(PhBold.x, color: c.faint, size: 18),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => context.pop(),
                  child: T('إلغاء', color: c.accentText, weight: FontWeight.w700),
                ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(16, 8, 16, MediaQuery.paddingOf(context).bottom + 24),
              children: [
                if (_failed) LoadFailed(onRetry: _run),
                if (nothing)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: T('لا نتائج للبحث عن ${_q.text.trim()}', muted: true, align: TextAlign.center),
                  ),
                if (_venues.isNotEmpty) ...[
                  const T('الملاعب', size: 18, weight: FontWeight.w700),
                  const SizedBox(height: 8),
                  for (final v in _venues) _VenueRow(venue: v),
                  const SizedBox(height: 18),
                ],
                if (_matches.isNotEmpty) ...[
                  const T('المباريات', size: 18, weight: FontWeight.w700),
                  const SizedBox(height: 8),
                  for (final m in _matches)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: MatchTicketCard(match: m, onTap: () => context.push('/match/${m.id}')),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VenueRow extends StatelessWidget {
  const _VenueRow({required this.venue});

  final VenueCard venue;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final v = venue;
    final cover = publicUrl('venue-images', v.coverPath);
    final place = [v.area, v.city].whereType<String>().join('، ');
    return Tap(
      onTap: () => context.push('/venue/${v.id}'),
      label: v.name,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            ClipRSuperellipse(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox.square(
                dimension: 56,
                child: cover == null
                    ? ColoredBox(
                        color: c.surface3,
                        child: Icon(PhFill.soccerBall, color: c.muted),
                      )
                    : CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover, memCacheWidth: 168),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  T(v.name, weight: FontWeight.w700, maxLines: 1),
                  if (place.isNotEmpty) T(place, muted: true, size: 13, maxLines: 1),
                ],
              ),
            ),
            if (v.minPrice != null) T(formatPrice(v.minPrice!, 'IQD'), size: 13, weight: FontWeight.w700, color: c.accentText),
          ],
        ),
      ),
    );
  }
}
