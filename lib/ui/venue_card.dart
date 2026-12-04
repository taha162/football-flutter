import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'kit.dart';
import 'icons.dart';

/// A venue: its cover, name, area, and the lowest court price.
class VenueTile extends StatelessWidget {
  const VenueTile({super.key, required this.venue, this.onTap});

  final VenueCard venue;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cover = publicUrl('venue-images', venue.coverPath);
    return Tap(
      onTap: onTap,
      label: venue.name,
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: c.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: cover == null
                  ? Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF0F3A1F), Color(0xFF06120B)]),
                      ),
                      child: Icon(PhFill.soccerBall, size: 36, color: c.accent.withValues(alpha: 0.7)),
                    )
                  : CachedNetworkImage(
                      imageUrl: cover,
                      fit: BoxFit.cover,
                      memCacheWidth: 510,
                      placeholder: (_, _) => Container(color: c.surface3),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: T(venue.name, weight: FontWeight.w700, maxLines: 1)),
                      if (venue.verified) ...[const SizedBox(width: 4), Icon(PhFill.sealCheck, size: 15, color: c.accentText)],
                    ],
                  ),
                  T(venue.area ?? venue.city ?? '', muted: true, size: 12, maxLines: 1),
                  if (venue.minPrice != null) T('من ${formatPrice(venue.minPrice!)}', size: 12, weight: FontWeight.w700, color: c.accentText),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
