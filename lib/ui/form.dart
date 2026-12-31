import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPicker;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'design_system/turf_ball_switch.dart';
import 'glass.dart';
import 'icons.dart';
import 'kit.dart';
import 'layout.dart';

/// A labelled text field: the label above, a hint or the error below.
class Field extends StatefulWidget {
  const Field({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.error,
    this.placeholder,
    this.keyboardType,
    this.password = false,
    this.autofill,
    this.maxLength,
    this.lines = 1,
    this.ltr = false,
    this.action,
    this.onSubmitted,
    this.onChanged,
    this.formatters,
    this.focusNode,
    this.autofocus = false,
    this.style,
    this.required = false,
  });

  final String label;
  final TextEditingController controller;

  /// Marked with a red «*»: the form can't go without it.
  final bool required;
  final String? hint, error, placeholder;
  final TextInputType? keyboardType;
  final bool password, ltr, autofocus;
  final Iterable<String>? autofill;
  final int? maxLength;
  final int lines;
  final TextInputAction? action;
  final ValueChanged<String>? onSubmitted, onChanged;
  final List<TextInputFormatter>? formatters;
  final FocusNode? focusNode;
  final TextStyle? style;

  @override
  State<Field> createState() => _FieldState();
}

class _FieldState extends State<Field> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 6),
          child: FieldLabel(widget.label, required: widget.required),
        ),
        TextField(
          controller: widget.controller,
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          keyboardType: widget.lines > 1 ? TextInputType.multiline : widget.keyboardType,
          obscureText: widget.password && _hidden,
          autocorrect: !widget.password && widget.keyboardType != TextInputType.emailAddress,
          enableSuggestions: !widget.password,
          autofillHints: widget.autofill,
          maxLength: widget.maxLength,
          minLines: widget.lines > 1 ? 2 : 1,
          maxLines: widget.lines,
          textInputAction: widget.action ?? (widget.lines > 1 ? TextInputAction.newline : TextInputAction.next),
          textDirection: widget.ltr ? TextDirection.ltr : null,
          onSubmitted: widget.onSubmitted,
          onChanged: widget.onChanged,
          inputFormatters: widget.formatters,
          style: widget.style ?? TextStyle(fontFamily: Fonts.text, fontSize: 16, color: c.ink),
          decoration: InputDecoration(
            hintText: widget.lines > 1 ? widget.placeholder : null,
            hint: widget.lines > 1 || widget.placeholder == null ? null : Hint(widget.placeholder!, style: widget.style, ltr: widget.ltr),
            errorText: widget.error,
            errorMaxLines: 3,
            counterText: '',
            suffixIcon: widget.password
                ? IconButton(
                    tooltip: _hidden ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
                    icon: Icon(_hidden ? PhRegular.eye : PhRegular.eyeSlash, color: c.muted),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  )
                : null,
          ),
        ),
        if (widget.hint != null && widget.error == null)
          Padding(padding: const EdgeInsetsDirectional.only(start: 4, top: 6), child: T(widget.hint!, muted: true, size: 13)),
      ],
    );
  }
}

/// Two or three choices side by side, the chosen one raised on a sliding
/// pill (as iOS's segmented control).
class Segmented<V> extends StatelessWidget {
  const Segmented({super.key, required this.options, required this.value, required this.onChanged});

