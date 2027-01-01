import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'glass.dart';
import 'icons.dart';
import 'kit.dart';

OverlayEntry? _shown;
Timer? _hide;

/// A short message in a capsule of Liquid Glass that drops in from the top
/// of the screen and goes by itself (iOS's banner, on both systems), over
/// any page or sheet. A tap puts it away sooner.
void showToast(BuildContext context, String text, {Tone tone = Tone.info, Duration duration = const Duration(milliseconds: 2600)}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _hide?.cancel();
  _shown?.remove();
  final key = GlobalKey<_ToastState>();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Toast(
      key: key,
      text: text,
      tone: tone,
      onGone: () {
        // A newer one already took it away as it was leaving.
        if (_shown != entry) return;
        _shown = null;
        entry.remove();
      },
    ),
  );
  _shown = entry;
  overlay.insert(entry);
  if (tone == Tone.danger) {
    HapticFeedback.heavyImpact();
  } else {
    HapticFeedback.lightImpact();
  }
  _hide = Timer(duration, () => key.currentState?.leave());
}

class _Toast extends StatefulWidget {
  const _Toast({super.key, required this.text, required this.tone, required this.onGone});

  final String text;
  final Tone tone;
  final VoidCallback onGone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    reverseDuration: const Duration(milliseconds: 240),
  )..forward();

  void leave() {
    if (!mounted) return;
    _c.reverse().whenComplete(widget.onGone);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final (icon, color) = switch (widget.tone) {
      Tone.danger => (PhFill.warning, c.danger),
      Tone.success => (PhFill.sealCheck, c.success),
      Tone.info => (PhFill.info, c.info),
    };
    final reduce = MediaQuery.of(context).disableAnimations;
    final curve = CurvedAnimation(parent: _c, curve: reduce ? Curves.linear : Motion.easeOut, reverseCurve: Curves.easeIn);
    return Positioned(
      top: top + 8,
      left: 16,
      right: 16,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          // Slides down from above the screen (glass can't be faded in).
          child: SlideTransition(
            position: Tween(begin: const Offset(0, -2.2), end: Offset.zero).animate(curve),
            child: Semantics(
              liveRegion: true,
              child: Tap(
                onTap: leave,
                child: LiquidGlass(
                  radius: 26,
                  backdrop: true,
                  opacity: 0.8,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                    child: Row(
                      children: [
                        Icon(icon, size: 20, color: color),
                        const SizedBox(width: 10),
                        Expanded(child: T(widget.text, weight: FontWeight.w600, maxLines: 3)),
                      ],
                    ),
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
