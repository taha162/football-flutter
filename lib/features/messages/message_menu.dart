import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../ui/glass.dart';
import 'reactions.dart';

/// What was chosen over a held message: one of its options (its index), an
/// emoji, or the whole list of emoji.
typedef MessageChoice = ({int? option, String? emoji, bool more});

/// Lifts a message off the page, which blurs behind it: the reactions over it
/// ([reactions]: false where there can be none) and its options under it, as
/// the phones' own apps do. [from] is where the message is on the screen and
/// [message] draws it there. [onGone] once it is back in its place.
Future<MessageChoice?> showMessageMenu(
  BuildContext context, {
  required Rect from,
  required Widget message,
  required bool start,
  required List<GlassAction> options,
  required bool reactions,
  String? mine,
  VoidCallback? onGone,
}) async {
  final still = MediaQuery.disableAnimationsOf(context);
  final route = PageRouteBuilder<MessageChoice>(
    opaque: false,
    barrierDismissible: true,
    barrierColor: Colors.transparent,
    barrierLabel: 'إغلاق',
    // The keyboard stays as it was.
    requestFocus: false,
    transitionDuration: Duration(milliseconds: still ? 120 : 360),
    reverseTransitionDuration: Duration(milliseconds: still ? 100 : 200),
    pageBuilder: (context, animation, _) => Material(
      type: MaterialType.transparency,
      child: _MessageMenu(arriving: animation, from: from, message: message, start: start, options: options, reactions: reactions, mine: mine, still: still),
    ),
  );
  final choice = Navigator.of(context, rootNavigator: true).push(route);
  if (onGone != null) route.completed.whenComplete(onGone);
  return choice;
}

class _MessageMenu extends StatefulWidget {
  const _MessageMenu({
    required this.arriving,
    required this.from,
    required this.message,
    required this.start,
    required this.options,
    required this.reactions,
    required this.mine,
    required this.still,
  });

  final Animation<double> arriving;
  final Rect from;
  final Widget message;
  final bool start, reactions, still;
  final List<GlassAction> options;
  final String? mine;

  @override
  State<_MessageMenu> createState() => _MessageMenuState();
}

class _MessageMenuState extends State<_MessageMenu> {
  // The message glides to where everything fits; the rest springs out of it.
  late final glide = CurvedAnimation(parent: widget.arriving, curve: Motion.easeOut, reverseCurve: Curves.easeInCubic);
  late final spring = CurvedAnimation(
    parent: widget.arriving,
    curve: const Interval(0.08, 0.85, curve: _spring),
    reverseCurve: Curves.easeInCubic,
  );
  late final fade = CurvedAnimation(
    parent: widget.arriving,
    curve: const Interval(0, 0.45, curve: Curves.easeOut),
    reverseCurve: Curves.easeIn,
  );

