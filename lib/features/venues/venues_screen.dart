import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../core/format.dart';
import '../../data/venue_manage.dart' show venueFormats;
import '../../data/models.dart';
import '../../data/repository.dart' show dbCode;
import '../../data/venues.dart';
import '../../ui/glass.dart';
import '../../ui/glass_tab_bar.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/venue_card.dart';
import '../../core/live.dart';

const _allCities = 'كل المدن';
const _loadError = 'تعذّر تحميل الملاعب حالياً. حاول مرة أخرى.';

/// The venues (the site's «الملاعب»): by name, by city (the member's own
/// first), or only those taking bookings in the app; two to a row.
class VenuesScreen extends ConsumerStatefulWidget {
  const VenuesScreen({super.key});

  @override
  ConsumerState<VenuesScreen> createState() => _VenuesScreenState();
}

class _VenuesScreenState extends ConsumerState<VenuesScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  List<VenueCard>? _items;
  List<({String id, String name})> _cities = const [];
  late String? _city = ref.read(authProvider).profile?.cityId;
  bool _bookable = false;
  String? _size;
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
    cities().then((list) {
      if (mounted) setState(() => _cities = list);
    }, onError: (_) {});
    _reload();
  }

  @override
  void dispose() {
    _live?.dispose();
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // A venue of the city shown added, changed or closed: the list reads again.
  LiveTopic? _live;
  String? _liveCity;

  void _followCity() {
    if (_liveCity == _city && (_live != null || _city == null)) return;
    _live?.dispose();
    _liveCity = _city;
    final city = _city;
    _live = city == null ? null : LiveTopic('venues:$city', () => mounted ? _reload() : null, wait: const Duration(seconds: 2));
  }

  Future<void> _reload() async {
    _followCity();
    final gen = ++_generation;
    setState(() => _error = null);
    try {
      final r = await searchVenues(0, query: _search.text, cityId: _city, bookable: _bookable, size: _size);
      if (gen != _generation || !mounted) return;
      setState(() {
        _items = r.items;
        _more = r.more;
        _page = 0;
      });
    } catch (e) {
      if (gen == _generation && mounted) setState(() => _error = dbCode(e));
    }
  }

  Future<void> _loadMore() async {
    final gen = _generation;
    setState(() => _loadingMore = true);
    try {
      final r = await searchVenues(_page + 1, query: _search.text, cityId: _city, bookable: _bookable, size: _size);
      if (gen != _generation || !mounted) return;
      setState(() {
        _items = [...?_items, ...r.items];
        _more = r.more;
        _page++;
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

  void _setFilter({String? city, bool clearCity = false, bool? bookable, String? size, bool clearSize = false}) {
    setState(() {
      if (clearSize) _size = null;
      if (size != null) _size = size;
      if (clearCity) _city = null;
      if (city != null) _city = city;
      if (bookable != null) _bookable = bookable;
      _items = null;
    });
    _reload();
  }

  /// The size of court (as venue owners list them): any, or one.
  Future<void> _pickSize() async {
    final options = ['', ...venueFormats];
    final i = await showGlassOptions(
      context,
      title: 'قياس الملعب',
      options: [for (final f in options) GlassAction(f.isEmpty ? 'كل القياسات' : formatLabel(f))],
      checked: options.indexOf(_size ?? ''),
    );
    if (i == null || !mounted) return;
    options[i].isEmpty ? _setFilter(clearSize: true) : _setFilter(size: options[i]);
  }

  Future<void> _pickCity() async {
    final c = context.colors;
    final picked = await showGlassSheet<String>(
      context,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          children: [
            for (final city in [(id: '', name: _allCities), ..._cities])
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                selected: (_city ?? '') == city.id,
                selectedTileColor: c.accent.withValues(alpha: 0.15),
                selectedColor: c.ink,
                title: T(city.name, size: 16, weight: FontWeight.w600),
                trailing: (_city ?? '') == city.id ? Icon(PhBold.check, color: c.accentText) : null,
                onTap: () => Navigator.of(context).pop(city.id),
              ),
          ],
        ),
      ),
    );
    if (picked == null || picked == (_city ?? '')) return;
    picked.isEmpty ? _setFilter(clearCity: true) : _setFilter(city: picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.of(context).padding.top;
    final items = _items;
    final query = _search.text.trim();
    final cityName = _city == null ? _allCities : _cities.where((x) => x.id == _city).map((x) => x.name).firstOrNull ?? st('discovery.city');
    final width = MediaQuery.of(context).size.width;
    // One large photo card per row on a phone, as on a booking app.
    final columns = width >= 900 ? 3 : (width >= 600 ? 2 : 1);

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
            SliverGlassBar(title: st('venues.title')),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(header: true, child: T(st('venues.title'), size: 30, weight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _search,
                      onChanged: _onSearch,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: st('venues.searchPlaceholder'),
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
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _Chip(icon: PhRegular.mapPin, label: cityName, selected: _city != null, onTap: _pickCity, caret: true),
                        _Chip(
                          icon: PhRegular.soccerBall,
                          label: _size == null ? 'القياس' : formatLabel(_size!),
                          selected: _size != null,
                          onTap: _pickSize,
                          caret: true,
                        ),
                        _Chip(
                          icon: PhRegular.calendarCheck,
                          label: st('venues.bookable'),
                          selected: _bookable,
                          onTap: () => _setFilter(bookable: !_bookable),
                        ),
                      ],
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
                      const Notice(_loadError),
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
                sliver: SliverGrid.count(
                  crossAxisCount: columns,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.45,
                  children: List.generate(columns * 3, (_) => const Skeleton(height: 220, radius: 22)),
                ),
              )
            else if (items.isEmpty)
              SliverToBoxAdapter(
                child: EmptyState(
                  icon: PhFill.court,
                  title: query.isNotEmpty ? st('venues.emptySearch', {'q': query}) : st('venues.empty'),
                  body: query.isNotEmpty ? st('venues.emptySearchBody') : st('venues.emptyBody'),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.45,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) => Rise(
                    key: ValueKey(items[i].id),
                    index: i % 8,
                    child: VenueTile(venue: items[i], onTap: () => context.push('/venue/${items[i].id}')),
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

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label, required this.selected, required this.onTap, this.caret = false});

  final IconData icon;
  final String label;
  final bool selected, caret;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ink = selected ? c.accentInk : c.ink;
    return Semantics(
      selected: selected,
      child: Tap(
        onTap: onTap,
        depth: 0.95,
        label: label,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? c.accent : c.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? c.accent : c.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: ink),
              const SizedBox(width: 6),
              T(label, size: 13, weight: FontWeight.w700, color: ink),
              if (caret) ...[const SizedBox(width: 4), Icon(PhRegular.caretDown, size: 13, color: ink)],
            ],
          ),
        ),
      ),
    );
  }
}
