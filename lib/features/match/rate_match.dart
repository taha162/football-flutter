import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/match_detail.dart';
import '../../data/rating.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/bits.dart';
import '../../ui/form.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/person.dart';

const _amber = Color(0xFFF5B301);

/// Five stars to choose from: a tap on one, or a finger drawn across them.
class Stars extends StatelessWidget {
  const Stars({super.key, required this.label, required this.value, required this.onChanged, this.size = 34, this.gap = 6, this.showLabel = true});

  /// What is being rated: written above the stars, or only read out.
  final String label;
  final bool showLabel;
  final int value;
  final ValueChanged<int> onChanged;
  final double size, gap;

  void _pick(int n) {
    if (n == value) return;
    HapticFeedback.selectionClick();
    onChanged(n);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final still = MediaQuery.disableAnimationsOf(context);
    final cell = size + gap;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final stars = GestureDetector(
      onHorizontalDragUpdate: (d) {
        final from = rtl ? cell * 5 - d.localPosition.dx : d.localPosition.dx;
        _pick((from / cell).ceil().clamp(1, 5));
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var n = 1; n <= 5; n++)
            Semantics(
              button: true,
              inMutuallyExclusiveGroup: true,
              checked: n == value,
              label: '$n من 5',
              excludeSemantics: true,
              onTap: () => _pick(n),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _pick(n),
                child: SizedBox(
                  width: cell,
                  // As tall as a finger needs, whatever the star's size.
                  height: size < 26 ? 36 : 44,
                  child: Center(
                    // They fill one after another, up to the chosen one.
                    child: AnimatedSwitcher(
                      duration: still ? Duration.zero : Duration(milliseconds: 160 + 45 * n),
                      switchInCurve: Interval((n - 1) * 0.12, 1),
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, t) => ScaleTransition(
                        scale: t.drive(Tween<double>(begin: 0.55, end: 1).chain(CurveTween(curve: Curves.easeOutBack))),
                        child: FadeTransition(opacity: t, child: child),
                      ),
                      child: n <= value
                          ? Icon(PhFill.star, key: const ValueKey(true), size: size, color: _amber)
                          : Icon(PhRegular.star, key: const ValueKey(false), size: size, color: c.muted.withValues(alpha: 0.75)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      value: value == 0 ? '' : '$value من 5',
      child: showLabel
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(child: T(label, weight: FontWeight.w600)),
                stars,
              ],
            )
          : stars,
    );
  }
}

/// Rating a match on its own page, while something is left to rate.
class RateSection extends StatelessWidget {
  const RateSection({super.key, required this.rating});

  final MatchRating rating;

  @override
  Widget build(BuildContext context) => Section(
    title: st('review.title'),
    children: [
      T(st('review.hint'), muted: true, size: 14),
      Panel(
        padding: const EdgeInsets.symmetric(vertical: 4),
        children: [RateMatch(rating: rating, first: 4)],
      ),
    ],
  );
}

/// The same, over the page once the match has ended (features/match/rate_prompt.dart).
Future<void> showRateSheet(BuildContext context, MatchRating rating) {
  final router = GoRouter.of(context);
  return showSheet<void>(
    context,
    title: st('review.promptTitle'),
    builder: (sheet) => _RateSheet(
      rating: rating,
      onOpen: (route) {
        Navigator.of(sheet).pop();
        router.push(route);
      },
    ),
    // Under the list, however many played: later is always one tap away.
    footer: (sheet) => Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 6, 12, 8),
      child: Row(
        children: [
          Expanded(child: T(st('review.hint'), muted: true, size: 12)),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => Navigator.of(sheet).pop(),
            child: T(st('review.later'), weight: FontWeight.w700, color: sheet.colors.ink),
          ),
        ],
      ),
    ),
  );
}

class _RateSheet extends StatelessWidget {
  const _RateSheet({required this.rating, required this.onOpen});

  final MatchRating rating;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 6), child: T('${rating.title}، ${formatDateTime(rating.startsAt)}', muted: true, size: 14)),
      RateMatch(
        rating: rating,
        onOpen: onOpen,
        // The thanks stay a moment, then the sheet goes by itself.
        onAllDone: () => Future<void>.delayed(const Duration(milliseconds: 1700), () {
          if (context.mounted && (ModalRoute.of(context)?.isCurrent ?? false)) Navigator.of(context).pop();
        }),
      ),
    ],
  );
}

