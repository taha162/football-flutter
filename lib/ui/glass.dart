import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'icons.dart';

/// iPhone and iPad (and the Mac): the places that get Apple's look.
bool isApple(BuildContext context) => switch (Theme.of(context).platform) {
  TargetPlatform.iOS || TargetPlatform.macOS => true,
  _ => false,
};

/// Liquid Glass on every phone: iPhone's own look, imitated on Android.
bool useGlass(BuildContext context) => true;

/// A colour matrix that makes what is behind the glass more vivid, as
/// Apple's Liquid Glass does (the blur alone turns colours grey).
List<double> saturation(double s) {
  const r = 0.2126, g = 0.7152, b = 0.0722;
  final i = 1 - s;
  return [
    r * i + s, g * i, b * i, 0, 0, //
    r * i, g * i + s, b * i, 0, 0, //
    r * i, g * i, b * i + s, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}

/// The filter behind floating glass: blur and vivid colour on Apple devices,
/// a lighter plain blur elsewhere.
ImageFilter glassFilter({required bool apple, double blur = 18}) => ImageFilter.compose(
  outer: ImageFilter.blur(sigmaX: apple ? blur : blur * 0.8, sigmaY: apple ? blur : blur * 0.8, tileMode: TileMode.mirror),
  inner: ColorFilter.matrix(saturation(apple ? 1.8 : 1.6)),
);

/// A surface of Liquid Glass, on iPhone and Android alike: a sheen on its
/// upper half, a rim that catches the light at its edges, a soft shadow.
///
/// Only glass that floats over moving content ([backdrop]: the bars, sheets,
/// alerts, the call pill) blurs what is behind it; glass in a page (buttons,
/// chips, fields) is drawn without reading the screen, so a list full of it
/// scrolls as smoothly as a plain one, on any phone. It is always drawn where
/// it is laid out, scrolling, sliding or fading.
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
    this.backdrop = false,
  });

  final Widget child;

  /// Corner radius; null for a capsule.
  final double? radius;

  /// A colour laid into the glass (the lime of a main button).
  final Color? tint;

  /// How much of the page's surface colour covers floating glass.
  final double? opacity;
  final double blur;
  final bool shadow;

  /// Glass laid over a photo or the night board: always the dark kind.
  final bool onDark;

  /// The light-catching edge; off for glass that spans the screen (a top bar).
  final bool rim;

  /// Shown, or faded away.
  final bool visible;

  /// Kept for older call sites (a press is answered by [Tap]).
  final bool interactive;

  /// How strongly [tint] colours the glass (a main button: nearly solid).
  final double tintStrength;

  /// Blurs what is behind it: for glass that floats over moving content.
  final bool backdrop;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final apple = isApple(context);
    final dark = onDark || c.dark;
    final ShapeBorder shape = radius == null ? const StadiumBorder() : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius!));
    final base = onDark ? Colors.black : (dark ? const Color(0xFF141B16) : Colors.white);
    // Floating glass lets more through; glass in a page is nearly the page's
    // surface, so it reads as a raised piece of the same material.
    final cover = opacity ?? (onDark ? 0.28 : (backdrop ? (dark ? 0.48 : 0.5) : (dark ? 0.5 : 0.62)));
    final fill = tint != null ? Color.alphaBlend(tint!.withValues(alpha: tintStrength), base.withValues(alpha: cover)) : base.withValues(alpha: cover);

    Widget glass = DecoratedBox(
      decoration: ShapeDecoration(shape: shape, color: fill),
      child: DecoratedBox(
        // The sheen: light falling on the upper half.
        decoration: ShapeDecoration(
          shape: shape,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.48, 1],
            colors: [
              Colors.white.withValues(alpha: dark ? 0.16 : (tint != null ? 0.36 : 0.7)),
              Colors.white.withValues(alpha: 0),
              // Light passing through gathers again at the bottom edge.
              Colors.white.withValues(alpha: dark ? 0.05 : (tint != null ? 0.12 : 0.25)),
            ],
          ),
        ),
        child: rim
            ? CustomPaint(
                foregroundPainter: _Rim(shape: shape, dark: dark),
                child: child,
              )
            : child,
      ),
    );
    if (backdrop) {
      glass = ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        // Grouped: every piece of glass on the page shares one read of what
        // is behind it (cheap enough for Android too).
        child: BackdropFilter.grouped(
          filter: glassFilter(apple: apple, blur: blur),
          child: glass,
        ),
      );
    } else {
      glass = ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: glass,
      );
    }
    if (shadow && !onDark) {
      // Painted outside the shape only: under see-through glass a shadow
      // would show as a grey box inside it.
      glass = CustomPaint(
        painter: _OuterShadow(
          shape: shape,
          color: Colors.black.withValues(alpha: dark ? 0.3 : (backdrop ? 0.1 : 0.07)),
          blur: backdrop ? 30 : 14,
          spread: backdrop ? -6 : -4,
          offset: Offset(0, backdrop ? 10 : 4),
        ),
        child: glass,
      );
    }
    if (!visible) return const SizedBox.shrink();
    return glass;
  }
}

