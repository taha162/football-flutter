import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'glass.dart';
import 'kit.dart';

/// Keyboards without a key that puts them away: iPhone's number and phone
/// pads have no return key at all.
bool keyboardNeedsDone(TextInputType? type) {
  if (type == null) return false;
  final name = type.toJson()['name'];
  return name == 'TextInputType.number' || name == 'TextInputType.phone' || name == 'TextInputType.datetime';
}

/// Puts the keyboard away the ways a member expects, on every screen and
/// sheet: a tap on anything that isn't a field or a button; and on
/// iPhone, over the number and phone pads (which have no return key), a
/// «تم» button of glass just above the keyboard.
class KeyboardHelper extends StatefulWidget {
  const KeyboardHelper({super.key, required this.child});

  final Widget child;

  @override
  State<KeyboardHelper> createState() => _KeyboardHelperState();
}

class _KeyboardHelperState extends State<KeyboardHelper> {
  bool _pad = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    super.dispose();
  }

  void _focusChanged() {
    final field = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>();
    final pad = field != null && keyboardNeedsDone(field.keyboardType);
    if (pad != _pad && mounted) setState(() => _pad = pad);
  }

  static void _dismiss() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final apple = isApple(context);
    return GestureDetector(
      // Taps the fields and buttons claim never reach here: only taps on
      // empty space put the keyboard away.
      behavior: HitTestBehavior.translucent,
      onTap: _dismiss,
      child: Stack(
        children: [
          widget.child,
          if (apple && _pad && inset > 0)
            PositionedDirectional(
              end: 12,
              bottom: inset + 8,
              child: Tap(
                label: 'إخفاء لوحة المفاتيح',
                onTap: () {
                  HapticFeedback.selectionClick();
                  _dismiss();
                },
                child: LiquidGlass(
                  radius: null,
                  backdrop: true,
                  interactive: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
                    child: T('تم', weight: FontWeight.w700, size: 16, color: context.colors.accentText),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
