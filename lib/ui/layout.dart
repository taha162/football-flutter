import 'dart:math' as math;

import 'package:flutter/rendering.dart';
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

/// The height of a page's picture at its top: [usual], or most of a short
/// screen (a phone on its side), where the page itself must still show.
double heroHeight(BuildContext context, double usual) => math.min(usual, MediaQuery.sizeOf(context).height * 0.62);

/// How large the member's text is, beside the usual size (1).
double textScaleOf(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) / 16;

/// Something that must be read whole (a button's name, a price): a little
/// smaller where it doesn't fit, never cut short with dots.
class Whole extends StatelessWidget {
  const Whole(this.child, {super.key, this.alignment = Alignment.center});

  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: child);
}

/// Buttons in rows, each row filled from side to side: as many together as
/// their names need, the rest under them. All as wide as one another where
/// that is enough for the longest; no name is cut, on any screen or text size.
class FilledRows extends MultiChildRenderObjectWidget {
  const FilledRows({super.key, required super.children, this.spacing = 10, this.runSpacing = 10});

  /// Between two in a row, and between two rows.
  final double spacing, runSpacing;

  @override
  RenderFilledRows createRenderObject(BuildContext context) =>
      RenderFilledRows(spacing: spacing, runSpacing: runSpacing, textDirection: Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderFilledRows renderObject) => renderObject
    ..spacing = spacing
    ..runSpacing = runSpacing
    ..textDirection = Directionality.of(context);
}

class _PlacedData extends ContainerBoxParentData<RenderBox> {}

