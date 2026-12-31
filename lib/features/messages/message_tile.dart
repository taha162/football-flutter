import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// A message as something to hold: it sinks a little under a finger that
/// stays on it, then [onHold] is told where it is on the screen, to lift it
/// from there. While [lifted] its place is kept, empty.
class HeldMessage extends StatefulWidget {
  const HeldMessage({super.key, required this.child, this.onHold, this.onTap, this.onTwice, this.lifted = false});

  final Widget child;
  final ValueChanged<Rect>? onHold;
  final VoidCallback? onTap;

  /// Two quick taps.
  final ValueChanged<Rect>? onTwice;
  final bool lifted;

  @override
  State<HeldMessage> createState() => _HeldMessageState();
}

class _HeldMessageState extends State<HeldMessage> {
  bool _down = false;

  Rect? get _place {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
  }

  void _press(bool down) {
    if (mounted && _down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final hold = widget.onHold, twice = widget.onTwice;
    final still = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTap: twice == null
          ? null
          : () {
              final at = _place;
              if (at != null) twice(at);
            },
      onLongPressDown: hold == null ? null : (_) => _press(true),
      onLongPressCancel: hold == null ? null : () => _press(false),
      onLongPressUp: hold == null ? null : () => _press(false),
      onLongPress: hold == null
          ? null
          : () {
              _press(false);
              final at = _place;
              if (at != null) hold(at);
            },
      child: AnimatedScale(
        scale: _down && !still ? 0.965 : 1,
        // Slowly in, so a passing finger doesn't move it.
        duration: Duration(milliseconds: _down ? 460 : 180),
        curve: _down ? Curves.easeInQuad : Motion.easeOut,
        child: Opacity(opacity: widget.lifted ? 0 : 1, child: widget.child),
      ),
    );
  }
}
