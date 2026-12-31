import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'icons.dart';
import 'kit.dart';

/// Drag a card aside to delete it, as Telegram does: a round red button grows
/// out from behind it and, let go there, waits for a tap. Dragged on, the
/// button stretches with the finger; past the middle the phone ticks and the
/// bin runs to its far end, and letting go then deletes. The card flies out
/// and those under it close the gap.
///
/// One is open at a time: a touch anywhere else, or scrolling, closes it.
/// Screen readers get the same as an action of the card.
class SwipeToDelete extends StatefulWidget {
  const SwipeToDelete({super.key, required this.child, required this.onDelete, required this.label, this.gap = 0});

  final Widget child;

  /// Called once the card is out of sight and its room is closed.
  final VoidCallback onDelete;

  /// What a screen reader says for it.
  final String label;

  /// The room under the card, which goes with it.
  final double gap;

  @override
  State<SwipeToDelete> createState() => _SwipeToDeleteState();
}

class _SwipeToDeleteState extends State<SwipeToDelete> with TickerProviderStateMixin {
  /// The one held open, if any.
  static _SwipeToDeleteState? _open;

  static const _beside = 10.0;
  static final _snap = SpringDescription.withDampingRatio(mass: 1, stiffness: 420, ratio: 0.8);
  static final _calm = SpringDescription.withDampingRatio(mass: 1, stiffness: 420);

  /// How far the card is from its place, in pixels.
  late final AnimationController _x = AnimationController.unbounded(vsync: this);

  /// The bin's way from the button's middle (0) to its far end (1).
  late final AnimationController _bin = AnimationController.unbounded(vsync: this);
  late final AnimationController _leave = AnimationController(vsync: this, duration: const Duration(milliseconds: 440));
  late final Listenable _moves = Listenable.merge([_x, _bin, _leave]);

  /// Which way it was pulled: -1 to the left, 1 to the right.
  int _side = -1;
  bool _armed = false, _leaving = false, _chosen = false;

  /// The button's height, and its width at rest.
  double _round = 52;
  ValueNotifier<bool>? _scrolling;

