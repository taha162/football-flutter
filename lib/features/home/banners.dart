import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/links.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart' show publicUrl;
import '../../ui/kit.dart';

/// The admins' picture banners on home (2:1): they turn by themselves every
/// few seconds and can be swiped; a dot marks each. A tap opens its page in
/// the app, or its web address in the browser.
class HomeBanners extends StatefulWidget {
  const HomeBanners({super.key, required this.banners});

  final List<HomeBanner> banners;

  @override
  State<HomeBanners> createState() => _HomeBannersState();
}

class _HomeBannersState extends State<HomeBanners> {
  final _pages = PageController();
  Timer? _turn;
  int _at = 0;

  static const _every = Duration(milliseconds: 4500);

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _turn?.cancel();
    if (widget.banners.length < 2) return;
    _turn = Timer.periodic(_every, (_) {
      if (!mounted || !_pages.hasClients) return;
      final next = (_at + 1) % widget.banners.length;
      final reduce = MediaQuery.of(context).disableAnimations;
      if (reduce || next == 0) {
        _pages.jumpToPage(next);
      } else {
        _pages.animateToPage(next, duration: const Duration(milliseconds: 520), curve: Motion.easeOut);
      }
    });
  }

  @override
  void didUpdateWidget(HomeBanners old) {
    super.didUpdateWidget(old);
    if (old.banners.length != widget.banners.length) _start();
  }

  @override
  void dispose() {
    _turn?.cancel();
    _pages.dispose();
    super.dispose();
  }

  Future<void> _open(HomeBanner b) async {
    final link = b.link?.trim() ?? '';
    if (link.isEmpty) return;
    if (link.startsWith('/')) {
      // A page of the app: only its own screens (the rest is home).
      final route = screenFor(link);
      if (route != '/' && mounted) await context.push(route);
      return;
    }
    final uri = Uri.tryParse(link);
    if (uri != null && uri.scheme == 'https') await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final list = widget.banners;
    if (list.isEmpty) return const SizedBox.shrink();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 2,
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(24),
            child: NotificationListener<ScrollStartNotification>(
              // A finger on it: it waits, then turns again by itself.
              onNotification: (n) {
                if (n.dragDetails != null) _start();
                return false;
              },
              child: PageView.builder(
                controller: _pages,
                itemCount: list.length,
                onPageChanged: (i) => setState(() => _at = i),
                itemBuilder: (context, i) {
                  final b = list[i];
                  return Tap(
                    onTap: (b.link ?? '').trim().isEmpty ? null : () => _open(b),
                    depth: 0.98,
                    label: 'إعلان ${i + 1} من ${list.length}',
                    child: LayoutBuilder(
                      builder: (context, box) => CachedNetworkImage(
                        imageUrl: publicUrl('home-banners', b.imagePath) ?? '',
                        fit: BoxFit.cover,
                        memCacheWidth: (box.maxWidth * dpr).round(),
                        fadeInDuration: const Duration(milliseconds: 180),
                        placeholder: (_, _) => ColoredBox(color: c.surface3),
                        errorWidget: (_, _, _) => ColoredBox(color: c.surface3),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        if (list.length > 1) ...[
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < list.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == _at ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(color: i == _at ? (c.dark ? c.accent : c.pitch) : c.lineStrong, borderRadius: BorderRadius.circular(3)),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
