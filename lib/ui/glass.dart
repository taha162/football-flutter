import 'dart:io' show Platform;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../core/theme.dart';
import 'icons.dart';
import 'kit.dart';
import 'phone_bars.dart';

/// iPhone and iPad (and the Mac): the places that get Apple's look.
bool isApple(BuildContext context) => switch (Theme.of(context).platform) {
  TargetPlatform.iOS || TargetPlatform.macOS => true,
  _ => false,
};

/// Apple's own Liquid Glass (UIGlassEffect) can be drawn by the phone: an
/// iPhone or iPad on iOS 26 or later. `Version 26.1 (Build 23B85)`.
final bool nativeGlass = () {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS || !Platform.isIOS) return false;
  final major = RegExp(r'\d+').firstMatch(Platform.operatingSystemVersion)?.group(0);
  return (int.tryParse(major ?? '') ?? 0) >= 26;
}();

/// The glass on Android: frosted (blur, tint, rim) with no refraction shader,
/// which costs a frame's budget on most Android phones. The same shapes as the
/// iPhone's. Apple's glass turns light or dark by what is under it; this one
/// can't, so it is the page's own colour nearly whole, and the words on it are
/// read over anything.
const androidGlass = lg.GlassThemeData(
  light: lg.GlassThemeVariant(
    settings: lg.GlassThemeSettings(thickness: 10, blur: 12, glassColor: Color(0xD6F8F8F8)),
    quality: lg.GlassQuality.minimal,
    glowColors: lg.GlassGlowColors.fallback,
  ),
  dark: lg.GlassThemeVariant(
    settings: lg.GlassThemeSettings(thickness: 10, blur: 12, glassColor: Color(0xD6222A25)),
    quality: lg.GlassQuality.minimal,
    glowColors: lg.GlassGlowColors.fallback,
  ),
);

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
    this.native = false,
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

  /// The phone's own Liquid Glass where it has it (iOS 26 on), for what pops
  /// up over the page: sheets, menus. It bends and lights what is behind it
  /// as the system's do; elsewhere the drawn glass.
  final bool native;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final c = context.colors;
    // Apple's rule: glass is for what floats over the content (bars, floating
    // buttons, sheets, alerts); the content itself (cards, rows, buttons in a
    // page) is opaque. Floating glass is the real thing (refraction and rim
    // light, by shader); the rest is a plain surface.
    if (backdrop && native && nativeGlass) {
      return Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: UiKitView(
                key: ValueKey(c.dark),
                viewType: 'malaab/glass',
                hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                creationParams: {'radius': radius, 'dark': c.dark},
                creationParamsCodec: const StandardMessageCodec(),
              ),
            ),
          ),
          radius == null
              ? ClipPath(
                  clipper: const ShapeBorderClipper(shape: StadiumBorder()),
                  child: child,
                )
              : ClipRSuperellipse(borderRadius: BorderRadius.circular(radius!), child: child),
        ],
      );
    }
    if (backdrop) {
      return LayoutBuilder(
        builder: (context, box) {
          final r = radius ?? (box.maxHeight.isFinite ? box.maxHeight / 2 : 28.0);
          final cover = opacity;
          return lg.GlassContainer(
            shape: lg.LiquidRoundedSuperellipse(borderRadius: r),
            color: tint?.withValues(alpha: tintStrength),
            // The page's own colour over most of the glass, a hair inside its
            // rim: what is behind stays a hint, never mixed with the words.
            child: cover == null
                ? child
                : Stack(
                    fit: StackFit.passthrough,
                    children: [
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.all(1),
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: c.bg.withValues(alpha: cover),
                              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(r - 1)),
                            ),
                          ),
                        ),
                      ),
                      child,
                    ],
                  ),
          );
        },
      );
    }
    final ShapeBorder shape = radius == null ? const StadiumBorder() : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius!));
    final Color fill;
    if (tint != null) {
      fill = Color.alphaBlend(tint!.withValues(alpha: tintStrength), onDark ? Colors.black : c.surface);
    } else if (onDark) {
      fill = Colors.white.withValues(alpha: 0.16);
    } else {
      fill = c.surface;
    }
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: radius == null
            ? StadiumBorder(side: tint == null && !onDark ? BorderSide(color: c.line) : BorderSide.none)
            : RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(radius!),
                side: tint == null && !onDark ? BorderSide(color: c.line) : BorderSide.none,
              ),
        color: fill,
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: child,
      ),
    );
  }
}

/// A page's main action, floating over the page's end: a capsule of Liquid
/// Glass (the phone's own on iOS 26 on) 8 around the button, which follows its
/// ends. Nothing is drawn beside it or under it: the page scrolls on behind.
/// For a [Scaffold] whose body goes under it (`extendBody`).
class BottomGlassBar extends StatelessWidget {
  const BottomGlassBar({super.key, required this.child, this.radius = 34, this.padding = const EdgeInsets.all(8)});

