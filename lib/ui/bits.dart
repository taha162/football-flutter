import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/texts.dart';
import '../core/theme.dart';
import 'glass.dart';
import 'icons.dart';
import 'kit.dart';
import 'layout.dart';

/// A maps app that can show a place, or the way to it.
class MapApp {
  const MapApp(this.label, this.icon, this.uri);

  final String label;
  final IconData icon;
  final Uri uri;
}

/// The maps apps offered on iPhone for a point: Apple Maps, Google Maps (its
/// app when the phone has it, else its site), and Waze when the phone has
/// it. [directions]: the way there, else the place with its name.
List<MapApp> mapAppsFor(double lat, double lng, {String? name, required bool directions, bool hasGoogle = false, bool hasWaze = false}) {
  final at = '$lat,$lng';
  final label = (name ?? '').trim();
  return [
    MapApp(
      'خرائط Apple',
      PhFill.mapTrifold,
      directions ? Uri.parse('maps://?daddr=$at&dirflg=d') : Uri.parse('maps://?ll=$at&q=${Uri.encodeQueryComponent(label.isEmpty ? at : label)}'),
    ),
    MapApp(
      'خرائط Google',
      PhFill.mapPin,
      hasGoogle
          ? Uri.parse(directions ? 'comgooglemaps://?daddr=$at&directionsmode=driving' : 'comgooglemaps://?q=$at&center=$at&zoom=16')
          : Uri.parse(directions ? 'https://www.google.com/maps/dir/?api=1&destination=$at' : 'https://www.google.com/maps/search/?api=1&query=$at'),
    ),
    if (hasWaze) MapApp('Waze', PhFill.navigationArrow, Uri.parse(directions ? 'waze://?ll=$at&navigate=yes' : 'waze://?ll=$at')),
  ];
}

/// Directions to a point: on iPhone the member picks the maps app (Apple
/// Maps, Google Maps, Waze); on Android the phone's maps app (the browser as
/// a fallback).
Future<void> openDirections(BuildContext context, double lat, double lng) => _openMap(context, lat, lng, directions: true);

/// A place with a pin and its name: on iPhone in the maps app the member
/// picks; on Android in the phone's maps app; Google Maps on the web.
Future<void> openInMaps(BuildContext context, double lat, double lng, {String? name}) => _openMap(context, lat, lng, name: name, directions: false);

Future<void> _openMap(BuildContext context, double lat, double lng, {String? name, required bool directions}) async {
  final web = Uri.parse(
    directions ? 'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng' : 'https://www.google.com/maps/search/?api=1&query=$lat,$lng',
  );
  if (!kIsWeb && Platform.isIOS) {
    // Which of the maps apps the phone has (Info.plist lists their schemes).
    final [hasGoogle, hasWaze] = await Future.wait([
      for (final s in ['comgooglemaps://', 'waze://']) canLaunchUrl(Uri.parse(s)).catchError((_) => false),
    ]);
    if (!context.mounted) return;
    final apps = mapAppsFor(lat, lng, name: name, directions: directions, hasGoogle: hasGoogle, hasWaze: hasWaze);
    final pick = await showSheet<MapApp>(
      context,
      title: directions ? 'الطريق إلى المكان' : 'افتح الموقع في',
      builder: (sheet) => Column(
        children: [for (final a in apps) SheetOption(icon: a.icon, label: a.label, onTap: () => Navigator.pop(sheet, a))],
      ),
    );
    if (pick == null) return;
    try {
      if (await launchUrl(pick.uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    await launchUrl(web, mode: LaunchMode.externalApplication);
    return;
  }
  final label = Uri.encodeComponent(name ?? '');
  Uri app = web;
  if (!kIsWeb && Platform.isAndroid) {
    app = directions ? Uri.parse('google.navigation:q=$lat,$lng') : Uri.parse('geo:$lat,$lng?q=$lat,$lng${label.isEmpty ? '' : '($label)'}');
  }
  try {
    if (await launchUrl(app, mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  await launchUrl(web, mode: LaunchMode.externalApplication);
}

/// A titled part of a page.
class Section extends StatelessWidget {
  const Section({super.key, required this.title, required this.children, this.index = 0});

  final String title;
  final List<Widget> children;
  final int index;

  @override
  Widget build(BuildContext context) => Rise(
    index: index,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: T(title, size: 19, weight: FontWeight.w700)),
        for (final c in children) ...[const SizedBox(height: 10), c],
      ],
    ),
  );
}

/// A card: a flat fill, no border and no shadow.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.children, this.padding = const EdgeInsets.all(16), this.gap = 10});

  final List<Widget> children;
  final EdgeInsets padding;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
      ],
    );
    return Container(
      padding: padding,
      decoration: ShapeDecoration(
        color: c.surface,
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(22)),
      ),
      child: column,
    );
  }
}

/// A small rounded label; tinted when [tone] is given.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.tone, this.onDark = false});

  final String text;
  final Color? tone;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bg = tone != null ? tone!.withValues(alpha: 0.15) : (onDark ? Colors.white.withValues(alpha: 0.1) : c.surface3);
    final fg = tone ?? (onDark ? Colors.white : c.muted);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: T(text, size: 12, weight: FontWeight.w700, color: fg),
    );
  }
}

enum ButtonTone { plain, accent, danger }

