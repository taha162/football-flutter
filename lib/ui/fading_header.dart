import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'bits.dart';
import 'glass.dart';

/// Over the photo the bar is clear (the back button floats on it); once the
/// page scrolls past the photo the bar turns to glass with the venue's name,
/// so nothing scrolls under the back button or the clock. For pages that
/// open on a photo or a dark board (a venue, a match).
class FadingHeaderScaffold extends StatefulWidget {
  const FadingHeaderScaffold({super.key, required this.body, this.title, this.bottom, this.actions = const [], this.darkTop = true, this.actionsFor});

  /// The top of the page is a photo or the dark board (not while it loads,
  /// or when it failed): the bar's buttons are white over it, dark otherwise.
  final bool darkTop;

  final Widget body;
  final String? title;
  final Widget? bottom;

  /// Glass buttons on the other side of the bar (share…).
  final List<Widget> actions;

  /// The same, told whether they sit over the dark top (white) or not.
  final List<Widget> Function(bool onDark)? actionsFor;

  @override
  State<FadingHeaderScaffold> createState() => FadingHeaderScaffoldScaffoldState();
}

class FadingHeaderScaffoldScaffoldState extends State<FadingHeaderScaffold> {
  double _t = 0;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final t = ((n.metrics.pixels - 200) / 90).clamp(0.0, 1.0);
    if ((t - _t).abs() > 0.02 || (t == 0) != (_t == 0) || (t == 1) != (_t == 1)) {
      // Turning the phone moves the page while it is being laid out: too late
      // for this frame, so in the next.
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _t = t);
        });
      } else {
        setState(() => _t = t);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final solid = _t > 0.5;
    final onDark = c.dark || (widget.darkTop && !solid);
    final actions = [...widget.actions, ...?widget.actionsFor?.call(onDark)];
    return Scaffold(
      extendBodyBehindAppBar: true,
      extendBody: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: solid ? c.ink : Colors.white,
        systemOverlayStyle: solid && !c.dark ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
        leadingWidth: GlassBack.width,
        leading: GlassBack(onTap: () => Navigator.of(context).maybePop(), onDark: onDark),
        actions: [
          ...actions,
          if (actions.isNotEmpty) const SizedBox(width: GlassBack.inset),
        ],
        title: widget.title == null
            ? null
            : Opacity(
                opacity: _t,
                child: Text(widget.title!, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
        flexibleSpace: _t == 0
            ? null
            : Opacity(
                opacity: _t,
                child: LiquidGlass(
                  radius: 0,
                  rim: false,
                  shadow: false,
                  backdrop: true,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: c.line)),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
      ),
      body: NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.body),
      bottomNavigationBar: widget.bottom,
    );
  }
}