  final List<(V, String)> options;
  final V value;
  final ValueChanged<V> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reduce = MediaQuery.of(context).disableAnimations;
    final index = options.indexWhere((o) => o.$1 == value);
    return Container(
      height: 50,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.line),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / options.length;
          // One size for all the names: the usual, or smaller where the
          // longest wouldn't fit its part whole.
          final longest = options.map((o) => lineWidth(context, o.$2, weight: FontWeight.w700)).reduce(math.max);
          final size = 15 * math.min<double>(1, (w - 12) / longest);
          return Stack(
            children: [
              AnimatedPositionedDirectional(
                duration: reduce ? Duration.zero : const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                start: index * w,
                top: 0,
                bottom: 0,
                width: w,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    // Raised: white in light mode, a lighter green-grey in dark.
                    color: c.dark ? c.surface3 : c.surface,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: c.dark ? 0.3 : 0.08),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (v, label) in options)
                    Expanded(
                      child: Semantics(
                        selected: v == value,
                        button: true,
                        label: label,
                        excludeSemantics: true,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            if (v != value) HapticFeedback.selectionClick();
                            onChanged(v);
                          },
                          child: Center(
                            child: T(
                              label,
                              size: size,
                              weight: v == value ? FontWeight.w700 : FontWeight.w600,
                              color: v == value ? c.ink : c.muted,
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Chips to pick from: one ([multiple] false) or several.
class Choice<V> extends StatelessWidget {
  const Choice({super.key, required this.options, required this.selected, required this.onChanged, this.multiple = false});

  final List<(V, String)> options;
  final Set<V> selected;
  final ValueChanged<Set<V>> onChanged;
  final bool multiple;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (v, label) in options)
          Builder(
            builder: (context) {
              final on = selected.contains(v);
              return Semantics(
                selected: on,
                button: true,
                label: label,
                excludeSemantics: true,
                child: Tap(
                  depth: 0.94,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    if (multiple) {
                      onChanged(on ? ({...selected}..remove(v)) : {...selected, v});
                    } else {
                      onChanged({v});
                    }
                  },
                  // Glass, lime when chosen. Rounded rather than a pill: a
                  // long label may take two lines on a small phone.
                  child: LiquidGlass(
                    radius: 21,
                    tint: on ? c.accent : null,
                    tintStrength: 0.92,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 42),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (on) ...[Icon(PhBold.check, size: 15, color: c.accentInk), const SizedBox(width: 6)],
                          Flexible(
                            child: T(label, weight: FontWeight.w600, color: on ? c.accentInk : c.ink, maxLines: 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// A setting that is on or off: Apple's switch on iPhone, Material's elsewhere.
class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.label, required this.value, required this.onChanged, this.sub, this.divider = false});

  final String label;
  final String? sub;
  final bool value, divider;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return MergeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: divider ? Border(top: BorderSide(color: c.line)) : null,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  T(label, weight: FontWeight.w600),
                  if (sub != null) T(sub!, muted: true, size: 13),
                ],
              ),
            ),
            const SizedBox(width: 12),
            TurfBallSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

/// A page under the app's bar: a title in a glass bar that stays at the
/// top, the back arrow, and the page's parts in a scrolling column.
class FormPage extends StatelessWidget {
  const FormPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.gap = 16,
    this.padding = const EdgeInsets.fromLTRB(20, 12, 20, 40),
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;
  final double gap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(title),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        actions: actions,
        flexibleSpace: LiquidGlass(
          radius: 0,
          backdrop: true,
          shadow: false,
          rim: false,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.line.withValues(alpha: 0.8), width: 0.5)),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
      body: GestureDetector(
        // A tap outside the fields puts the keyboard away.
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.translucent,
        // Only an empty state: it takes the whole page, in the middle.
        child: children.length == 1 && children.single is EmptyState
            ? children.single
            : ListView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: padding.copyWith(top: padding.top + MediaQuery.paddingOf(context).top + kToolbarHeight),
                children: [
                  for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
                ],
              ),
      ),
    );
  }
}

/// A choice from a longer list: the chosen one shows in a field; a tap opens
/// a sheet with the list, or Apple's wheel on iPhone when [wheel].
class Select<V> extends StatelessWidget {
  const Select({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
    this.hint,
    this.wheel = false,
    this.required = false,
  });

  /// Marked with a red «*».
  final bool required;

  final String label;
  final String? hint;
  final List<(V, String)> options;
  final V? value;
  final ValueChanged<V> onChanged;
  final bool wheel;

  String get _shown => options.where((o) => o.$1 == value).map((o) => o.$2).firstOrNull ?? 'اختر';

  /// Lists this short open as a popover of glass by the field, as iOS 26's
  /// pull-down menus; longer ones as a sheet.
  static const _popoverMax = 8;

