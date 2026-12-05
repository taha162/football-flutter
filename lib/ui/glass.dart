import 'dart:ui';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoDialogAction;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// iPhone and iPad (and the Mac): the places that get Apple's look.
bool isApple(BuildContext context) => switch (Theme.of(context).platform) {
  TargetPlatform.iOS || TargetPlatform.macOS => true,
  _ => false,
};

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

/// The filter behind a piece of glass: the full Liquid Glass on Apple
/// devices (blur and vivid colour), a plain frost elsewhere (lighter on
/// slower phones).
ImageFilter glassFilter({required bool apple, double blur = 18}) => apple
    ? ImageFilter.compose(
        outer: ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.mirror),
        inner: ColorFilter.matrix(saturation(1.8)),
      )
    : ImageFilter.blur(sigmaX: blur * 0.8, sigmaY: blur * 0.8, tileMode: TileMode.mirror);

/// A surface of Liquid Glass: what is behind it shows through blurred and
/// brighter, a thin rim catches the light at its edges, and a soft sheen
/// sits on its upper half. [radius] null makes a circle.
///
/// Several glass pieces on one screen share one pass when they sit under a
/// [BackdropGroup] (the tab bar and the pages do).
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
  });

  final Widget child;

  /// Corner radius; null for a circle.
  final double? radius;

  /// A colour mixed into the glass (the lime for a chosen thing).
  final Color? tint;

  /// How much of the surface colour covers the glass (0 clear, 1 solid).
  final double? opacity;
  final double blur;
  final bool shadow;

  /// Glass laid over a photo or the night board: always the dark kind.
  final bool onDark;

  /// The light-catching edge; off for glass that spans the screen (a top bar).
  final bool rim;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final apple = isApple(context);
    final dark = onDark || c.dark;
    final shape = radius == null ? const CircleBorder() : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius!));
    final base = onDark ? Colors.black : (dark ? const Color(0xFF141B16) : Colors.white);
    // Android draws a little more of the surface: easier to read, and its
    // blur is lighter.
    final cover = opacity ?? (onDark ? 0.28 : (apple ? (dark ? 0.46 : 0.52) : (dark ? 0.78 : 0.82)));
    final filter = glassFilter(apple: apple, blur: blur);
    final grouped = BackdropGroup.of(context) != null;

    Widget glass = DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        color: Color.alphaBlend((tint ?? Colors.transparent).withValues(alpha: tint == null ? 0 : 0.22), base.withValues(alpha: cover)),
      ),
      child: DecoratedBox(
        // The sheen: light falling on the upper half.
        decoration: ShapeDecoration(
          shape: shape,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.55],
            colors: [
              Colors.white.withValues(alpha: dark ? 0.09 : 0.32),
              Colors.white.withValues(alpha: 0),
            ],
          ),
        ),
        child: rim
            ? CustomPaint(
                foregroundPainter: _Rim(shape: shape, dark: dark, apple: apple),
                child: child,
              )
            : child,
      ),
    );
    glass = grouped ? BackdropFilter.grouped(filter: filter, child: glass) : BackdropFilter(filter: filter, child: glass);
    glass = ClipPath(
      clipper: ShapeBorderClipper(shape: shape),
      child: glass,
    );
    // Over a photo the glass needs no shadow; elsewhere a soft, wide one lifts it.
    if (!shadow || onDark) return glass;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.07),
            blurRadius: 30,
            spreadRadius: -6,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: glass,
    );
  }
}

/// The rim: bright where the light comes in (top and the leading corner),
/// faint along the sides, catching again at the bottom, as glass bends light.
class _Rim extends CustomPainter {
  _Rim({required this.shape, required this.dark, required this.apple});

  final ShapeBorder shape;
  final bool dark, apple;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path = shape.getInnerPath(rect.deflate(0.5));
    final strong = dark ? 0.32 : 0.85;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = apple ? 1.1 : 0.8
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
      ).createShader(rect);
    canvas.drawPath(path, paint);
    if (!dark) {
      // A hairline outside the rim so white glass still has an edge on white.
      canvas.drawPath(
        shape.getOuterPath(rect),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = Colors.black.withValues(alpha: 0.07),
      );
    }
  }

  @override
  bool shouldRepaint(_Rim old) => old.dark != dark || old.apple != apple || old.shape != shape;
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
              opacity: isApple(context) ? null : 0.9,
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

/// A sheet from the bottom of the screen: Liquid Glass on Apple devices,
/// the app's surface elsewhere.
Future<R?> showGlassSheet<R>(BuildContext context, {required Widget Function(BuildContext) builder, bool scrollControlled = true}) {
  final apple = isApple(context);
  final c = context.colors;
  return showModalBottomSheet<R>(
    context: context,
    isScrollControlled: scrollControlled,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: apple ? Colors.transparent : c.surface,
    elevation: 0,
    barrierColor: Colors.black.withValues(alpha: apple ? 0.25 : 0.4),
    shape: const RoundedSuperellipseBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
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
      if (!apple) return body;
      // On iPhone the sheet floats a little above the edges, as iOS 26's do.
      return Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, MediaQuery.paddingOf(context).bottom > 0 ? 6 : 8),
        child: LiquidGlass(radius: 34, opacity: context.colors.dark ? 0.62 : 0.7, blur: 30, child: body),
      );
    },
  );
}

/// Asks to confirm something: Apple's alert on iPhone, Material's elsewhere.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? body,
  required String confirm,
  String cancel = 'إلغاء',
  bool destructive = false,
}) async {
  final c = context.colors;
  TextStyle style(Color color, [FontWeight w = FontWeight.w600]) => TextStyle(fontFamily: Fonts.text, color: color, fontWeight: w, fontSize: 16);
  final apple = isApple(context);
  final ok = await showAdaptiveDialog<bool>(
    context: context,
    builder: (context) => AlertDialog.adaptive(
      title: Text(title, style: style(c.ink, FontWeight.w700).copyWith(fontSize: 17)),
      content: body == null ? null : Text(body, style: style(c.muted, FontWeight.w400).copyWith(fontSize: 14)),
      actions: [
        _DialogAction(
          apple: apple,
          onPressed: () => Navigator.pop(context, false),
          child: Text(cancel, style: style(apple ? c.info : c.ink)),
        ),
        _DialogAction(
          apple: apple,
          main: true,
          destructive: destructive,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirm, style: style(destructive ? c.danger : (apple ? c.info : c.pitch), FontWeight.w700)),
        ),
      ],
    ),
  );
  return ok == true;
}

class _DialogAction extends StatelessWidget {
  const _DialogAction({required this.apple, required this.onPressed, required this.child, this.main = false, this.destructive = false});

  final bool apple, main, destructive;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => apple
      ? CupertinoDialogAction(onPressed: onPressed, isDefaultAction: main, isDestructiveAction: destructive, child: child)
      : TextButton(onPressed: onPressed, child: child);
}
