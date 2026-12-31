import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../core/phone_font.dart';
import '../core/text_direction.dart';
import '../core/theme.dart';
import 'emoji.dart';
import 'link_text.dart';

/// What the phone itself writes messages in, before the member's text size:
/// 17 on an iPhone (its body text), 16 on Android.
double get messageSize => defaultTargetPlatform == TargetPlatform.iOS ? 17 : 16;

double get _lineHeight => defaultTargetPlatform == TargetPlatform.iOS ? 1.32 : 1.35;

/// The member's text size, from their phone's settings. The app's pages follow
/// it up to 1.35 (so their rows hold); a message can grow as it likes, and
/// follows it as far as the phone's own message apps are still comfortable.
TextScaler messageScaler(BuildContext context) {
  final page = MediaQuery.textScalerOf(context);
  final phone = MediaQueryData.fromView(View.of(context)).textScaler.clamp(maxScaleFactor: 2.2);
  return phone.scale(messageSize) > page.scale(messageSize) ? phone : page;
}

/// A message's text, in the phone's own font and size: it runs the way its
/// first letter does, its emoji stand a little taller than its letters, and
/// its links open. [stamp] (the time) comes after the last line when there is
/// room for it there, and under it otherwise.
class MessageText extends StatefulWidget {
  const MessageText(this.text, {super.key, this.stamp});

  final String text;
  final Widget? stamp;

  @override
  State<MessageText> createState() => _MessageTextState();
}

class _MessageTextState extends State<MessageText> {
  final _taps = <TapGestureRecognizer>[];

  void _dropTaps() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _dropTaps();
    super.dispose();
  }

  TapGestureRecognizer _open(Uri uri) {
    final tap = TapGestureRecognizer()..onTap = () => openLink(context, uri);
    _taps.add(tap);
    return tap;
  }

  @override
  Widget build(BuildContext context) {
    _dropTaps();
    final c = context.colors;
    final text = widget.text;
    final size = messageScaler(context).scale(messageSize);
    final style = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontFamily: Fonts.text,
        fontSize: size,
        height: _lineHeight,
        leadingDistribution: TextLeadingDistribution.even,
        fontWeight: FontWeight.w400,
        letterSpacing: phoneSpacing(text, size),
        color: c.ink,
      ),
    );
    final link = TextStyle(color: c.accentText, decoration: TextDecoration.underline, decorationColor: c.accentText);
    // A Text, not a RichText: it follows the phone's bold text setting too.
    final words = Text.rich(
      TextSpan(
        children: [
          for (final p in splitLinks(text))
            if (p.uri case final uri?) TextSpan(text: p.text, style: link, recognizer: _open(uri)) else ...emojiSpans(p.text, size: size),
        ],
      ),
      style: style,
      textDirection: directionOf(text) ?? Directionality.of(context),
      textWidthBasis: TextWidthBasis.longestLine,
      // Every line as tall as the next, whatever emoji it holds.
      strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
      // The size above is already the phone's.
      textScaler: TextScaler.noScaling,
    );
    final stamp = widget.stamp;
    return stamp == null ? words : _Stamped(words: words, stamp: stamp, lineHeight: size * _lineHeight);
  }
}

/// [words] with [stamp] at the end of their last line, or under them when
/// that line is too long.
class _Stamped extends MultiChildRenderObjectWidget {
  _Stamped({required Text words, required Widget stamp, required this.lineHeight}) : super(children: [words, stamp]);

  final double lineHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderStamped(lineHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderStamped renderObject) => renderObject.lineHeight = lineHeight;
}

class _StampedSlot extends ContainerBoxParentData<RenderBox> {}

class _RenderStamped extends RenderBox with ContainerRenderObjectMixin<RenderBox, _StampedSlot>, RenderBoxContainerDefaultsMixin<RenderBox, _StampedSlot> {
  _RenderStamped(this._line);

  double _line;
  set lineHeight(double v) {
    if (v == _line) return;
    _line = v;
    markNeedsLayout();
  }

