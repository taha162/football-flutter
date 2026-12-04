import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The widest a page's content grows: on an iPad or a wide Android tablet
/// the page sits in a readable column in the middle; phones use their full
/// width.
const double readableWidth = 760;

/// Narrows a page to [readableWidth] in the middle of a wide screen. The
/// page sees the narrower width as its screen size, so everything that
/// measures the screen (grids, photo sizes) follows on its own.
class Readable extends StatelessWidget {
  const Readable({super.key, required this.child, this.max = readableWidth});

  final Widget child;
  final double max;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final width = mq.size.width;
    if (width <= max) return child;
    final side = (width - max) / 2;
    // The margins take the page's own background.
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: side),
        child: MediaQuery(
          data: mq.copyWith(
            size: Size(max, mq.size.height),
            // The screen's side insets (a notch in landscape) are outside the column now.
            padding: mq.padding.copyWith(left: math.max(0, mq.padding.left - side), right: math.max(0, mq.padding.right - side)),
            viewPadding: mq.viewPadding.copyWith(left: math.max(0, mq.viewPadding.left - side), right: math.max(0, mq.viewPadding.right - side)),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// How many columns of cards fit: [min] wide each, at least one.
int columnsFor(double width, {double min = 170, int most = 4}) => (width / min).floor().clamp(1, most);
