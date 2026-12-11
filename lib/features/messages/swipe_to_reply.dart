import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../ui/icons.dart';

/// Drag a message to the left to answer it: it follows the finger a little, a
/// reply arrow appears behind it, and past the mark the phone ticks; letting
/// go there calls [onReply]. It springs back either way.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({super.key, required this.child, required this.onReply, this.enabled = true});

  final Widget child;
  final VoidCallback onReply;
  final bool enabled;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> with SingleTickerProviderStateMixin {
  static const _max = 76.0, _mark = 54.0;
  double _dx = 0, _from = 0;
  bool _armed = false;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 260))
    ..addListener(() => setState(() => _dx = _from * (1 - Curves.easeOutBack.transform(_back.value))));

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d) {
    // Resistance: the further it goes, the slower it follows.
    // One way only: toward the left (as WhatsApp in Arabic).
    final next = (_dx + d.delta.dx * (1 - (_dx.abs() / (_max * 1.6)))).clamp(-_max, 0.0);
    final armed = next.abs() >= _mark;
    if (armed && !_armed) HapticFeedback.selectionClick();
    setState(() {
      _dx = next;
      _armed = armed;
    });
  }

  void _end([DragEndDetails? _]) {
    if (_armed) widget.onReply();
    _armed = false;
    _from = _dx;
    _back.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final c = context.colors;
    final share = (_dx.abs() / _mark).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => _back.stop(),
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: _end,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // The arrow waits on the side the message is pulled away from.
          Positioned(
            left: _dx > 0 ? 8 : null,
            right: _dx < 0 ? 8 : null,
            child: Opacity(
              opacity: share,
              child: Transform.scale(
                scale: 0.6 + 0.4 * share,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: _armed ? c.accent : c.surface2, shape: BoxShape.circle),
                  child: Icon(PhBold.arrowBendUpLeft, size: 17, color: _armed ? c.accentInk : c.muted),
                ),
              ),
            ),
          ),
          Transform.translate(offset: Offset(_dx, 0), child: widget.child),
        ],
      ),
    );
  }
}
