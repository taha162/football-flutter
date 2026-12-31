import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/phone_font.dart';
import '../core/text_direction.dart';
import '../core/theme.dart';
import 'emoji.dart';
import 'glass.dart';
import 'layout.dart';

/// Text in the app's font, with the weights the site uses.
class T extends StatelessWidget {
  const T(this.text, {super.key, this.size = 15, this.weight = FontWeight.w400, this.color, this.muted = false, this.maxLines, this.align, this.height});

  final String text;
  final double size;
  final FontWeight weight;
  final Color? color;
  final bool muted;
  final int? maxLines;
  final TextAlign? align;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // A name or an address in Latin letters runs left to right (its … at its
    // right end), still on the side the page starts at.
    final ltr = leftToRight(text);
    final style = TextStyle(
      fontFamily: Fonts.text,
      fontSize: size,
      fontWeight: weight,
      color: color ?? (muted ? c.muted : c.ink),
      height: height,
      letterSpacing: phoneSpacing(text, size),
    );
    final direction = ltr ? TextDirection.ltr : null;
    final side = align ?? (ltr && Directionality.of(context) == TextDirection.rtl ? TextAlign.right : null);
    final overflow = maxLines == null ? null : TextOverflow.ellipsis;
    // With no limit to its width (in a row), Flutter measures a text that
    // starts at the right, then lays it out again at exactly that width: on
    // iPhone a rounding difference drops the last word to a line nobody sees.
    // Any limit, however far, and it is laid out once.
    return LimitedBox(
      maxWidth: 10000,
      // Al-Malab's own emoji show wherever a message does.
      child: mayHaveOwnEmoji(text)
          ? Text.rich(
              TextSpan(children: emojiSpans(text, size: size, larger: 1)),
              maxLines: maxLines,
              overflow: overflow,
              textDirection: direction,
              textAlign: side,
              style: style,
            )
          : Text(text, maxLines: maxLines, overflow: overflow, textDirection: direction, textAlign: side, style: style),
    );
  }
}

/// How wide [text] is on one line, as [T] writes it (or in another [family]).
double lineWidth(BuildContext context, String text, {double size = 15, FontWeight weight = FontWeight.w400, String? family}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(
        TextStyle(fontFamily: family ?? Fonts.text, fontSize: size, fontWeight: weight, letterSpacing: family == null ? phoneSpacing(text, size) : null),
      ),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Something to press, as a system button is: under the finger it dims and
/// sinks a little, it stays so while the finger is held (and goes back if the
/// finger slides away or the page scrolls), and a quick tap still shows
/// clearly before it springs back.
class Tap extends StatefulWidget {
  const Tap({super.key, required this.child, this.onTap, this.depth = 0.96, this.label, this.haptic = false});

  final Widget child;
  final VoidCallback? onTap;
  final double depth;
  final String? label;
  final bool haptic;

  @override
  State<Tap> createState() => _TapState();
}

class _TapState extends State<Tap> {
  bool _down = false;
  Timer? _hide;
  DateTime? _since;

  /// A quick tap still shows its press this long.
  static const _least = Duration(milliseconds: 130);

  // The tap recognizer says "down" once the finger is plainly pressing (not
  // scrolling the page): a moment after it lands, or as it lifts.
  void _press() {
    _hide?.cancel();
    _set(true);
  }

  void _release() {
    final shown = _since == null ? Duration.zero : DateTime.now().difference(_since!);
    _hide?.cancel();
    if (shown >= _least || !_down) {
      _set(false);
    } else {
      _hide = Timer(_least - shown, () => _set(false));
    }
  }

  void _set(bool v) {
    if (!mounted || _down == v) return;
    if (v) _since = DateTime.now();
    setState(() => _down = v);
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final down = _down && widget.onTap != null;
    return Semantics(
      button: widget.onTap != null,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => _press(),
        onTapUp: (_) => _release(),
        onTapCancel: _release,
        onTap: widget.onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                if (widget.haptic) HapticFeedback.lightImpact();
                widget.onTap!();
              },
        child: AnimatedOpacity(
          opacity: down ? 0.62 : 1,
          duration: Duration(milliseconds: down ? 60 : 220),
          curve: Motion.easeOut,
          child: AnimatedScale(
            scale: down && !reduce ? widget.depth : 1,
            duration: Duration(milliseconds: down ? 90 : 220),
            curve: Motion.easeOut,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// A face: the picture, or the name's first letter on a colour of its own.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.url, this.size = 40});

  final String name;
  final String? url;
  final double size;

  static const _tints = [Color(0xFF2F8A4C), Color(0xFF3A7D14), Color(0xFF1D5E32), Color(0xFF6B8E23), Color(0xFF256D7B), Color(0xFF8A5A2B)];

  @override
  Widget build(BuildContext context) {
    final letter = name.trim().isEmpty ? '?' : name.trim().characters.first;
    final tint = _tints[name.hashCode.abs() % _tints.length];
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: tint,
      child: Text(
        letter,
        style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w700, color: Colors.white, fontSize: size * 0.42, height: 1.1),
      ),
    );
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: url == null
            ? fallback
            : CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                memCacheWidth: (size * 3).round(),
                placeholder: (_, _) => fallback,
                errorWidget: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

enum Tone { danger, info, success }

/// A message across the screen's width: an error, or something to know.
class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.tone = Tone.danger});

  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = switch (tone) {
      Tone.danger => c.danger,
      Tone.success => c.success,
      Tone.info => c.accentText,
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: ShapeDecoration(
          color: color.withValues(alpha: 0.1),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: color.withValues(alpha: 0.35)),
          ),
        ),
        child: T(text, color: color, weight: FontWeight.w600, size: 14),
      ),
    );
  }
}