  bool get _still => MediaQuery.disableAnimationsOf(context);
  double get _width => context.size?.width ?? 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrolling?.removeListener(_scrolled);
    _scrolling = Scrollable.maybeOf(context)?.position.isScrollingNotifier?..addListener(_scrolled);
  }

  @override
  void dispose() {
    if (_open == this) _open = null;
    _scrolling?.removeListener(_scrolled);
    _x.dispose();
    _bin.dispose();
    _leave.dispose();
    super.dispose();
  }

  void _scrolled() {
    if (_scrolling?.value ?? false) _close();
  }

  void _to(AnimationController c, double end, SpringDescription spring, [double speed = 0]) {
    if (_still) {
      c.value = end;
    } else {
      c.animateWith(SpringSimulation(spring, c.value, end, speed, snapToEnd: true));
    }
  }

  void _arm(bool v) {
    if (_armed == v) return;
    _armed = v;
    v ? HapticFeedback.mediumImpact() : HapticFeedback.selectionClick();
    _to(_bin, v ? 1 : 0, _snap);
  }

  void _start(DragStartDetails _) {
    if (_leaving) return;
    _x.stop();
    _open = this;
    _chosen = _x.value.abs() > 0.5;
  }

  void _drag(DragUpdateDetails d) {
    if (_leaving) return;
    // It goes one way in one pull: back to its place, and no further.
    if (!_chosen && d.delta.dx != 0) {
      _chosen = true;
      _side = d.delta.dx < 0 ? -1 : 1;
    }
    final out = (_x.value + d.delta.dx) * _side;
    _x.value = out <= 0 ? 0 : out * _side;
    final half = _width / 2;
    _arm(_armed ? out > half - 14 : out > half);
  }

  void _end(DragEndDetails d) {
    if (_leaving) return;
    if (_armed) {
      _delete(d.velocity.pixelsPerSecond.dx);
      return;
    }
    final speed = d.velocity.pixelsPerSecond.dx, out = _x.value * _side, rest = _round + _beside;
    final stays = speed * _side > 300 || (speed * _side > -300 && out > rest * 0.6);
    stays ? _to(_x, rest * _side, _snap, speed) : _close(speed);
  }

  void _close([double speed = 0]) {
    if (_leaving || _open != this) return;
    _open = null;
    _arm(false);
    _to(_x, 0, _calm, speed);
  }

  /// Out it goes, then its room closes.
  Future<void> _delete([double speed = 0]) async {
    if (_leaving) return;
    _leaving = true;
    if (!_armed) HapticFeedback.lightImpact();
    if (!_still) {
      _to(_bin, 1, _calm);
      _to(_x, (_width + 48) * _side, _calm, speed);
      try {
        await _leave.forward().orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (!mounted) return;
    if (_open == this) _open = null;
    widget.onDelete();
    // Still here after that: it could not be deleted, and comes back.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _back())
      ..ensureVisualUpdate();
  }

  void _back() {
    if (!mounted) return;
    _leaving = _armed = false;
    _bin.value = 0;
    _leave.value = 0;
    _to(_x, 0, _calm);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    customSemanticsActions: {CustomSemanticsAction(label: widget.label): _delete},
    child: TapRegion(
      onTapOutside: (_) => _close(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: _close,
        onHorizontalDragStart: _start,
        onHorizontalDragUpdate: _drag,
        onHorizontalDragEnd: _end,
        child: AnimatedBuilder(
          animation: _moves,
          builder: (context, card) {
            final shut = const Interval(0.42, 1, curve: Curves.easeInOutCubic).transform(_leave.value);
            return ClipRect(
              clipBehavior: shut == 0 ? Clip.none : Clip.hardEdge,
              child: Align(
                heightFactor: 1 - shut,
                child: Padding(
                  padding: EdgeInsets.only(bottom: widget.gap),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: Opacity(
                          opacity: 1 - const Interval(0.36, 0.64).transform(_leave.value),
                          child: LayoutBuilder(builder: _button),
                        ),
                      ),
                      Transform.translate(offset: Offset(_x.value, 0), child: card),
                    ],
                  ),
                ),
              ),
            );
          },
          child: _Quiet(child: widget.child),
        ),
      ),
    ),
  );

  Widget _button(BuildContext context, BoxConstraints box) {
    final c = context.colors;
    final line = MediaQuery.textScalerOf(context).scale(12) * 1.5;
    _round = (box.maxHeight - line - 4).clamp(32.0, 52.0);
    final room = (_x.value * _side - _beside).clamp(0.0, box.maxWidth);
    if (room <= 0) return const SizedBox.shrink();
    final grown = (room / _round).clamp(0.0, 1.0), wide = room < _round ? _round : room;
    final left = _side < 0 ? Alignment.centerRight : Alignment.centerLeft;
    return Align(
      alignment: left,
      child: Transform.scale(
        scale: grown,
        alignment: left,
        child: Opacity(
          opacity: grown,
          child: Semantics(
            button: true,
            label: widget.label,
            excludeSemantics: true,
            onTap: _delete,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _delete,
              child: SizedBox(
                width: wide,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      height: _round,
                      decoration: BoxDecoration(
                        color: c.dark ? const Color(0xFFC9302C) : const Color(0xFFE5403A),
                        borderRadius: BorderRadius.circular(_round / 2),
                      ),
                      alignment: Alignment.center,
                      child: Transform.translate(
                        offset: Offset((wide - _round) / 2 * _side * _bin.value, 0),
                        child: Icon(PhFill.trash, size: _round * 0.46, color: Colors.white),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Opacity(
                      opacity: (1 - _bin.value).clamp(0.0, 1.0),
                      child: SizedBox(
                        height: line,
                        child: T('حذف', size: 12, color: c.muted, maxLines: 1),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// While a card is held open, the first touch only closes it: what it lands
/// on doesn't open.
class _Quiet extends SingleChildRenderObjectWidget {
  const _Quiet({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _QuietBox();
}

class _QuietBox extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => _SwipeToDeleteState._open == null && super.hitTest(result, position: position);
}