class _OuterShadow extends CustomPainter {
  _OuterShadow({required this.shape, required this.color, required this.blur, required this.spread, required this.offset});

  final ShapeBorder shape;
  final Color color;
  final double blur, spread;
  final Offset offset;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final outline = shape.getOuterPath(rect);
    canvas.save();
    canvas.clipPath(Path.combine(PathOperation.difference, Path()..addRect(rect.inflate(blur * 3 + offset.distance)), outline));
    canvas.drawPath(
      shape.getOuterPath(rect.inflate(spread).shift(offset)),
      Paint()
        ..color = color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur / 2),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterShadow old) => old.color != color || old.shape != shape || old.blur != blur || old.spread != spread || old.offset != offset;
}

/// The rim: bright where the light comes in (top and the leading corner),
/// faint along the sides, catching again at the bottom, as glass bends light.
class _Rim extends CustomPainter {
  _Rim({required this.shape, required this.dark});

  final ShapeBorder shape;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // The thickness of the glass: a soft band just inside the edge, lit at
    // the top and shaded at the bottom, as light bends through a lens.
    canvas.drawPath(
      shape.getInnerPath(rect.deflate(2.5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.45, 1],
          colors: [
            Colors.white.withValues(alpha: dark ? 0.12 : 0.55),
            Colors.white.withValues(alpha: 0),
            (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.06 : 0.05),
          ],
        ).createShader(rect),
    );
    final path = shape.getInnerPath(rect.deflate(0.6));
    final strong = dark ? 0.5 : 1.0;
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0, 0.35, 0.7, 1],
          colors: [
            Colors.white.withValues(alpha: strong),
            Colors.white.withValues(alpha: strong * 0.15),
            Colors.white.withValues(alpha: strong * 0.08),
            Colors.white.withValues(alpha: strong * 0.55),
          ],
        ).createShader(rect),
    );
    if (!dark) {
      // A hairline outside the rim so white glass still has an edge on white.
      canvas.drawPath(
        shape.getOuterPath(rect),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = Colors.black.withValues(alpha: 0.08),
      );
    }
  }

  @override
  bool shouldRepaint(_Rim old) => old.dark != dark || old.shape != shape;
}

/// A round glass button with an icon (back, share, close): it swells a
/// little under the finger, as Liquid Glass controls do.
class GlassIconButton extends StatefulWidget {
  const GlassIconButton({super.key, required this.icon, required this.label, required this.onTap, this.size = 44, this.onDark = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double size;
  final bool onDark;

  @override
  State<GlassIconButton> createState() => _GlassIconButtonState();
}

class _GlassIconButtonState extends State<GlassIconButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reduce = MediaQuery.of(context).disableAnimations;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _down && !reduce ? 1.12 : 1,
          duration: Duration(milliseconds: _down ? 120 : 320),
          curve: _down ? Curves.easeOut : Curves.elasticOut,
          child: SizedBox.square(
            dimension: widget.size,
            child: LiquidGlass(
              radius: null,
              onDark: widget.onDark,
              backdrop: true,
              child: Center(
                child: Icon(widget.icon, size: widget.size * 0.45, color: widget.onDark ? Colors.white : c.ink),
              ),
            ),
          ),
        ),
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
        if (t > 0)
          Opacity(
            opacity: t,
            child: LiquidGlass(
              radius: 0,
              shadow: false,
              rim: false,
              backdrop: true,
              // A hairline under the bar, as iOS draws it.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.line.withValues(alpha: 0.8), width: 0.5)),
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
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
/// it floats a little above the screen's edges and over the tab bar, as
/// iOS 26's do, and keeps its content above the keyboard.
Future<R?> showGlassSheet<R>(BuildContext context, {required Widget Function(BuildContext) builder, bool scrollControlled = true}) {
  return showModalBottomSheet<R>(
    context: context,
    // Over everything, the tab bar included.
    useRootNavigator: true,
    isScrollControlled: scrollControlled,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: Colors.black.withValues(alpha: context.colors.dark ? 0.48 : 0.22),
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
        child: LiquidGlass(radius: 34, backdrop: true, blur: 30, opacity: context.colors.dark ? 0.72 : 0.78, child: body),
      );
    },
  );
}

/// One choice of a glass alert or options list.
class GlassAction {
  const GlassAction(this.label, {this.destructive = false, this.icon});

  final String label;
  final bool destructive;
  final IconData? icon;
}

/// An alert of Liquid Glass in the middle of the screen (iOS 26's, on both
/// systems): its title, its message, a text field when asked, and its
/// buttons, the first one the way out. It doesn't move under the finger;
/// each button does what it says, right to left as left to right. The index
/// of the button pressed, or null when dismissed.
Future<int?> showGlassAlert(
  BuildContext context, {
  required String title,
  String? message,
  required List<GlassAction> actions,
  TextEditingController? field,
  String? placeholder,
}) {
  HapticFeedback.lightImpact();
  return showGeneralDialog<int>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: 'إغلاق',
    barrierColor: Colors.black.withValues(alpha: context.colors.dark ? 0.48 : 0.25),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, _, _) => _GlassAlert(title: title, message: message, actions: actions, field: field, placeholder: placeholder),
    transitionBuilder: (context, anim, _, child) {
      final curve = CurvedAnimation(parent: anim, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn);
      return FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: ScaleTransition(scale: Tween(begin: 1.12, end: 1.0).animate(curve), child: child),
      );
    },
  );
}