  @override
  void dispose() {
    glide.dispose();
    spring.dispose();
    fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final _MessageMenu(:from, :message, :start, :options, :reactions, :mine, :still, :arriving) = widget;
    final c = context.colors;
    final media = MediaQuery.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final right = rtl == start;
    void close(MessageChoice choice) => Navigator.of(context).pop(choice);
    Widget out(Widget child, Alignment corner) => FadeTransition(
      opacity: fade,
      child: still
          ? child
          : AnimatedBuilder(
              animation: spring,
              builder: (context, child) => Transform.scale(scale: 0.5 + 0.5 * spring.value, alignment: corner, child: child),
              child: child,
            ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: AnimatedBuilder(
            animation: fade,
            builder: (context, _) => BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14 * fade.value + 0.01, sigmaY: 14 * fade.value + 0.01),
              child: ColoredBox(color: (c.dark ? Colors.black : const Color(0xFF3B4A41)).withValues(alpha: (c.dark ? 0.5 : 0.26) * fade.value)),
            ),
          ),
        ),
        CustomMultiChildLayout(
          delegate: _Places(
            from: from,
            right: right,
            inside: EdgeInsets.only(top: media.padding.top + 8, bottom: math.max(media.padding.bottom, media.viewInsets.bottom) + 10),
            glide: glide,
          ),
          children: [
            LayoutId(
              id: _Part.message,
              // Taller than the room for it: read by scrolling. A tap puts it back.
              child: GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: SingleChildScrollView(child: IgnorePointer(child: message)),
              ),
            ),
            if (reactions)
              LayoutId(
                id: _Part.bar,
                child: out(
                  ReactionBar(
                    arriving: still ? const AlwaysStoppedAnimation(1) : arriving,
                    room: media.size.width - 16,
                    mine: mine,
                    onPick: (e) => close((option: null, emoji: e, more: false)),
                    onMore: () => close((option: null, emoji: null, more: true)),
                  ),
                  right ? Alignment.bottomRight : Alignment.bottomLeft,
                ),
              ),
            LayoutId(
              id: _Part.options,
              child: out(
                _Options(options: options, onPick: (i) => close((option: i, emoji: null, more: false))),
                right ? Alignment.topRight : Alignment.topLeft,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A little past the end and back.
const _spring = Cubic(0.2, 1.45, 0.4, 1);

enum _Part { bar, message, options }

/// The bar, the message and the options, one over the other on the message's
/// own side: the message where it was if everything fits there, otherwise
/// moved just enough.
class _Places extends MultiChildLayoutDelegate {
  _Places({required this.from, required this.right, required this.inside, required this.glide}) : super(relayout: glide);

  final Rect from;
  final bool right;
  final EdgeInsets inside;
  final Animation<double> glide;

  static const _gap = 8.0, _edge = 8.0;

  @override
  void performLayout(Size size) {
    final width = size.width - 2 * _edge;
    final top = inside.top, bottom = size.height - inside.bottom;
    final bar = hasChild(_Part.bar) ? layoutChild(_Part.bar, BoxConstraints(maxWidth: width)) : Size.zero;
    final above = bar.height == 0 ? 0.0 : bar.height + _gap;
    // On a short screen the options scroll, so the message still shows.
    final options = layoutChild(_Part.options, BoxConstraints(maxWidth: width, maxHeight: math.max(96, (bottom - top - above) * 0.72)));
    final room = math.max(40.0, bottom - top - above - options.height - _gap);
    final message = layoutChild(_Part.message, BoxConstraints(minWidth: from.width, maxWidth: from.width, maxHeight: room));
    final highest = top + above, lowest = math.max(highest, bottom - options.height - _gap - message.height);
    final y = lerpDouble(from.top, from.top.clamp(highest, lowest), glide.value)!;
    double x(double w) => (right ? from.right - w : from.left).clamp(_edge, math.max(_edge, size.width - _edge - w));
    positionChild(_Part.message, Offset(from.left, y));
    if (hasChild(_Part.bar)) positionChild(_Part.bar, Offset(x(bar.width), y - above));
    positionChild(_Part.options, Offset(x(options.width), y + message.height + _gap));
  }

  @override
  bool shouldRelayout(_Places old) => old.from != from || old.right != right || old.inside != inside;
}

/// The message's options, in a card of glass: words, then an icon.
class _Options extends StatelessWidget {
  const _Options({required this.options, required this.onPick});

  final List<GlassAction> options;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return LiquidGlass(
      radius: 22,
      backdrop: true,
      native: true,
      child: IntrinsicWidth(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 210, maxWidth: 300),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, o) in options.indexed) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, indent: 16, endIndent: 16, color: c.line),
                  Semantics(
                    button: true,
                    label: o.label,
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onPick(i);
                      },
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 46),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  o.label,
                                  style: TextStyle(fontFamily: Fonts.text, fontSize: 16, fontWeight: FontWeight.w500, color: o.destructive ? c.danger : c.ink),
                                ),
                              ),
                              if (o.icon != null) ...[const SizedBox(width: 16), Icon(o.icon, size: 20, color: o.destructive ? c.danger : c.muted)],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