  final Widget child;

  /// Half its height, for round ends: 8 more than the button's own.
  final double radius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: LiquidGlass(
        radius: radius,
        backdrop: true,
        native: true,
        opacity: context.colors.dark ? 0.58 : 0.62,
        child: Padding(padding: padding, child: child),
      ),
    ),
  );
}

/// A round glass button with an icon (back, share, close): it swells a
/// little under the finger, as Liquid Glass controls do.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({super.key, required this.icon, required this.label, required this.onTap, this.size = 44, this.onDark = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Apple's own floating glass button (it lenses and swells under the finger).
    return lg.GlassIconButton(
      icon: Icon(icon, color: onDark ? Colors.white : c.ink),
      onPressed: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      size: size,
      iconSize: size * 0.45,
      semanticLabel: label,
    );
  }
}

/// The top of a page under its bar, as iOS 26 has it: no block of glass and
/// no line; what scrolls up melts into the page's own colour, and only the
/// round buttons are glass. Behind the clock and the title it is the page's
/// colour whole, so nothing is read through them; it melts just below.
class TopFade extends StatelessWidget {
  const TopFade({super.key});

  /// Where it starts to melt (from the bar's lower edge) and how far past the bar it goes.
  static const _inside = 14.0, _reach = 18.0;

  @override
  Widget build(BuildContext context) {
    final bg = context.colors.bg;
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          final height = box.maxHeight + _reach;
          final from = ((box.maxHeight - _inside) / height).clamp(0.0, 1.0);
          return Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                bottom: -_reach,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        for (final a in const [1.0, 1.0, 0.86, 0.54, 0.22, 0.06, 0.0]) bg.withValues(alpha: a),
                      ],
                      stops: [
                        0,
                        for (final t in const [0.0, 0.25, 0.45, 0.65, 0.82, 1.0]) from + (1 - from) * t,
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The bar at the top of a list page, as on iOS: invisible over the large
/// title, then the small title once the page scrolls up and melts under it.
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
    // Follows the finger: the fade and the small title come in over the
    // first few points of scrolling, and back out as the page returns to the top.
    final t = (shrinkOffset / _rest).clamp(0.0, 1.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (t > 0) Opacity(opacity: t, child: const TopFade()),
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
      // Above Android's three buttons, where the phone has them on the screen.
      final under = buttonsUnder(context);
      final body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 12),
              width: 40,
              height: 5,
              decoration: ShapeDecoration(
                color: context.colors.faint.withValues(alpha: 0.5),
                shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(3)),
              ),
            ),
          ),
          Flexible(
            // The room kept for the buttons is under the glass: not in it again.
            child: MediaQuery.removePadding(
              context: context,
              removeBottom: under > 0,
              child: Builder(builder: builder),
            ),
          ),
        ],
      );
      return Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, under > 0 ? under + 6 : (MediaQuery.paddingOf(context).bottom > 0 ? 6 : 8)),
        child: LiquidGlass(radius: 34, backdrop: true, native: true, blur: 30, opacity: context.colors.dark ? 0.58 : 0.62, child: body),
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

const _nativeAlert = MethodChannel('malaab/alert');

/// An alert in the middle of the screen: its title, its message, a text field
/// when asked, and its buttons, the first one the way out. On iPhone it is
/// the system's own alert; on Android the same alert drawn as iOS 26 draws
/// it. The index of the button pressed, or null when dismissed.
Future<int?> showGlassAlert(
  BuildContext context, {
  required String title,
  String? message,
  required List<GlassAction> actions,
  TextEditingController? field,
  String? placeholder,
}) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
    try {
      final answer = await _nativeAlert.invokeMapMethod<String, Object?>('show', {
        'title': title,
        'message': message,
        'actions': [
          for (final a in actions) {'label': a.label, 'destructive': a.destructive},
        ],
        if (field != null) 'field': {'text': field.text, 'placeholder': placeholder},
      });
      if (answer != null) {
        if (field != null) field.text = (answer['text'] as String?) ?? field.text;
        return answer['index'] as int?;
      }
    } on MissingPluginException {
      // An older build without the native alert: the drawn one below.
    } on PlatformException {
      // Nothing to show it over: the drawn one below.
    }
    if (!context.mounted) return null;
  }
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
      final curve = CurvedAnimation(parent: anim, curve: Motion.easeOut, reverseCurve: Curves.easeIn);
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
        child: Tap(
          depth: 0.95,
          onTap: () => Navigator.of(context).pop(i),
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
                    decoration: ShapeDecoration(
                      color: i == checked ? c.accent.withValues(alpha: 0.22) : null,
                      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(16)),
                    ),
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
