import 'package:flutter/services.dart';
import 'package:liquidum/liquidum.dart' as lq;
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

class TabItem {
  const TabItem({required this.label, required this.icon, required this.activeIcon, this.badge = 0});

  final String label;
  final IconData icon, activeIcon;
  final int badge;
}

/// The tab bar: iOS 26's floating bar of Liquid Glass (liquidum's, on
/// iPhone and Android alike). Pressing it lifts the chosen tab into a lens
/// that follows the finger across the tabs. On a tablet it stays
/// phone-sized in the middle; right to left, the tabs mirror.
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
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottom > 0 ? bottom : 12),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: lq.GlassTabBar(
            items: [
              for (final t in items)
                lq.GlassTabItem(
                  icon: Icon(t.icon),
                  selectedIcon: Icon(t.activeIcon),
                  label: t.label,
                  badge: t.badge > 0 ? (t.badge > 99 ? '99+' : '${t.badge}') : null,
                ),
            ],
            selectedIndex: index,
            // The bar takes the app's light or dark, as the pages under it do.
            brightness: c.dark ? Brightness.dark : Brightness.light,
            adaptive: false,
            selectedColor: c.dark ? c.accent : c.pitch,
            badgeColor: c.danger,
            labelStyle: const TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w700),
            onSelected: (i) {
              if (i != index) HapticFeedback.selectionClick();
              onSelect(i);
            },
            onReselected: onSelect,
          ),
        ),
      ),
    );
  }
}
