import 'package:flutter/services.dart';
import 'package:liquidum/liquidum.dart' as lq;
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// iPhone and iPad (and the Mac): the places that get Apple's look.
bool isApple(BuildContext context) => switch (Theme.of(context).platform) {
  TargetPlatform.iOS || TargetPlatform.macOS => true,
  _ => false,
};

/// A surface of Liquid Glass (liquidum's, measured against iOS 26): what is
/// behind it bends at the edges, frosts and brightens, and its rim catches
/// the light; on iPhone and Android alike. [radius] null makes a capsule (a
/// circle when the box is square).
///
/// liquidum reads what is behind the glass from the screen, so glass must
/// not sit inside an `Opacity` (fade it with [visible] instead).
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = 28,
    this.tint,
    this.opacity,
    this.blur = 18,
    this.shadow = true,
    this.onDark = false,
    this.rim = true,
    this.visible = true,
    this.interactive = false,
    this.tintStrength = 0.45,
  });

  final Widget child;

  /// Corner radius; null for a capsule.
  final double? radius;

  /// A colour mixed into the glass (the lime for a chosen thing).
  final Color? tint;

  /// How much of the page's surface colour lies over the glass, for text
  /// that has to stay easy to read over busy content (0 none, 1 solid).
  final double? opacity;

  /// Kept for older call sites; liquidum sets its own blur, shadow and rim
  /// for the glass's size, as UIKit does.
  final double blur;
  final bool shadow, rim;

  /// Glass laid over a photo or the night board: always the dark kind.
  final bool onDark;

  /// The glass materializes and dematerializes as this changes.
  final bool visible;

  /// Swells and glows under the finger.
  final bool interactive;

  /// How strongly [tint] colours the glass (a prominent button: nearly solid).
  final double tintStrength;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final veil = opacity;
    final shape = radius == null ? const StadiumBorder() : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius!));
    // The tint is painted here rather than handed to liquidum, which tints
    // only where Impeller's shaders run: the lime of a main button stays the
    // same on every phone.
    final fill = tint != null
        ? tint!.withValues(alpha: tintStrength)
        : (veil != null && veil > 0 && !onDark ? c.surface.withValues(alpha: (veil * 0.6).clamp(0.0, 0.6)) : null);
    return lq.Glass(
      radius: radius,
      brightness: onDark ? Brightness.dark : null,
      style: onDark ? lq.GlassStyle.clear : lq.GlassStyle.regular,
      visible: visible,
      interactive: interactive,
      child: fill == null
          ? child
          : DecoratedBox(
              decoration: ShapeDecoration(shape: shape, color: fill),
              child: child,
            ),
    );
  }
}

/// A round glass button with an icon (back, share, close): it swells and
/// glows under the finger, as iOS 26's do.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({super.key, required this.icon, required this.label, required this.onTap, this.size = 44, this.onDark = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: lq.GlassButton(
        icon: icon,
        style: onDark ? lq.GlassStyle.clear : lq.GlassStyle.regular,
        size: size >= 48 ? lq.GlassButtonSize.large : lq.GlassButtonSize.medium,
        onPressed: () {
          HapticFeedback.selectionClick();
          onTap();
        },
      ),
    );
  }
}

/// The bar at the top of a list page, as on iOS: invisible over the large
/// title, then glass with the small title once the page scrolls under it.
class SliverGlassBar extends StatelessWidget {
  const SliverGlassBar({super.key, required this.title, this.actions = const [], this.leading});

  final String title;
  final List<Widget> actions;

  /// At the start of the bar (a back button on a pushed page).
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return SliverPersistentHeader(
      pinned: true,
      delegate: _GlassBarDelegate(title: title, actions: actions, leading: leading, height: top + 48, top: top),
    );
  }
}

class _GlassBarDelegate extends SliverPersistentHeaderDelegate {
  _GlassBarDelegate({required this.title, required this.actions, required this.height, required this.top, this.leading});

