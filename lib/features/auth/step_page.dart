// One step of creating an account: a back button, «الخطوة ٢ من ٤» with its
// progress bars, the step's picture floating gently, a large question, a line
// under it, the fields, and one button at the bottom that stays above the
// keyboard. Sign-up and the code that confirms it both use it.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

class StepPage extends StatelessWidget {
  const StepPage({
    super.key,
    required this.step,
    required this.total,
    required this.art,
    required this.title,
    required this.subtitle,
    required this.children,
    required this.action,
    this.onAction,
    this.busy = false,
    this.onBack,
    this.footer,
    this.forward = true,
  });

  final int step;
  final int total;
  final String art;
  final String title;
  final String subtitle;
  final List<Widget> children;
  final String action;
  final VoidCallback? onAction;
  final bool busy;
  final VoidCallback? onBack;
  final Widget? footer;

  /// Which way the last step went: the page slides in from that side.
  final bool forward;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pad = MediaQuery.paddingOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: c.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: c.bg,
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: LayoutBuilder(
            builder: (context, box) => Column(
              children: [
                // A phone on its side with its keyboard up has room for the
                // field and the button alone.
                if (box.maxHeight >= 260) ...[
                  SizedBox(height: pad.top + 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        _RoundButton(icon: PhBold.caretRight, label: 'رجوع', onTap: onBack ?? () => context.canPop() ? context.pop() : context.go('/welcome')),
                        const SizedBox(width: 12),
                        const Expanded(child: T('إنشاء حساب', size: 17, weight: FontWeight.w700, maxLines: 1)),
                        const SizedBox(width: 8),
                        Flexible(child: T('الخطوة ${step + 1} من $total', size: 13, muted: true, weight: FontWeight.w600, maxLines: 1)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: StepBars(total: total, at: step),
                  ),
                ],
                Expanded(
                  child: SingleChildScrollView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 460),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, a) {
                        final incoming = child.key == ValueKey(step);
                        final dx = (forward == incoming ? -1 : 1) * .18;
                        return FadeTransition(
                          opacity: a,
                          child: SlideTransition(
                            position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(a),
                            child: child,
                          ),
                        );
                      },
                      layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                      child: Column(
                        key: ValueKey(step),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FloatingArt(asset: art, height: math.min(190, MediaQuery.sizeOf(context).height * 0.3)),
                          const SizedBox(height: 10),
                          T(title, size: 27, weight: FontWeight.w800),
                          const SizedBox(height: 6),
                          T(subtitle, muted: true, size: 15),
                          const SizedBox(height: 22),
                          ...children,
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, math.max(pad.bottom, MediaQuery.viewInsetsOf(context).bottom > 0 ? 12 : 0) + 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkButton(label: action, onTap: onAction, busy: busy),
                      if (box.maxHeight >= 260) ?footer,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The steps as bars: the ones done and the current one filled.
class StepBars extends StatelessWidget {
  const StepBars({super.key, required this.total, required this.at});

  final int total;
  final int at;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: Container(
                height: 5,
                color: c.surface3,
                alignment: AlignmentDirectional.centerStart,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: i <= at ? 1 : 0),
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, _) => FractionallySizedBox(
                    widthFactor: v,
                    child: Container(color: i == at ? c.accentText : c.pitch),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A picture that drifts up and down a little, as if floating.
class FloatingArt extends StatefulWidget {
  const FloatingArt({super.key, required this.asset, required this.height});

  final String asset;
  final double height;

  @override
  State<FloatingArt> createState() => _FloatingArtState();
}

class _FloatingArtState extends State<FloatingArt> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = Image.asset(widget.asset, height: widget.height, fit: BoxFit.contain, gaplessPlayback: true);
    if (MediaQuery.of(context).disableAnimations) return img;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final t = Curves.easeInOut.transform(_c.value);
        return Transform.translate(
          offset: Offset(0, -8 * t),
          child: Transform.rotate(angle: (t - .5) * .03, child: child),
        );
      },
      child: img,
    );
  }
}

/// The main button of these pages: dark, full width, with an arrow in a circle at its end.
class InkButton extends StatelessWidget {
  const InkButton({super.key, required this.label, this.onTap, this.busy = false});

  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final on = onTap != null && !busy;
    final fill = c.dark ? c.accent : c.stadium;
    final ink = c.dark ? c.accentInk : Colors.white;
    return Tap(
      onTap: on ? onTap : null,
      haptic: true,
      label: label,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        height: 58,
        padding: const EdgeInsetsDirectional.only(start: 22, end: 8),
        decoration: ShapeDecoration(
          color: on || busy ? fill : c.surface3,
          shape: const StadiumBorder(),
          shadows: on ? [BoxShadow(color: fill.withValues(alpha: .28), blurRadius: 22, offset: const Offset(0, 8))] : const [],
        ),
        child: Row(
          children: [
            Expanded(
              child: busy
                  ? Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: ink)),
                    )
                  : Text(
                      label,
                      style: TextStyle(color: on ? ink : c.muted, fontSize: 16.5, fontWeight: FontWeight.w700),
                    ),
            ),
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(shape: BoxShape.circle, color: on ? (c.dark ? c.accentInk : c.accent) : c.surface2),
              child: Icon(PhBold.arrowLeft, size: 19, color: on ? (c.dark ? c.accent : c.accentInk) : c.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap});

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
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c.surface,
          border: Border.all(color: c.line),
        ),
        child: Icon(icon, size: 18, color: c.ink),
      ),
    );
  }
}

/// «عندك حساب؟ سجّل الدخول», under the button.
class HaveAccount extends StatelessWidget {
  const HaveAccount({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: TextButton(
        onPressed: () => context.go('/sign-in'),
        child: Text.rich(
          TextSpan(
            style: TextStyle(fontFamily: Fonts.text, color: c.muted, fontSize: 15),
            children: [
              const TextSpan(text: 'عندك حساب؟ '),
              TextSpan(
                text: 'سجّل الدخول',
                style: TextStyle(color: c.accentText, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