/// A rounded button with an icon, for actions inside a page.
class SmallButton extends StatelessWidget {
  const SmallButton({super.key, required this.icon, required this.label, required this.onTap, this.tone = ButtonTone.plain, this.busy = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final ButtonTone tone;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = onTap != null && !busy;
    final (tint, ink) = switch (tone) {
      ButtonTone.accent => (c.accent, c.accentInk),
      ButtonTone.danger => (c.danger, c.danger),
      ButtonTone.plain => (null, c.ink),
    };
    final fg = enabled || busy ? ink : c.faint;
    return Tap(
      onTap: enabled ? onTap : null,
      depth: 0.95,
      label: label,
      child: LiquidGlass(
        radius: null,
        tint: enabled ? tint : null,
        tintStrength: tone == ButtonTone.accent ? 0.85 : 0.14,
        interactive: enabled,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              busy ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: ink)) : Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Whole(T(label, size: 13, weight: FontWeight.w700, color: fg, maxLines: 1)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A full-width outlined button.
class WideButton extends StatelessWidget {
  const WideButton({super.key, required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      onTap: onTap,
      label: label,
      child: LiquidGlass(
        radius: null,
        interactive: true,
        child: Container(
          height: 52,
          // Clear of the capsule's round ends, however long the label.
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: c.accentText),
              const SizedBox(width: 8),
              Flexible(child: Whole(T(label, weight: FontWeight.w700, maxLines: 1))),
            ],
          ),
        ),
      ),
    );
  }
}

/// A bullet line of fine print.
class Bullet extends StatelessWidget {
  const Bullet(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 5,
          height: 5,
          margin: const EdgeInsets.only(top: 10),
          decoration: BoxDecoration(color: c.faint, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(child: T(text, muted: true, size: 14)),
      ],
    );
  }
}

/// A sheet from the bottom of the screen with a title and its content
/// (Liquid Glass on iPhone). [footer] stays in sight under a long list, which
/// then leaves a part of the page above it; the keyboard takes its place.
Future<R?> showSheet<R>(BuildContext context, {required String title, required Widget Function(BuildContext) builder, Widget Function(BuildContext)? footer}) =>
    showGlassSheet<R>(
      context,
      builder: (context) {
        final keyboard = MediaQuery.viewInsetsOf(context).bottom;
        final last = footer != null && keyboard == 0 ? footer(context) : null;
        return Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: last == null ? double.infinity : MediaQuery.sizeOf(context).height * 0.82),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                          child: T(title, size: 18, weight: FontWeight.w700),
                        ),
                        builder(context),
                        SizedBox(height: footer == null ? 16 : 8),
                      ],
                    ),
                  ),
                ),
                if (last != null) ...[Divider(height: 1, thickness: 0.5, color: context.colors.line), last],
              ],
            ),
          ),
        );
      },
    );

/// Asks for one piece of text (a reason, a note) in an alert of Liquid
/// Glass: returns it, or null when cancelled.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String? hint,
  required String saveLabel,
  int maxLength = 300,
  bool required = false,
}) => askInAlert(
  context,
  title: title,
  message: hint,
  placeholder: label,
  saveLabel: saveLabel,
  cancel: st('messages.cancel'),
  maxLength: maxLength,
  required: required,
);

/// A row in a picking sheet.
class SheetOption extends StatelessWidget {
  const SheetOption({super.key, required this.icon, required this.label, required this.onTap, this.selected = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Tap(
        onTap: onTap,
        label: label,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: ShapeDecoration(
            color: selected ? c.accent.withValues(alpha: 0.15) : Colors.transparent,
            shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(16)),
          ),
          child: Row(
            children: [
              Icon(icon, size: 22, color: c.accentText),
              const SizedBox(width: 12),
              Expanded(child: T(label, size: 16, weight: FontWeight.w600)),
              Icon(PhRegular.caretLeft, size: 16, color: c.faint),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round back button of Liquid Glass that reads over a photo or the night
/// board. Its bar gives it [width] (leadingWidth), so it sits [inset] from
/// the screen's edge, as the buttons at the bar's other end do.
class GlassBack extends StatelessWidget {
  const GlassBack({super.key, required this.onTap, this.onDark = true});

  final VoidCallback onTap;

  /// Over a photo or the dark board (a white arrow), or over the page (dark).
  final bool onDark;

  /// The space from the screen's edge to the bar's round buttons, both ends.
  static const inset = 16.0;

  /// The round buttons' size in a bar.
  static const size = 44.0;
  static const width = inset + size;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerEnd,
    child: GlassIconButton(icon: PhBold.caretRight, label: 'رجوع', size: size, onTap: onTap, onDark: onDark),
  );
}

/// A page's sections (or a list's filters): pills that scroll sideways on
/// a small phone; the chosen one dark.
class PillTabs<V> extends StatelessWidget {
  const PillTabs({super.key, required this.tabs, required this.value, required this.onChanged});

  final List<(V, String)> tabs;
  final V value;
  final ValueChanged<V> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(vertical: 1),
        itemCount: tabs.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final (key, label) = tabs[i];
          final on = key == value;
          return Semantics(
            selected: on,
            button: true,
            child: Tap(
              onTap: () {
                HapticFeedback.selectionClick();
                onChanged(key);
              },
              child: LiquidGlass(
                radius: null,
                tint: on ? c.ink : null,
                tintStrength: 0.9,
                interactive: true,
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: T(label, weight: FontWeight.w700, color: on ? c.bg : c.ink),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A fact: its name and, beside it, its value, several of them lined up; on a
/// narrow phone or with large text, the value goes under the name.
class Fact extends StatelessWidget {
  const Fact({super.key, required this.label, required this.value});

  final String label, value;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = textScaleOf(context);
      final name = T(label, muted: true);
      final text = T(value, weight: FontWeight.w600);
      return box.maxWidth < 250 * scale
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, text])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 120 * scale, child: name),
                Expanded(child: text),
              ],
            );
    },
  );
}
