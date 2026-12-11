import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/live.dart';
import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../ui/glass.dart';
import '../../ui/glass_tab_bar.dart';
import '../../ui/kit.dart';
import '../../ui/match_card.dart';
import '../../ui/icons.dart';

/// Upcoming matches (the site's search: its visibility rules apply), the
/// member's city first; a search by title or venue; more as the list ends.
class MatchesScreen extends ConsumerStatefulWidget {
  const MatchesScreen({super.key});

  @override
  ConsumerState<MatchesScreen> createState() => _MatchesScreenState();
}

class _MatchesScreenState extends ConsumerState<MatchesScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  List<MatchCard>? _items;
  final _faces = <String, List<Face>>{};
  bool _more = false;
  bool _loadingMore = false;
  int _page = 0;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_more && !_loadingMore && _scroll.position.extentAfter < 600) _loadMore();
    });
    _reload();
    // A match of the city added or changed (spots, time): the list reads again.
    final city = _city;
    if (city != null) _live = LiveTopic('matches:$city', () => mounted ? _reload() : null, wait: const Duration(seconds: 2));
  }

  LiveTopic? _live;

  @override
  void dispose() {
    _live?.dispose();
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String? get _city => ref.read(authProvider).profile?.cityId;

  Future<void> _reload() async {
    final gen = ++_generation;
    setState(() => _error = null);
    try {
      final r = await searchMatches(0, query: _search.text, cityId: _city);
      final faces = await matchFaces(r.items.map((m) => m.id).toList());
      if (gen != _generation || !mounted) return;
      setState(() {
        _items = r.items;
        _more = r.more;
        _page = 0;
        _faces
          ..clear()
          ..addAll(faces);
      });
    } catch (e) {
      if (gen == _generation && mounted) setState(() => _error = e is StateError ? 'generic' : dbCode(e));
    }
  }

  Future<void> _loadMore() async {
    final gen = _generation;
    setState(() => _loadingMore = true);
    try {
      final r = await searchMatches(_page + 1, query: _search.text, cityId: _city);
      final faces = await matchFaces(r.items.map((m) => m.id).toList());
      if (gen != _generation || !mounted) return;
      setState(() {
        _items = [...?_items, ...r.items];
        _more = r.more;
        _page++;
        _faces.addAll(faces);
      });
    } catch (_) {
      // The next scroll tries again.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _reload);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.of(context).padding.top;
    final items = _items;
    return Scaffold(
      body: RefreshIndicator.adaptive(
        color: c.accentText,
        edgeOffset: top + 48,
        onRefresh: _reload,
        child: CustomScrollView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverGlassBar(title: st('nav.matches')),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(header: true, child: T(st('nav.matches'), size: 30, weight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _search,
                      onChanged: _onSearch,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: st('discovery.searchPlaceholder'),
                        prefixIcon: Icon(PhRegular.magnifyingGlass, color: c.muted),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(color: c.line),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(color: c.line),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(color: c.pitch, width: 2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_error != null)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    children: [
                      Notice(st('discovery.loadError')),
                      TextButton(
                        onPressed: _reload,
                        child: T('أعد المحاولة', color: c.accentText, weight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              )
            else if (items == null)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.separated(
                  itemCount: 5,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, _) => const Skeleton(height: 132, radius: 24),
                ),
              )
            else if (items.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(icon: PhFill.soccerBall, title: st('discovery.emptyTitle')),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => Rise(
                    key: ValueKey(items[i].id),
                    index: i % 8,
                    child: MatchTicketCard(match: items[i], faces: _faces[items[i].id] ?? const [], onTap: () => context.push('/match/${items[i].id}')),
                  ),
                ),
              ),
            if (_loadingMore)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator.adaptive()),
                ),
              ),
            SliverToBoxAdapter(child: SizedBox(height: GlassTabBar.spaceOf(context))),
          ],
        ),
      ),
    );
  }
}