  final String title;
  final List<Widget> actions;
  final Widget? leading;
  final double height, top;

  /// The bar is this much taller at rest (the gap above the large title);
  /// as the page scrolls it shrinks to [height], and how far it has shrunk
  /// tells how far the page has scrolled. (Flutter's `overlapsContent` is
  /// always false for the first sliver, so it can't be used here.)
  static const _rest = 12.0;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height + _rest;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final c = context.colors;
    // Follows the finger: the glass and the small title fade in over the
    // first few points of scrolling, and back out as the page returns to the top.
    final t = (shrinkOffset / _rest).clamp(0.0, 1.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        // The glass materializes once the page passes under the bar (it
        // can't be faded with an Opacity: it reads the screen behind it).
        LiquidGlass(radius: 0, visible: t > 0.5, child: const SizedBox.expand()),
        Positioned(
          left: 12,
          right: 12,
          top: top,
          height: height - top,
          child: Row(
            children: [
              SizedBox(width: 44, child: leading),
              Expanded(
                child: Opacity(
                  opacity: t,
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w700, fontSize: 17, color: c.ink),
                  ),
                ),
              ),
              SizedBox(
                width: 44,
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  bool shouldRebuild(_GlassBarDelegate old) => old.title != title || old.height != height || old.actions != actions || old.leading != leading;
}

/// A sheet from the bottom of the screen, of Liquid Glass on both systems:
/// it floats a little above the screen's edges, as iOS 26's do, and keeps
/// its content above the keyboard.
Future<R?> showGlassSheet<R>(BuildContext context, {required Widget Function(BuildContext) builder, bool scrollControlled = true}) {
  return showModalBottomSheet<R>(
    context: context,
    isScrollControlled: scrollControlled,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: Colors.black.withValues(alpha: context.colors.dark ? 0.48 : 0.2),
    builder: (context) {
      final body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 12),
              width: 40,
              height: 5,
              decoration: BoxDecoration(color: context.colors.faint.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(3)),
            ),
          ),
          Flexible(child: builder(context)),
        ],
      );
      return Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, MediaQuery.paddingOf(context).bottom > 0 ? 6 : 8),
        child: LiquidGlass(radius: 34, opacity: 0.75, child: body),
      );
    },
  );
}

/// Asks to confirm something: iOS 26's alert of Liquid Glass, on both
/// systems. True when the member confirmed.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? body,
  required String confirm,
  String cancel = 'إلغاء',
  bool destructive = false,
}) async {
  final yes = lq.GlassAlertAction(label: confirm, destructive: destructive);
  final chosen = await lq.showGlassAlert(
    context: context,
    title: title,
    message: body,
    actions: [
      lq.GlassAlertAction(label: cancel, cancel: true),
      yes,
    ],
  );
  return identical(chosen, yes);
}

/// Asks for one piece of text in an alert of glass (a reason, a note). The
/// text, or null when the member cancelled; with [required], an empty
/// answer asks again.
Future<String?> askInAlert(
  BuildContext context, {
  required String title,
  String? message,
  required String placeholder,
  required String saveLabel,
  String cancel = 'إلغاء',
  int maxLength = 300,
  bool required = false,
  bool destructive = false,
  String initial = '',
}) async {
  final controller = TextEditingController(text: initial);
  try {
    while (true) {
      final save = lq.GlassAlertAction(label: saveLabel, destructive: destructive);
      final chosen = await lq.showGlassAlert(
        context: context,
        title: title,
        message: message,
        textFields: [lq.GlassAlertTextField(controller: controller, placeholder: placeholder)],
        actions: [
          lq.GlassAlertAction(label: cancel, cancel: true),
          save,
        ],
      );
      if (!identical(chosen, save)) return null;
      var text = controller.text.trim();
      if (text.length > maxLength) text = text.substring(0, maxLength);
      if (text.isNotEmpty || !required) return text;
      if (!context.mounted) return null;
    }
  } finally {
    controller.dispose();
  }
}
