import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../glass.dart';
import '../icons.dart';
import '../kit.dart';

/// The main call to action: a full pill (deep stadium green in light mode,
/// lime in dark) with a round badge at its end holding an arrow that points
/// the way the page reads. It sinks a little under the finger.
class StadiumPillButton extends StatefulWidget {
  const StadiumPillButton({super.key, required this.label, required this.onPressed, this.busy = false, this.icon});

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  /// In the badge instead of the arrow.
  final IconData? icon;

  @override
  State<StadiumPillButton> createState() => _StadiumPillButtonState();
}

class _StadiumPillButtonState extends State<StadiumPillButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final enabled = widget.onPressed != null && !widget.busy;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                widget.onPressed!();
              }
            : null,
        child: AnimatedScale(
          scale: _down ? 0.97 : 1,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: enabled || widget.busy ? 1 : 0.45,
            duration: const Duration(milliseconds: 200),
            child: _shape(
              context,
              Row(
                children: [
                  Expanded(
                    child: widget.busy
                        ? Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: c.onCta)),
                          )
                        : T(widget.label, weight: FontWeight.w800, size: 16, color: c.onCta, maxLines: 1),
                  ),
                  ctaBadge(context, Icon(widget.icon ?? (rtl ? PhBold.arrowLeft : PhBold.arrowRight), size: 20, color: c.onCtaBadge)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The pill: on iPhone a piece of tinted Liquid Glass (a sheen and a lit
  /// rim over the colour), elsewhere the flat colour.
  Widget _shape(BuildContext context, Widget child) {
    final c = context.colors;
    final inner = Padding(padding: const EdgeInsetsDirectional.only(start: 24, end: 6), child: child);
    final shadow = BoxShadow(
      color: (c.dark ? c.accent : c.stadium).withValues(alpha: c.dark ? 0.16 : 0.18),
      blurRadius: 18,
      offset: const Offset(0, 6),
      spreadRadius: -10,
    );
    if (useGlass(context)) {
      return DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), boxShadow: [shadow]),
        child: SizedBox(
          height: 58,
          child: LiquidGlass(radius: null, tint: c.cta, tintStrength: 0.96, shadow: false, child: inner),
        ),
      );
    }
    return Container(
      height: 58,
      decoration: BoxDecoration(color: c.cta, borderRadius: BorderRadius.circular(999), boxShadow: [shadow]),
      child: inner,
    );
  }
}

/// The round badge at the end of a main button: a lime (or stadium) drop,
/// of glass on iPhone.
Widget ctaBadge(BuildContext context, Widget child, {double size = 46}) {
  final c = context.colors;
  return SizedBox.square(
    dimension: size,
    child: useGlass(context)
        ? LiquidGlass(
            radius: null,
            tint: c.ctaBadge,
            tintStrength: 0.96,
            shadow: false,
            child: Center(child: child),
          )
        : DecoratedBox(
            decoration: BoxDecoration(color: c.ctaBadge, shape: BoxShape.circle),
            child: Center(child: child),
          ),
  );
}