class _GlassAlert extends StatelessWidget {
  const _GlassAlert({required this.title, this.message, required this.actions, this.field, this.placeholder});

  final String title;
  final String? message;
  final List<GlassAction> actions;
  final TextEditingController? field;
  final String? placeholder;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget button(int i) {
      final a = actions[i];
      final main = i == actions.length - 1 && actions.length > 1;
      return Semantics(
        button: true,
        label: a.label,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context).pop(i);
          },
          child: Container(
            height: 48,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: c.ink.withValues(alpha: c.dark ? 0.1 : 0.06),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Text(
              a.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: Fonts.text,
                fontSize: 16,
                fontWeight: main ? FontWeight.w700 : FontWeight.w600,
                color: a.destructive ? c.danger : c.ink,
              ),
            ),
          ),
        ),
      );
    }

    final side = actions.length == 2;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Material(
              type: MaterialType.transparency,
              child: LiquidGlass(
                radius: 32,
                backdrop: true,
                blur: 26,
                opacity: c.dark ? 0.74 : 0.8,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        title,
                        style: TextStyle(fontFamily: Fonts.text, fontSize: 17, fontWeight: FontWeight.w700, color: c.ink),
                      ),
                      if (message != null && message!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          message!,
                          style: TextStyle(fontFamily: Fonts.text, fontSize: 14, color: c.muted, height: 1.4),
                        ),
                      ],
                      if (field != null) ...[
                        const SizedBox(height: 14),
                        TextField(
                          controller: field,
                          autofocus: true,
                          minLines: 1,
                          maxLines: 4,
                          style: TextStyle(fontFamily: Fonts.text, fontSize: 15, color: c.ink),
                          decoration: InputDecoration(
                            hintText: placeholder,
                            isDense: true,
                            filled: true,
                            fillColor: c.surface.withValues(alpha: 0.8),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(color: c.line),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(color: c.line),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(color: c.pitch, width: 1.5),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      if (side)
                        // The way out first: on the right in Arabic, as iOS lays them out.
                        Row(
                          children: [
                            Expanded(child: button(0)),
                            const SizedBox(width: 10),
                            Expanded(child: button(1)),
                          ],
                        )
                      else
                        for (var i = 0; i < actions.length; i++) ...[if (i > 0) const SizedBox(height: 8), button(i)],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks to confirm something in an alert of glass, on both systems. True
/// when the member confirmed.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? body,
  required String confirm,
  String cancel = 'إلغاء',
  bool destructive = false,
}) async {
  final chosen = await showGlassAlert(
    context,
    title: title,
    message: body,
    actions: [
      GlassAction(cancel),
      GlassAction(confirm, destructive: destructive),
    ],
  );
  return chosen == 1;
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
      final chosen = await showGlassAlert(
        context,
        title: title,
        message: message,
        field: controller,
        placeholder: placeholder,
        actions: [
          GlassAction(cancel),
          GlassAction(saveLabel, destructive: destructive),
        ],
      );
      if (chosen != 1) return null;
      var text = controller.text.trim();
      if (text.length > maxLength) text = text.substring(0, maxLength);
      if (text.isNotEmpty || !required) return text;
      if (!context.mounted) return null;
    }
  } finally {
    controller.dispose();
  }
}

/// A list of choices in a glass sheet (attach, a message's menu, a short
/// dropdown): the index chosen, or null. [checked] marks the current one.
Future<int?> showGlassOptions(BuildContext context, {String? title, required List<GlassAction> options, int? checked}) {
  return showGlassSheet<int>(
    context,
    builder: (context) {
      final c = context.colors;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                child: Text(
                  title,
                  style: TextStyle(fontFamily: Fonts.text, fontSize: 18, fontWeight: FontWeight.w700, color: c.ink),
                ),
              ),
            for (var i = 0; i < options.length; i++)
              Semantics(
                button: true,
                selected: i == checked,
                label: options[i].label,
                excludeSemantics: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(context).pop(i);
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(color: i == checked ? c.accent.withValues(alpha: 0.22) : null, borderRadius: BorderRadius.circular(16)),
                    child: Row(
                      children: [
                        if (options[i].icon != null) ...[
                          Icon(options[i].icon, size: 22, color: options[i].destructive ? c.danger : c.accentText),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Text(
                            options[i].label,
                            style: TextStyle(
                              fontFamily: Fonts.text,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: options[i].destructive ? c.danger : c.ink,
                            ),
                          ),
                        ),
                        if (i == checked) Icon(PhBold.check, size: 18, color: c.accentText),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