/// The venue and everyone who played, each with their stars. One tap on the
/// stars under a name rates the whole of it; the parts open under it, to
/// change one before sending. What was sent stays in the list, ticked.
class RateMatch extends StatefulWidget {
  const RateMatch({super.key, required this.rating, this.first, this.onAllDone, this.onOpen});

  final MatchRating rating;

  /// How many to show before a button for the rest (all of them without it).
  final int? first;
  final VoidCallback? onAllDone;

  /// Opens the page of a name pressed (from a sheet, which closes first).
  final ValueChanged<String>? onOpen;

  @override
  State<RateMatch> createState() => _RateMatchState();
}

class _RateMatchState extends State<RateMatch> {
  /// Sent from here: the stars given (0: it was rated already).
  final _sent = <String, int>{};

  /// Whoever is left to rate first; nobody moves while they are being rated.
  late final _order = [
    for (final s in widget.rating.subjects)
      if (!widget.rating.done.contains(s.id)) s.id,
    for (final s in widget.rating.subjects)
      if (widget.rating.done.contains(s.id)) s.id,
  ];
  bool _all = false;

  List<RatingSubject> get _subjects {
    final byId = {for (final s in widget.rating.subjects) s.id: s};
    return [
      for (final id in _order) ?byId[id],
      for (final s in widget.rating.subjects)
        if (!_order.contains(s.id)) s,
    ];
  }

