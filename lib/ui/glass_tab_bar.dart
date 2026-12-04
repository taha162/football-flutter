import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

class TabItem {
  const TabItem({required this.label, required this.icon, required this.activeIcon, this.badge = 0});

  final String label;
  final IconData icon, activeIcon;
  final int badge;
}

/// The tab bar: a floating pill of frosted glass over the page (as iOS's
/// Liquid Glass bar), the chosen tab in a lime drop that slides between tabs.
class GlassTabBar extends StatelessWidget {
  const GlassTabBar({super.key, required this.items, required this.index, required this.onSelect});

  final List<TabItem> items;
  final int index;
  final ValueChanged<int> onSelect;

  /// How much room the bar takes at the bottom, for lists to scroll above it.
  static double spaceOf(BuildContext context) => MediaQuery.of(context).padding.bottom + 92;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.of(context).padding.bottom;
    final reduce = MediaQuery.of(context).disableAnimations;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottom > 0 ? bottom : 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            height: 64,
            decoration: BoxDecoration(
              color: (c.dark ? const Color(0xFF111712) : Colors.white).withValues(alpha: c.dark ? 0.72 : 0.78),
              borderRadius: BorderRadius.circular(32),
              border: Border.all(color: (c.dark ? Colors.white : Colors.black).withValues(alpha: 0.08)),
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth / items.length;
                final rtl = Directionality.of(context) == TextDirection.rtl;
                final start = index * w + 6;
                return Stack(
                  children: [
                    AnimatedPositioned(
                      duration: reduce ? Duration.zero : const Duration(milliseconds: 380),
                      curve: Curves.easeOutBack,
                      top: 6,
                      bottom: 6,
                      left: rtl ? null : start,
                      right: rtl ? start : null,
                      width: w - 12,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.accent.withValues(alpha: c.dark ? 0.22 : 0.35),
                          borderRadius: BorderRadius.circular(26),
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
          style: TextStyle(fontFamily: Fonts.text, fontSize: 11, fontWeight: on ? FontWeight.w700 : FontWeight.w600, color: color, height: 1.3),
        ),
      ],
    );
  }
}