  /// Between the last word and the time.
  static const _gap = 10.0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StampedSlot) child.parentData = _StampedSlot();
  }

  RenderParagraph get _words => firstChild! as RenderParagraph;
  RenderBox get _stamp => lastChild!;

  /// How much of its width the last line takes, from the side it starts at.
  double _lastLine() {
    final words = _words;
    final from = words.size.height - _line;
    final rtl = words.textDirection == TextDirection.rtl;
    var used = 0.0;
    for (final b in words.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: words.text.toPlainText(includeSemanticsLabels: false).length))) {
      if ((b.top + b.bottom) / 2 < from) continue;
      used = math.max(used, rtl ? words.size.width - b.left : b.right);
    }
    return used;
  }

  @override
  void performLayout() {
    final words = _words, stamp = _stamp;
    final most = BoxConstraints(maxWidth: constraints.maxWidth);
    words.layout(most, parentUsesSize: true);
    stamp.layout(most, parentUsesSize: true);
    final together = _lastLine() + _gap + stamp.size.width;
    final beside = together <= constraints.maxWidth;
    size = constraints.constrain(
      Size(
        math.max(words.size.width, beside ? together : stamp.size.width),
        beside ? math.max(words.size.height, stamp.size.height) : words.size.height + 1 + stamp.size.height,
      ),
    );
    final rtl = words.textDirection == TextDirection.rtl;
    (words.parentData! as _StampedSlot).offset = Offset(rtl ? size.width - words.size.width : 0, 0);
    (stamp.parentData! as _StampedSlot).offset = Offset(rtl ? 0 : size.width - stamp.size.width, size.height - stamp.size.height);
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(_words.getMinIntrinsicWidth(height), _stamp.getMinIntrinsicWidth(height));
  @override
  double computeMaxIntrinsicWidth(double height) => _words.getMaxIntrinsicWidth(height) + _gap + _stamp.getMaxIntrinsicWidth(height);
  @override
  double computeMinIntrinsicHeight(double width) => computeMaxIntrinsicHeight(width);
  @override
  double computeMaxIntrinsicHeight(double width) => _words.getMaxIntrinsicHeight(width) + _stamp.getMaxIntrinsicHeight(width);
  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => defaultComputeDistanceToFirstActualBaseline(baseline);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}

/// A column as wide as the widest of its children needs to be, wrapped text
/// included, with every child as wide as that: a bubble hugs its words.
class Hug extends MultiChildRenderObjectWidget {
  const Hug({super.key, required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHug();
}

class _HugSlot extends ContainerBoxParentData<RenderBox> {}

class _RenderHug extends RenderBox with ContainerRenderObjectMixin<RenderBox, _HugSlot>, RenderBoxContainerDefaultsMixin<RenderBox, _HugSlot> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HugSlot) child.parentData = _HugSlot();
  }

  double _widest(double Function(RenderBox child) of) => getChildrenAsList().fold(0, (w, child) => math.max(w, of(child)));

  @override
  void performLayout() {
    final most = BoxConstraints(maxWidth: constraints.maxWidth);
    final width = constraints.constrainWidth(
      _widest((child) {
        child.layout(most, parentUsesSize: true);
        return child.size.width;
      }).ceilToDouble(),
    );
    var y = 0.0;
    for (final child in getChildrenAsList()) {
      child.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
      (child.parentData! as _HugSlot).offset = Offset(0, y);
      y += child.size.height;
    }
    size = constraints.constrain(Size(width, y));
  }

  @override
  double computeMinIntrinsicWidth(double height) => _widest((child) => child.getMinIntrinsicWidth(height));
  @override
  double computeMaxIntrinsicWidth(double height) => _widest((child) => child.getMaxIntrinsicWidth(height));
  @override
  double computeMinIntrinsicHeight(double width) => getChildrenAsList().fold(0, (h, child) => h + child.getMinIntrinsicHeight(width));
  @override
  double computeMaxIntrinsicHeight(double width) => getChildrenAsList().fold(0, (h, child) => h + child.getMaxIntrinsicHeight(width));
  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => defaultComputeDistanceToFirstActualBaseline(baseline);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}
