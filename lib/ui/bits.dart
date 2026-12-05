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

/// Directions to a point in the phone's maps app (the browser as a fallback).
Future<void> openDirections(double lat, double lng) async {
  final web = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng');
  Uri app = web;
  if (!kIsWeb && Platform.isIOS) app = Uri.parse('maps:0,0?daddr=$lat,$lng');
  if (!kIsWeb && Platform.isAndroid) app = Uri.parse('google.navigation:q=$lat,$lng');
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

/// A white card with a hairline border.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.children, this.padding = const EdgeInsets.all(16), this.gap = 10});

  final List<Widget> children;
  final EdgeInsets padding;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
        ],
      ),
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
    final (bg, ink) = switch (tone) {
      ButtonTone.accent => (c.accent, c.accentInk),
      ButtonTone.danger => (c.danger.withValues(alpha: 0.09), c.danger),
      ButtonTone.plain => (c.surface2, c.ink),
    };
    return Tap(
      onTap: busy ? null : onTap,
      depth: 0.95,
      label: label,
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              busy ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: ink)) : Icon(icon, size: 16, color: ink),
              const SizedBox(width: 6),
              Flexible(
                child: T(label, size: 13, weight: FontWeight.w700, color: ink, maxLines: 1),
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
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: c.line),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 20, color: c.accentText),
            const SizedBox(width: 8),
            Flexible(child: T(label, weight: FontWeight.w700, maxLines: 1)),
          ],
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
/// (Liquid Glass on iPhone).
Future<R?> showSheet<R>(BuildContext context, {required String title, required Widget Function(BuildContext) builder}) => showGlassSheet<R>(
  context,
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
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
          const SizedBox(height: 16),
        ],
      ),
    ),
  ),
);

/// Asks for one piece of text (a reason, a note): returns it, or null when closed.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String? hint,
  required String saveLabel,
  int maxLength = 300,
  bool required = false,
}) {
  final controller = TextEditingController();
  return showSheet<String>(
    context,
    title: title,
    builder: (context) {
      final c = context.colors;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: StatefulBuilder(
          builder: (context, set) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hint != null) ...[T(hint, muted: true), const SizedBox(height: 12)],
              TextField(
                controller: controller,
                autofocus: true,
                maxLength: maxLength,
                minLines: 2,
                maxLines: 5,
                onChanged: (_) => set(() {}),
                decoration: InputDecoration(labelText: label),
              ),
              const SizedBox(height: 8),
              PrimaryButton(
                label: saveLabel,
                onPressed: required && controller.text.trim().isEmpty ? null : () => Navigator.of(context).pop(controller.text.trim()),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: T(st('messages.cancel'), color: c.muted),
              ),
            ],
          ),
        ),
      );
    },
  );
}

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
          decoration: BoxDecoration(color: selected ? c.accent.withValues(alpha: 0.15) : Colors.transparent, borderRadius: BorderRadius.circular(16)),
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

/// A round back button of Liquid Glass that reads over a photo or the night board.
class GlassBack extends StatelessWidget {
  const GlassBack({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(4),
    child: GlassIconButton(icon: PhBold.caretRight, label: 'رجوع', onTap: onTap, onDark: true),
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
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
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
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: on ? c.ink : c.surface,
                  borderRadius: BorderRadius.circular(21),
                  border: Border.all(color: on ? c.ink : c.line),
                ),
                child: T(label, weight: FontWeight.w700, color: on ? c.bg : c.ink),
              ),
            ),
          );
        },
      ),
    );
  }
}