/// A box that gives its children their places in one go: [_measure] does it
/// for drawing, for a dry layout and for its height alike.
abstract class _RenderPlaced extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _PlacedData>, RenderBoxContainerDefaultsMixin<RenderBox, _PlacedData> {
  Size _measure(BoxConstraints box, Size Function(RenderBox child, BoxConstraints box) lay, [void Function(RenderBox child, Offset at)? place]);

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PlacedData) child.parentData = _PlacedData();
  }

  @override
  void performLayout() {
    size = _measure(
      constraints,
      (child, box) => (child..layout(box, parentUsesSize: true)).size,
      (child, at) => (child.parentData! as _PlacedData).offset = at,
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => _measure(constraints, (child, box) => child.getDryLayout(box));

  @override
  double computeMinIntrinsicHeight(double width) => computeMaxIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _measure(BoxConstraints(maxWidth: width), (child, box) => Size(box.maxWidth, child.getMaxIntrinsicHeight(box.maxWidth))).height;

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}

class RenderFilledRows extends _RenderPlaced {
  RenderFilledRows({required this._spacing, required this._runSpacing, required this._textDirection});

  double _spacing, _runSpacing;
  TextDirection _textDirection;

  set spacing(double v) {
    if (v == _spacing) return;
    _spacing = v;
    markNeedsLayout();
  }

  set runSpacing(double v) {
    if (v == _runSpacing) return;
    _runSpacing = v;
    markNeedsLayout();
  }

  set textDirection(TextDirection v) {
    if (v == _textDirection) return;
    _textDirection = v;
    markNeedsLayout();
  }

  /// The rows at [width]: who is in each, and how wide.
  List<List<({RenderBox child, double width})>> _rows(double width) {
    final rows = <List<({RenderBox child, double width})>>[];
    var row = <({RenderBox child, double width})>[];
    var used = 0.0;
    void close() {
      if (row.isEmpty) return;
      final free = width - _spacing * (row.length - 1), even = free / row.length;
      // Even, or each what it needs with an even share of the rest.
      final wide = row.any((r) => r.width > even);
      final share = (free - row.fold(0.0, (sum, r) => sum + r.width)) / row.length;
      rows.add([for (final r in row) (child: r.child, width: wide ? r.width + share : even)]);
      row = [];
      used = 0;
    }

    for (final child in getChildrenAsList()) {
      final want = math.min(child.getMaxIntrinsicWidth(double.infinity).ceilToDouble(), width);
      if (row.isNotEmpty && used + _spacing + want > width) close();
      used += (row.isEmpty ? 0 : _spacing) + want;
      row.add((child: child, width: want));
    }
    close();
    return rows;
  }

  @override
  Size _measure(BoxConstraints box, Size Function(RenderBox child, BoxConstraints box) lay, [void Function(RenderBox child, Offset at)? place]) {
    if (firstChild == null) return box.smallest;
    final width = box.hasBoundedWidth ? box.maxWidth : computeMaxIntrinsicWidth(double.infinity);
    var top = 0.0;
    for (final row in _rows(width)) {
      final sizes = [for (final r in row) lay(r.child, BoxConstraints.tightFor(width: r.width))];
      final height = sizes.fold(0.0, (h, s) => math.max(h, s.height));
      var start = 0.0;
      for (final (i, r) in row.indexed) {
        final left = _textDirection == TextDirection.rtl ? width - start - r.width : start;
        place?.call(r.child, Offset(left, top + (height - sizes[i].height) / 2));
        start += r.width + _spacing;
      }
      top += height + _runSpacing;
    }
    return box.constrain(Size(width, top - _runSpacing));
  }

  @override
  double computeMinIntrinsicWidth(double height) => getChildrenAsList().fold(0, (w, c) => math.max(w, c.getMinIntrinsicWidth(height)));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      getChildrenAsList().fold(0.0, (w, c) => w + c.getMaxIntrinsicWidth(height)) + _spacing * math.max(0, childCount - 1);
}

/// A name (or a few words) and its buttons: beside it, or in a row of their
/// own under it where they would leave it less than [min] (a small phone,
/// large text).
class WithButtons extends MultiChildRenderObjectWidget {
  WithButtons({super.key, required Widget child, required List<Widget> buttons, this.min = 140})
    : super(
        children: [
          child,
          FilledRows(spacing: 6, runSpacing: 6, children: buttons),
        ],
      );

  /// The least the name takes beside them, at the usual text size.
  final double min;

  @override
  RenderWithButtons createRenderObject(BuildContext context) => RenderWithButtons(least: min * textScaleOf(context), textDirection: Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderWithButtons renderObject) => renderObject
    ..least = min * textScaleOf(context)
    ..textDirection = Directionality.of(context);
}

class RenderWithButtons extends _RenderPlaced {
  RenderWithButtons({required this._least, required this._textDirection});

  static const _gap = 10.0;

  double _least;
  TextDirection _textDirection;

  set least(double v) {
    if (v == _least) return;
    _least = v;
    markNeedsLayout();
  }

  set textDirection(TextDirection v) {
    if (v == _textDirection) return;
    _textDirection = v;
    markNeedsLayout();
  }

  @override
  Size _measure(BoxConstraints box, Size Function(RenderBox child, BoxConstraints box) lay, [void Function(RenderBox child, Offset at)? place]) {
    final name = firstChild!, buttons = lastChild!;
    final width = box.hasBoundedWidth ? box.maxWidth : computeMaxIntrinsicWidth(double.infinity);
    final want = buttons.getMaxIntrinsicWidth(double.infinity).ceilToDouble();
    if (want == 0) {
      // No buttons for this one: the whole line is the name's.
      lay(buttons, BoxConstraints.tight(Size.zero));
      place?.call(name, Offset.zero);
      return box.constrain(lay(name, BoxConstraints.tightFor(width: width)));
    }
    final left = width - _gap - want;
    if (left < _least) {
      final top = lay(name, BoxConstraints.tightFor(width: width)), under = lay(buttons, BoxConstraints.tightFor(width: width));
      place?.call(name, Offset.zero);
      place?.call(buttons, Offset(0, top.height + _gap));
      return box.constrain(Size(width, top.height + _gap + under.height));
    }
    final a = lay(name, BoxConstraints.tightFor(width: left)), b = lay(buttons, BoxConstraints.tightFor(width: want));
    final height = math.max(a.height, b.height), rtl = _textDirection == TextDirection.rtl;
    place?.call(name, Offset(rtl ? want + _gap : 0, (height - a.height) / 2));
    place?.call(buttons, Offset(rtl ? 0 : left + _gap, (height - b.height) / 2));
    return box.constrain(Size(width, height));
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(firstChild!.getMinIntrinsicWidth(height), lastChild!.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) => firstChild!.getMaxIntrinsicWidth(height) + _gap + lastChild!.getMaxIntrinsicWidth(height);
}

/// Two things at the two ends of a line (a name and its tag, a count and a
/// price); where both don't fit, the second goes under the first.
class Ends extends StatelessWidget {
  const Ends({super.key, required this.start, required this.end, this.gap = 8, this.runGap = 6});

  final Widget start, end;
  final double gap, runGap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: gap, runSpacing: runGap, children: [start, end]),
  );
}

/// Fields side by side, each at least [min] wide (more with larger text);
/// where there isn't the room, one under the other.
class SideBySide extends StatelessWidget {
  const SideBySide({super.key, required this.children, this.min = 130, this.gap = 10, this.runGap = 14, this.flex, this.top = true});

  final List<Widget> children;
  final double min, gap, runGap;

  /// How the width is shared (even without it).
  final List<int>? flex;

  /// Their tops level; otherwise their bottoms.
  final bool top;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final parts = flex ?? [for (final _ in children) 1];
      final free = box.maxWidth - gap * (children.length - 1);
      final narrowest = free * parts.reduce(math.min) / parts.fold(0, (sum, f) => sum + f);
      final beside = narrowest >= min * textScaleOf(context);
      // The same widgets either way: a field being written in keeps its
      // keyboard when the phone is turned.
      return Flex(
        direction: beside ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: !beside ? CrossAxisAlignment.stretch : (top ? CrossAxisAlignment.start : CrossAxisAlignment.end),
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) SizedBox(width: beside ? gap : 0, height: beside ? 0 : runGap),
            Flexible(flex: beside ? parts[i] : 0, fit: beside ? FlexFit.tight : FlexFit.loose, child: child),
          ],
        ],
      );
    },
  );
}
