import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../glass.dart';
import '../icons.dart';
import '../kit.dart';
import 'football_painters.dart';

/// A final step that takes a deliberate move: drag the football to the far
/// end of the pill (leftwards in Arabic) to call [onConfirm]. Screen readers
/// get an ordinary button that does the same.
class SwipeToConfirmSlider extends StatefulWidget {
  const SwipeToConfirmSlider({super.key, required this.label, required this.onConfirm, this.busy = false});

  final String label;
  final VoidCallback? onConfirm;
  final bool busy;

  @override
  State<SwipeToConfirmSlider> createState() => _SwipeToConfirmSliderState();
}

class _SwipeToConfirmSliderState extends State<SwipeToConfirmSlider> with TickerProviderStateMixin {
  static const _height = 62.0, _knob = 52.0;
  double _drag = 0;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 320))
    ..addListener(() => setState(() => _drag = _from * (1 - Curves.easeOutCubic.transform(_back.value))));
  double _from = 0;
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _pulse.stop();
    } else if (!_pulse.isAnimating && _pulse.value == 0) {
      // A hint, three times, then still: nothing on the screen moves for ever.
      _pulse.repeat(count: 3);
    }
  }

  @override
  void dispose() {
    _back.dispose();
    _pulse.dispose();
    super.dispose();
  }

  bool get _enabled => widget.onConfirm != null && !widget.busy;

  void _release(double travel) {
    if (_drag >= travel * 0.86 && _enabled) {
      HapticFeedback.heavyImpact();
      setState(() => _drag = travel);
      widget.onConfirm!();
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (mounted) _settle();
      });
      return;
    }
    _settle();
  }

  void _settle() {
    _from = _drag;
    _back.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.label,
      excludeSemantics: true,
      onTap: _enabled ? widget.onConfirm : null,
      child: LayoutBuilder(
        builder: (context, box) {
          final travel = (box.maxWidth - _knob - 10).clamp(0.0, double.infinity);
          final share = travel == 0 ? 0.0 : _drag / travel;
          return Opacity(
            opacity: _enabled || widget.busy ? 1 : 0.5,
            child: _Track(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // The label fades as the ball covers the way.
                  Opacity(
                    opacity: (1 - share * 1.4).clamp(0.0, 1.0),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: _knob + 16),
                      child: widget.busy
                          ? SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: c.onCta))
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: T(widget.label, weight: FontWeight.w800, size: 16, color: c.onCta, maxLines: 1),
                                ),
                                const SizedBox(width: 10),
                                AnimatedBuilder(
                                  animation: _pulse,
                                  builder: (context, _) => Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (var i = 0; i < 3; i++)
                                        Opacity(
                                          opacity: (0.25 + 0.75 * (1 - ((_pulse.value * 3 - i) % 3 / 3))).clamp(0.25, 1.0),
                                          child: Icon(rtl ? PhBold.caretLeft : PhBold.caretRight, size: 15, color: c.onCta),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  PositionedDirectional(
                    start: 5 + _drag,
                    top: 5,
                    child: GestureDetector(
                      onHorizontalDragStart: _enabled ? (_) => _back.stop() : null,
                      onHorizontalDragUpdate: _enabled ? (d) => setState(() => _drag = (_drag + (rtl ? -d.delta.dx : d.delta.dx)).clamp(0.0, travel)) : null,
                      onHorizontalDragEnd: _enabled ? (_) => _release(travel) : null,
                      child: _GlassKnob(
                        size: _knob,
                        child: Transform.rotate(
                          angle: (rtl ? -1 : 1) * share * 6.3,
                          child: const CustomPaint(painter: FootballPainter()),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The pill the ball runs in: tinted Liquid Glass on iPhone, flat elsewhere.
class _Track extends StatelessWidget {
  const _Track({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (useGlass(context)) {
      return SizedBox(
        height: _SwipeToConfirmSliderState._height,
        child: LiquidGlass(radius: null, tint: c.cta, tintStrength: 0.96, child: child),
      );
    }
    return Container(
      height: _SwipeToConfirmSliderState._height,
      decoration: BoxDecoration(color: c.cta, borderRadius: BorderRadius.circular(999)),
      child: child,
    );
  }
}

/// What the finger drags, as Apple's "slide to answer": a drop of clear Liquid
/// Glass (it bends the pill and the words behind it, and catches the light at
/// its rim) with the football inside, no disc of colour behind the ball.
class _GlassKnob extends StatelessWidget {
  const _GlassKnob({required this.size, required this.child});

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return lg.GlassContainer(
      width: size,
      height: size,
      shape: const lg.LiquidOval(),
      // On its own: the pill under it isn't glass that floats over content.
      useOwnLayer: true,
      settings: const lg.LiquidGlassSettings(
        glassColor: Color(0x29FFFFFF),
        thickness: 24,
        blur: 1.5,
        refractiveIndex: 1.28,
        chromaticAberration: 0.02,
        lightIntensity: 0.9,
        saturation: 1.6,
        shadowElevation: 1.4,
      ),
      child: Center(
        child: SizedBox.square(dimension: size * 0.7, child: child),
      ),
    );
  }
}