/// The main action: a lime pill, a spinner while it works.
/// A load that failed: says so (never pretends the list is empty) and offers a retry.
class LoadFailed extends StatelessWidget {
  const LoadFailed({super.key, required this.onRetry, this.message = 'تعذّر التحميل. تحقّق من الاتصال وأعد المحاولة.'});

  final VoidCallback onRetry;
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Notice(message),
        Align(
          child: TextButton(
            onPressed: onRetry,
            child: T('أعد المحاولة', color: c.accentText, weight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, this.onPressed, this.busy = false});

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = onPressed != null && !busy;
    // A prominent button of glass: lime, nearly solid; grey while it can't
    // be pressed (dimmed by colour: glass can't sit in an Opacity).
    return Tap(
      onTap: enabled ? onPressed : null,
      haptic: true,
      label: label,
      child: LiquidGlass(
        radius: null,
        // Can't be pressed yet: a quiet grey with its label still readable.
        tint: enabled || busy ? c.accent : c.surface3,
        tintStrength: enabled || busy ? 0.92 : 1,
        interactive: enabled,
        child: Container(
          height: 54,
          alignment: Alignment.center,
          // Clear of the capsule's round ends.
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: busy
              ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: c.accentInk))
              : Whole(T(label, weight: FontWeight.w700, size: 16, color: enabled ? c.accentInk : c.muted, maxLines: 1)),
        ),
      ),
    );
  }
}

/// A grey shape that breathes while the real thing loads.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.height = 20, this.width, this.radius = 12});

  final double height;
  final double? width;
  final double radius;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: _sweep)..repeat();

  static const _sweep = Duration(milliseconds: 1400);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final base = c.surface3;
    final light = c.dark ? Color.lerp(c.surface3, Colors.white, 0.08)! : Color.lerp(c.surface3, Colors.white, 0.75)!;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final shape = RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(widget.radius));
    if (reduce) {
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: ShapeDecoration(color: base, shape: shape),
      );
    }
    // A band of light sweeps across every placeholder at once, as Facebook's
    // feed loads (all of them on one clock, so the band crosses the screen).
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = (DateTime.now().millisecondsSinceEpoch % _sweep.inMilliseconds) / _sweep.inMilliseconds;
        final x = -1.6 + t * 3.2;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: ShapeDecoration(
            shape: shape,
            gradient: LinearGradient(begin: Alignment(x - 0.6, -0.3), end: Alignment(x + 0.6, 0.3), colors: [base, light, base], stops: const [0.1, 0.5, 0.9]),
          ),
        );
      },
    );
  }
}

/// Rises into place the first time it shows, a little after the one before it.
class Rise extends StatefulWidget {
  const Rise({super.key, required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  State<Rise> createState() => _RiseState();
}

class _RiseState extends State<Rise> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  Timer? _start;

  @override
  void initState() {
    super.initState();
    final delay = 40 * widget.index.clamp(0, 8);
    if (delay == 0) {
      _c.forward();
    } else {
      // Cancelled when the item leaves the screen first (a fast scroll).
      _start = Timer(Duration(milliseconds: delay), _c.forward);
    }
  }

  @override
  void dispose() {
    _start?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    // Slides and settles, without fading: Liquid Glass in the item reads
    // the screen behind it and can't be drawn through a fade.
    final curve = CurvedAnimation(parent: _c, curve: Curves.easeOutBack);
    return SlideTransition(
      position: Tween(begin: const Offset(0, 0.08), end: Offset.zero).animate(curve),
      child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(curve), child: widget.child),
    );
  }
}

/// Nothing here yet: an icon, a line, and what to do.
///
/// As a page (or the rest of one) it sits in the middle of the room between
/// the bars, on any screen, and scrolls when the room is short (a small phone
/// with the keyboard up, large text). In a list it is as tall as its words,
/// in the middle of the width; see [SliverEmptyState] for the rest of a list.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.body, this.action});

  final IconData icon;
  final String title;
  final String? body;

  /// What to do about it: a button under the words.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final words = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: ShapeDecoration(
                  color: c.accent.withValues(alpha: 0.2),
                  shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(24)),
                ),
                child: Icon(icon, size: 36, color: c.accentText),
              ),
              const SizedBox(height: 14),
              T(title, size: 18, weight: FontWeight.w700, align: TextAlign.center),
              if (body != null) ...[const SizedBox(height: 6), T(body!, muted: true, align: TextAlign.center)],
              if (action != null) ...[const SizedBox(height: 18), action!],
            ],
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (!box.hasBoundedHeight) return words;
        final bars = MediaQuery.paddingOf(context);
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Padding(
              padding: EdgeInsets.only(top: bars.top, bottom: bars.bottom),
              child: words,
            ),
          ),
        );
      },
    );
  }
}

/// An [EmptyState] in a page that scrolls: in the middle of the room left
/// under what is above it.
class SliverEmptyState extends StatelessWidget {
  const SliverEmptyState({super.key, required this.icon, required this.title, this.body, this.action});

  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, box) {
      final left = box.viewportMainAxisExtent - box.precedingScrollExtent - MediaQuery.paddingOf(context).bottom;
      return SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(0, left)),
          child: EmptyState(icon: icon, title: title, body: body, action: action),
        ),
      );
    },
  );
}