  Future<void> _open(BuildContext context) async {
    FocusScope.of(context).unfocus();
    if (wheel) {
      final index = options.indexWhere((o) => o.$1 == value).clamp(0, options.length - 1);
      final picked = await showGlassSheet<int>(
        context,
        builder: (context) => _Wheel(title: label, labels: [for (final o in options) o.$2], start: index, onDone: (i) => Navigator.pop(context, i)),
      );
      if (picked != null) onChanged(options[picked].$1);
      return;
    }
    if (options.length <= _popoverMax) {
      final i = await showGlassOptions(
        context,
        title: label,
        options: [for (final (_, text) in options) GlassAction(text)],
        checked: options.indexWhere((o) => o.$1 == value),
      );
      if (i != null) onChanged(options[i].$1);
      return;
    }
    final picked = await showGlassSheet<V>(
      context,
      builder: (context) {
        final c = context.colors;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: T(label, size: 18, weight: FontWeight.w700),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: [
                  for (final (v, text) in options)
                    ListTile(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      selected: v == value,
                      selectedTileColor: c.accent.withValues(alpha: 0.2),
                      selectedColor: c.ink,
                      title: T(text, size: 16, weight: FontWeight.w600),
                      trailing: v == value ? Icon(PhBold.check, color: c.accentText) : null,
                      onTap: () => Navigator.pop(context, v),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 6),
          child: FieldLabel(label, required: required),
        ),
        Semantics(
          button: true,
          label: '$label: $_shown',
          excludeSemantics: true,
          // A Builder: the popover points at this field.
          child: Builder(
            builder: (field) => Tap(
              depth: 0.98,
              onTap: () => _open(field),
              child: LiquidGlass(
                radius: 18,
                interactive: true,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 52),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(child: T(_shown, size: 16, maxLines: 1)),
                      Icon(PhRegular.caretUpDown, size: 16, color: c.muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (hint != null) Padding(padding: const EdgeInsetsDirectional.only(start: 4, top: 6), child: T(hint!, muted: true, size: 13)),
      ],
    );
  }
}

class _Wheel extends StatefulWidget {
  const _Wheel({required this.title, required this.labels, required this.start, required this.onDone});

  final String title;
  final List<String> labels;
  final int start;
  final ValueChanged<int> onDone;

  @override
  State<_Wheel> createState() => _WheelState();
}

class _WheelState extends State<_Wheel> {
  late int _index = widget.start;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
          child: Row(
            children: [
              Expanded(child: T(widget.title, size: 18, weight: FontWeight.w700)),
              TextButton(
                onPressed: () => widget.onDone(_index),
                child: T('تم', size: 17, weight: FontWeight.w700, color: c.accentText),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 216,
          child: CupertinoPicker(
            scrollController: FixedExtentScrollController(initialItem: widget.start),
            itemExtent: 40,
            onSelectedItemChanged: (i) {
              HapticFeedback.selectionClick();
              _index = i;
            },
            children: [for (final l in widget.labels) Center(child: T(l, size: 19))],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

/// A field's name, with a red «*» when it must be filled.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, this.required = false});

  final String text;
  final bool required;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (!required) return T(text, weight: FontWeight.w600, size: 14);
    return Semantics(
      label: '$text، مطلوب',
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: text),
            TextSpan(
              text: ' *',
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w600, fontSize: 14, color: c.ink),
      ),
    );
  }
}

/// A field's placeholder on one line, read whole: a little smaller on a
/// narrow phone or with large text, never cut short.
class Hint extends StatelessWidget {
  const Hint(this.text, {super.key, this.style, this.color, this.ltr = false});

  final String text;
  final TextStyle? style;
  final Color? color;

  /// A link or a number, read from the left as it will be typed.
  final bool ltr;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: ltr ? TextDirection.ltr : Directionality.of(context),
    child: Whole(
      alignment: AlignmentDirectional.centerStart,
      Text(
        text,
        maxLines: 1,
        style: TextStyle(fontFamily: Fonts.text, fontSize: 16).merge(style).copyWith(color: color ?? context.colors.faint),
      ),
    ),
  );
}
