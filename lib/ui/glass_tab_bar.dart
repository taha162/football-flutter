import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'motion_icons.dart';
import 'phone_bars.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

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
  static double spaceOf(BuildContext context) => MediaQuery.paddingOf(context).bottom + 92 + above;

  /// What stands on it for now (an occasion's snow).
  static double above = 0;

  static const _widest = 480.0, _side = 21.0, _around = 20.0, _height = 62.0;

  /// The glass pill itself, inside a bar of this [size].
  static Rect pillIn(Size size) {
    final width = math.min(size.width, _widest);
    return Rect.fromLTWH((size.width - width) / 2 + _side, _around, width - 2 * _side, _height);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget icon(TabItem t, bool on) {
      // The picked tab's icon springs up as it fills in; the keys make it a
      // new icon each time a tab is picked, so it springs every time.
      final i = on ? PopIcon(key: const ValueKey(true), child: Icon(t.activeIcon, size: 24)) : Icon(t.icon, key: const ValueKey(false), size: 24);
      if (t.badge <= 0) return i;
      return Stack(
        key: ValueKey(on),
        clipBehavior: Clip.none,
        children: [
          i,
          PositionedDirectional(
            top: -4,
            end: -10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: c.danger,
                shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(9)),
              ),
              child: Text(
                t.badge > 99 ? '99+' : '${t.badge}',
                style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700, height: 1.2),
              ),
            ),
          ),
        ],
      );
    }

    // Apple's floating tab bar: a capsule of Liquid Glass whose selected tab
    // sits in a lens that slides, stretches and refracts what is under it.
    // Its labels keep one size whatever the phone's text size, as the
    // iPhone's own do: grown, five names run into one another.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1,
      // Above Android's three buttons, where the phone has them on the screen.
      child: Padding(
        padding: EdgeInsets.only(bottom: math.max(0, buttonsUnder(context) + 8 - _around)),
        // Phone-sized in the middle of a tablet, or of a phone on its side.
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _widest),
            child: lg.GlassTabBar.bottom(
              horizontalPadding: _side,
              verticalPadding: _around,
              barHeight: _height,
              tabs: [for (final t in items) lg.GlassTab(icon: icon(t, false), activeIcon: icon(t, true), label: t.label, semanticLabel: t.label)],
              selectedIndex: index,
              onTabSelected: (i) {
                if (i != index) HapticFeedback.selectionClick();
                onSelect(i);
              },
              selectedIconColor: c.dark ? c.accent : c.pitch,
              selectedLabelColor: c.dark ? c.accent : c.pitch,
              unselectedIconColor: c.muted,
              unselectedLabelColor: c.muted,
              // The size of the iPhone's own tab labels, in the system font.
              labelFontSize: 10,
              textStyle: const TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w500, letterSpacing: 0),
            ),
          ),
        ),
      ),
    );
  }
}
