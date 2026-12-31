import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'glass.dart';
import 'kit.dart';
import 'icons.dart';
import 'layout.dart';

/// A venue: its cover, name, area, and the lowest court price.
class VenueTile extends StatelessWidget {
  const VenueTile({super.key, required this.venue, this.onTap});

  final VenueCard venue;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cover = publicUrl('venue-images', venue.coverPath);
    final place = venue.area ?? venue.city ?? '';
    // The photo is the card: name, area and price over it on a dark fade.
    return Tap(
      onTap: onTap,
      label: venue.name,
      child: ClipRSuperellipse(
        borderRadius: BorderRadius.circular(26),
        child: Stack(
          fit: StackFit.expand,
          children: [
            cover == null
                ? DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF1F6B3A), Color(0xFF06120B)]),
                    ),
                    // Above the middle, clear of a name on two lines.
                    child: Align(
                      alignment: const Alignment(0, -0.55),
                      child: Icon(PhFill.soccerBall, size: 40, color: c.accent.withValues(alpha: 0.6)),
                    ),
                  )
                : CachedNetworkImage(
                    imageUrl: cover,
                    fit: BoxFit.cover,
                    memCacheWidth: 720,
                    placeholder: (_, _) => Container(color: c.surface3),
                    errorWidget: (_, _, _) => Container(color: c.surface3),
                  ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0x00000000), Color(0xD9050A07)],
                  stops: [0, 0.38, 1],
                ),
              ),
            ),
            if (venue.verified)
              PositionedDirectional(
                top: 10,
                end: 10,
                child: LiquidGlass(
                  radius: null,
                  onDark: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(PhFill.sealCheck, size: 14, color: c.accent),
                        const SizedBox(width: 4),
                        const T('موثّق', size: 11, weight: FontWeight.w700, color: Colors.white),
                      ],
                    ),
                  ),
                ),
              ),
            PositionedDirectional(
              start: 14,
              end: 14,
              bottom: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  T(venue.name, weight: FontWeight.w800, size: 17, color: Colors.white, maxLines: 2),
                  const SizedBox(height: 2),
                  Ends(
                    runGap: 2,
                    start: place.isEmpty
                        ? const SizedBox.shrink()
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(PhFill.mapPin, size: 13, color: Colors.white70),
                              const SizedBox(width: 3),
                              Flexible(child: T(place, size: 12, color: Colors.white70, maxLines: 1)),
                            ],
                          ),
                    end: venue.minPrice == null
                        ? const SizedBox.shrink()
                        : Whole(T('${formatPrice(venue.minPrice!)} / ساعة', size: 13, weight: FontWeight.w800, color: c.accent, maxLines: 1)),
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
