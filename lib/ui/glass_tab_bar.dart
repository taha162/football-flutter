import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'glass.dart';

class TabItem {
  const TabItem({required this.label, required this.icon, required this.activeIcon, this.badge = 0});

  final String label;
  final IconData icon, activeIcon;
  final int badge;
}

/// The tab bar: a floating pill of Liquid Glass over the page; the chosen
/// tab sits in a drop of lime glass that stretches as it slides to the next
/// tab and settles. On a tablet it stays phone-sized in the middle.
class GlassTabBar extends StatelessWidget {
  const GlassTabBar({super.key, required this.items, required this.index, required this.onSelect});

  final List<TabItem> items;
  final int index;
  final ValueChanged<int> onSelect;

  /// How much room the bar takes at the bottom, for lists to scroll above it.
  static double spaceOf(BuildContext context) => MediaQuery.paddingOf(context).bottom + 92;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final reduce = MediaQuery.of(context).disableAnimations;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottom > 0 ? bottom : 12),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SizedBox(
            height: 66,
            child: LiquidGlass(
              radius: 33,
              // On Android the bar is nearly solid instead of blurring the
              // list under it on every frame of a scroll.
              backdrop: isApple(context),
              opacity: isApple(context) ? null : (c.dark ? 0.94 : 0.95),
              child: LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth / items.length;
                  final rtl = Directionality.of(context) == TextDirection.rtl;
                  final start = index * w + 5;
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        duration: reduce ? Duration.zero : const Duration(milliseconds: 420),
                        curve: Curves.easeOutBack,
                        top: 5,
                        bottom: 5,
                        left: rtl ? null : start,
                        right: rtl ? start : null,
                        width: w - 10,
                        // The drop stretches while it travels, then springs back.
                        child: TweenAnimationBuilder<double>(
                          key: ValueKey(index),
                          tween: Tween(begin: reduce ? 1 : 1.22, end: 1),
                          duration: reduce ? Duration.zero : const Duration(milliseconds: 520),
                          curve: Curves.elasticOut,
                          builder: (context, s, child) => Transform.scale(scaleX: s, scaleY: 2 - s, child: child),
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(28)),
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  c.accent.withValues(alpha: c.dark ? 0.30 : 0.50),
                                  c.accent.withValues(alpha: c.dark ? 0.16 : 0.30),
                                ],
                              ),
                              shadows: [BoxShadow(color: c.accent.withValues(alpha: 0.18), blurRadius: 12)],
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < items.length; i++)
                            Expanded(
                              child: Semantics(
                                selected: i == index,
                                button: true,
                                label: items[i].label,
                                excludeSemantics: true,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    if (i != index) HapticFeedback.selectionClick();
                                    onSelect(i);
                                  },
                                  child: _Tab(item: items[i], on: i == index),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.item, required this.on});

  final TabItem item;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = on ? c.ink : c.muted;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedScale(
              scale: on ? 1.08 : 1,
              duration: const Duration(milliseconds: 200),
              child: Icon(on ? item.activeIcon : item.icon, size: 24, color: on ? c.accentText : color),
            ),
            if (item.badge > 0)
              PositionedDirectional(
                top: -4,
                end: -10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.danger, borderRadius: BorderRadius.circular(9)),
                  child: Text(
                    item.badge > 99 ? '99+' : '${item.badge}',
                    style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700, height: 1.2),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          item.label,
          maxLines: 1,
          overflow: TextOverflow.fade,
          softWrap: false,
          style: TextStyle(fontFamily: Fonts.text, fontSize: 11, fontWeight: on ? FontWeight.w700 : FontWeight.w600, color: color, height: 1.3),
        ),
      ],
    );
  }
}