  void _onSent(String id, int stars) {
    if (!mounted) return;
    setState(() => _sent[id] = stars);
    if (widget.rating.left(_sent.keys.toSet()) == 0) widget.onAllDone?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final left = widget.rating.left(_sent.keys.toSet());
    final subjects = _subjects;
    final first = widget.first ?? subjects.length;
    // A button for one more name would take that name's place.
    final shown = _all || subjects.length <= first + 1 ? subjects.length : first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, s) in subjects.take(shown).indexed) ...[
          if (i > 0) Divider(height: 1, thickness: 0.5, indent: 72, color: c.line),
          _RateRow(
            key: ValueKey(s.id),
            matchId: widget.rating.matchId,
            subject: s,
            done: _sent.containsKey(s.id) || widget.rating.done.contains(s.id),
            given: _sent[s.id] ?? 0,
            onSent: (stars) => _onSent(s.id, stars),
            onOpen: widget.onOpen,
          ),
        ],
        if (shown < subjects.length) ...[
          Divider(height: 1, thickness: 0.5, indent: 72, color: c.line),
          Tap(
            onTap: () => setState(() => _all = true),
            depth: 0.99,
            label: st('review.showRest', {'count': subjects.length - shown}),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: T(st('review.showRest', {'count': subjects.length - shown}), weight: FontWeight.w700, color: c.accentText),
                  ),
                  const SizedBox(width: 6),
                  Icon(PhBold.caretDown, size: 14, color: c.accentText),
                ],
              ),
            ),
          ),
        ],
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: left > 0
              ? const SizedBox(width: double.infinity)
              : Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(PhFill.checkCircle, size: 22, color: c.accentText),
                        const SizedBox(width: 8),
                        Flexible(
                          child: T(st('review.thanks'), weight: FontWeight.w700, color: c.accentText),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _RateRow extends StatefulWidget {
  const _RateRow({
    super.key,
    required this.matchId,
    required this.subject,
    required this.done,
    required this.given,
    required this.onSent,
    required this.onOpen,
  });

  final String matchId;
  final RatingSubject subject;
  final bool done;
  final int given;
  final ValueChanged<int> onSent;
  final ValueChanged<String>? onOpen;

  @override
  State<_RateRow> createState() => _RateRowState();
}

class _RateRowState extends State<_RateRow> {
  var _parts = <String, int>{};
  int _overall = 0;
  final _comment = TextEditingController();
  bool _writing = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  void _rateAll(int n) {
    final opens = _overall == 0;
    setState(() {
      _overall = n;
      _parts = {for (final p in widget.subject.parts) p: n};
    });
    if (opens) _show();
  }

  /// What opened under the stars, its button too, brought into sight.
  Future<void> _show() async {
    final still = MediaQuery.disableAnimationsOf(context);
    await Future<void>.delayed(still ? const Duration(milliseconds: 40) : const Duration(milliseconds: 320));
    if (!mounted) return;
    await Scrollable.ensureVisible(
      context,
      duration: still ? Duration.zero : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  void _ratePart(String part, int n) => setState(() {
    _parts = {..._parts, part: n};
    _overall = (_parts.values.fold(0, (sum, v) => sum + v) / _parts.length).round();
  });

  Future<void> _send() async {
    final s = widget.subject;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final comment = _comment.text.trim();
      if (s.venue) {
        await MatchActions.rateVenue(s.id, _overall, matchId: widget.matchId, comment: comment);
      } else {
        await MatchActions.ratePlayer(widget.matchId, s.id, _parts, comment);
      }
      HapticFeedback.mediumImpact();
      widget.onSent(_overall);
    } catch (e) {
      final code = dbCode(e);
      // Rated already (another phone, or a page kept from before): it is done all the same.
      if (code == 'already_reviewed') {
        widget.onSent(0);
      } else if (mounted) {
        setState(() => _error = errorText(code));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = widget.subject;
    final open = _overall > 0 && !widget.done;
    final head = Row(
      children: [
        if (s.venue)
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: c.accent.withValues(alpha: 0.15), shape: BoxShape.circle),
            child: Icon(PhFill.court, size: 24, color: c.accentText),
          )
        else
          Avatar(name: s.name, url: publicUrl('avatars', s.avatar), size: 44),
        const SizedBox(width: 12),
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              T(s.name, size: 16, weight: FontWeight.w700, maxLines: 2),
              if (s.organizer) Tag(st('roster.organizer'), tone: c.accentText),
            ],
          ),
        ),
      ],
    );
    final openPage = widget.onOpen;
    final route = s.venue ? '/venue/${s.id}' : '/player/${s.id}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (openPage != null || s.venue)
            Tap(onTap: () => openPage != null ? openPage(route) : context.push(route), depth: 0.99, label: s.venue ? s.name : 'صفحة ${s.name}', child: head)
          else
            PersonTap(id: s.id, name: s.name, depth: 0.99, child: head),
          // Under the name, clear of the picture.
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 53),
            child: widget.done
                ? Padding(
                    padding: const EdgeInsetsDirectional.only(start: 3, top: 4, bottom: 6),
                    child: Row(
                      children: [
                        Icon(PhFill.checkCircle, size: 18, color: c.success),
                        const SizedBox(width: 6),
                        Flexible(
                          child: T(st('review.rated'), size: 14, weight: FontWeight.w600, color: c.success, maxLines: 1),
                        ),
                        if (widget.given > 0) ...[
                          const SizedBox(width: 10),
                          T('${widget.given}', size: 14, weight: FontWeight.w700, color: c.muted),
                          const SizedBox(width: 3),
                          const Icon(PhFill.star, size: 14, color: _amber),
                        ],
                      ],
                    ),
                  )
                : Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Stars(label: st('review.venueTitle', {'name': s.name}), showLabel: false, size: 30, gap: 8, value: _overall, onChanged: _rateAll),
                    ),
                  ),
          ),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: open ? _details(c, s) : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _details(Palette c, RatingSubject s) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s.parts.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: ShapeDecoration(
              color: c.surface2,
              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(16)),
            ),
            child: Column(
              children: [
                for (final p in s.parts)
                  Row(
                    children: [
                      Expanded(child: ExcludeSemantics(child: T(st('review.$p'), size: 14))),
                      const SizedBox(width: 8),
                      Stars(label: st('review.$p'), showLabel: false, size: 20, gap: 8, value: _parts[p] ?? 0, onChanged: (n) => _ratePart(p, n)),
                    ],
                  ),
              ],
            ),
          ),
        if (_writing) ...[
          const SizedBox(height: 12),
          Field(label: st('review.comment'), placeholder: st('review.commentPlaceholder'), controller: _comment, lines: 3, maxLength: 500, autofocus: true),
        ],
        if (_error != null) ...[const SizedBox(height: 12), Notice(_error!)],
        if (_writing)
          const SizedBox(height: 12)
        else
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => setState(() => _writing = true),
              icon: Icon(PhRegular.chatCircleText, size: 18, color: c.accentText),
              label: T(st('review.addComment'), size: 14, weight: FontWeight.w600, color: c.accentText),
            ),
          ),
        PrimaryButton(label: st('review.submit'), busy: _busy, onPressed: _send),
      ],
    ),
  );
}
