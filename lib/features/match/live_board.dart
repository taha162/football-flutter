import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../data/live_match.dart';
import '../../data/match_detail.dart';
import '../../data/repository.dart' show dbCode, publicUrl;
import '../../ui/bits.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/person.dart';
import '../../ui/score.dart';

/// The score while the match is played (migration 0073). Everyone in it sees
/// each goal as it comes; its organizer adds one with a tap, then says who
/// scored it, or skips that. Beside a pitch with a poor network a goal still
/// shows at once, and is sent as soon as it can be (LiveKeeper).
class LiveBoard extends StatefulWidget {
  const LiveBoard({super.key, required this.page, required this.home, required this.away, required this.onChanged});

  final MatchPage page;
  final String home, away;

  /// The match itself changed (kick-off, the final whistle): read it again.
  final Future<void> Function() onChanged;

  @override
  State<LiveBoard> createState() => _LiveBoardState();
}

class _LiveBoardState extends State<LiveBoard> {
  late LiveKeeper _keeper = LiveKeeper(widget.page.match.id, widget.page.live);
  bool _busy = false;
  String? _error;

  @override
  void didUpdateWidget(LiveBoard old) {
    super.didUpdateWidget(old);
    final live = widget.page.live;
    if (old.page.match.id != widget.page.match.id) {
      _keeper.dispose();
      _keeper = LiveKeeper(widget.page.match.id, live);
    } else if (!identical(old.page.live, live)) {
      // Not while this build is under way.
      WidgetsBinding.instance.addPostFrameCallback((_) => _keeper.read(live));
    }
  }

  @override
  void dispose() {
    _keeper.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _keeper.read(await LiveMatchApi.start(widget.page.match.id));
      HapticFeedback.mediumImpact();
      await widget.onChanged();
    } catch (e) {
      HapticFeedback.heavyImpact();
      _error = dbCode(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _goal(String side) async {
    HapticFeedback.mediumImpact();
    final goal = _keeper.add(side);
    final players = _players(side);
    if (players.isEmpty) return;
    final by = await showSheet<Person>(
      context,
      title: st('live.who'),
      builder: (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final p in players) _PersonOption(person: p, onTap: () => Navigator.pop(sheet, p))],
      ),
      footer: (sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        child: WideButton(icon: PhBold.caretLeft, label: st('live.skip'), onTap: () => Navigator.pop(sheet)),
      ),
    );
    if (by != null) _keeper.name(goal, by.id, by.name);
  }

  /// Who may have scored: that side's players when the sides are known, else everyone in it.
  List<Person> _players(String side) {
    final inIt = widget.page.roster.where((r) => r.status == 'confirmed' && r.person.name.isNotEmpty).toList();
    final theirs = inIt.where((r) => r.teamSide == side).toList();
    return [for (final r in theirs.isEmpty ? inIt : theirs) r.person];
  }

  Future<void> _finish() async {
    final live = _keeper.live;
    if (live == null) return;
    final ok = await confirmDialog(
      context,
      title: st('live.finish'),
      body: st('live.finishAsk', {'home': live.home, 'away': live.away}),
      confirm: st('live.finishYes'),
      cancel: st('live.finishNo'),
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Every goal first: the result is what the database has counted.
      if (!_keeper.settled && !await _keeper.flush() && !_keeper.settled) {
        _error = 'network';
      } else {
        await LiveMatchApi.finish(widget.page.match.id);
        HapticFeedback.heavyImpact();
        await widget.onChanged();
      }
    } catch (e) {
      _error = dbCode(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final keeps = widget.page.isOrganizer;
    return ListenableBuilder(
      listenable: _keeper,
      builder: (context, _) {
        final live = _keeper.live;
        final error = _error ?? _keeper.error;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null) ...[Notice(errorText(error)), const SizedBox(height: 10)],
            if (live == null)
              _StartCard(busy: _busy, onStart: _start)
            else
              LiveBoardView(
                live: live,
                home: widget.home,
                away: widget.away,
                startsAt: DateTime.parse(widget.page.match.startsAt),
                endsAt: DateTime.parse(widget.page.match.endsAt),
                offline: _keeper.offline,
                busy: _busy,
                onGoal: keeps ? _goal : null,
                onUndo: keeps ? (g) => _keeper.undo(g.id) : null,
                onFinish: keeps ? _finish : null,
              ),
          ],
        );
      },
    );
  }
}

class _PersonOption extends StatelessWidget {
  const _PersonOption({required this.person, required this.onTap});

  final Person person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap,
    label: person.name,
    depth: 0.985,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        children: [
          Avatar(name: person.name, url: publicUrl('avatars', person.avatarPath), size: 40),
          const SizedBox(width: 12),
          Expanded(child: T(person.name, size: 16, weight: FontWeight.w600, maxLines: 1)),
        ],
      ),
    ),
  );
}

/// Before kick-off's first tap: what keeping the score does, and its button.
class _StartCard extends StatelessWidget {
  const _StartCard({required this.busy, required this.onStart});

  final bool busy;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => Panel(
    children: [
      T(st('live.title'), size: 17, weight: FontWeight.w700),
      T(st('live.startHint'), muted: true),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: SmallButton(icon: PhBold.play, label: st('live.start'), tone: ButtonTone.accent, busy: busy, onTap: onStart),
      ),
    ],
  );
}

const _board = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF0F3A1F), Color(0xFF06120B)]);

/// The board itself, on the night pitch: the clock, each side's goals with
/// their button, and the goals one by one.
class LiveBoardView extends StatelessWidget {
  const LiveBoardView({
    super.key,
    required this.live,
    required this.home,
    required this.away,
    required this.startsAt,
    required this.endsAt,
    this.offline = false,
    this.busy = false,
    this.onGoal,
    this.onUndo,
    this.onFinish,
    this.now,
  });

  final LiveMatch live;
  final String home, away;
  final DateTime startsAt, endsAt;
  final bool offline, busy;
  final void Function(String side)? onGoal;
  final void Function(LiveGoal goal)? onUndo;
  final VoidCallback? onFinish;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const pale = Color(0xBFFFFFFF);
    Widget name(String s) => T(s, weight: FontWeight.w700, color: pale, align: TextAlign.center, maxLines: 2);
    Widget goals(int n, bool leads) => Center(
      child: _Bump(
        value: n,
        child: ScoreFigure(n, size: 72, color: leads ? c.accent : Colors.white),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      decoration: const BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(24)), gradient: _board),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _LiveDot(),
              const SizedBox(width: 8),
              Expanded(
                child: T(st('live.title'), size: 15, weight: FontWeight.w700, color: Colors.white, maxLines: 1),
              ),
              MatchClock(startsAt: startsAt, endsAt: endsAt, now: now),
            ],
          ),
          const SizedBox(height: 14),
          Semantics(
            liveRegion: true,
            label: '$home ${live.home}، $away ${live.away}',
            excludeSemantics: true,
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: name(home)),
                    const SizedBox(width: 16),
                    Expanded(child: name(away)),
                  ],
                ),
                Row(
                  children: [
                    Expanded(child: goals(live.home, live.home > live.away)),
                    Container(
                      width: 16,
                      height: 5,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(3)),
                    ),
                    Expanded(child: goals(live.away, live.away > live.home)),
                  ],
                ),
              ],
            ),
          ),
          if (onGoal != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _GoalButton(team: home, onTap: busy ? null : () => onGoal!('home')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _GoalButton(team: away, onTap: busy ? null : () => onGoal!('away')),
                ),
              ],
            ),
          ],
          if (offline)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: T('الشبكة ضعيفة. الأهداف محفوظة هنا وتُرسل تلقائياً.', size: 13, color: pale, align: TextAlign.center),
            ),
          if (live.goals.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(color: Colors.white.withValues(alpha: 0.1), height: 1),
            const SizedBox(height: 6),
            for (final g in live.goals.reversed)
              _GoalLine(key: ValueKey(g.id), goal: g, team: g.side == 'home' ? home : away, onUndo: onUndo == null || busy ? null : () => onUndo!(g)),
          ],
          if (onFinish != null) ...[
            const SizedBox(height: 14),
            Align(
              child: _DarkButton(icon: PhBold.flagCheckered, label: st('live.finish'), busy: busy, onTap: onFinish!),
            ),
          ],
        ],
      ),
    );
  }
}

/// A goal for one side: big enough for a thumb, beside the pitch.
class _GoalButton extends StatelessWidget {
  const _GoalButton({required this.team, required this.onTap});

  final String team;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      onTap: onTap,
      label: st('live.addFor', {'team': team}),
      child: ExcludeSemantics(
        child: Container(
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(18)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(PhBold.plus, size: 18, color: c.accentInk),
              const SizedBox(width: 6),
              Flexible(
                child: T(st('live.goal'), size: 17, weight: FontWeight.w700, color: c.accentInk, maxLines: 1),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DarkButton extends StatelessWidget {
  const _DarkButton({required this.icon, required this.label, required this.busy, required this.onTap});

  final IconData icon;
  final String label;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: busy ? null : onTap,
    label: label,
    child: ExcludeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            else
              Icon(icon, size: 18, color: Colors.white),
            const SizedBox(width: 8),
            Flexible(
              child: T(label, weight: FontWeight.w700, color: Colors.white, maxLines: 1),
            ),
          ],
        ),
      ),
    ),
  );
}

class _GoalLine extends StatelessWidget {
  const _GoalLine({super.key, required this.goal, required this.team, this.onUndo});

  final LiveGoal goal;
  final String team;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final row = Row(
      children: [
        SizedBox(
          width: 38,
          child: goal.minute == 0
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Icon(PhBold.clock, size: 14, color: Colors.white.withValues(alpha: 0.45)),
                )
              : Text(
                  "${goal.minute}'",
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: 15, color: c.accent),
                ),
        ),
        const SizedBox(width: 10),
        Icon(PhFill.soccerBall, size: 15, color: Colors.white.withValues(alpha: 0.8)),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: goal.scorer ?? st('live.goal'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                ),
                TextSpan(
                  text: '  $team',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
                ),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontFamily: Fonts.text, fontSize: 15),
          ),
        ),
        if (onUndo != null)
          Tap(
            onTap: onUndo,
            haptic: true,
            label: st('live.undo', {'name': goal.scorer ?? team}),
            child: SizedBox.square(dimension: 44, child: Icon(PhBold.arrowCounterClockwise, size: 17, color: Colors.white.withValues(alpha: 0.7))),
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: onUndo == null ? 7 : 0),
      child: goal.scorerId == null || onUndo != null ? row : PersonTap(id: goal.scorerId!, name: goal.scorer ?? '', child: row),
    );
  }
}

/// The figure jumps a little when it changes.
class _Bump extends StatefulWidget {
  const _Bump({required this.value, required this.child});

  final int value;
  final Widget child;

  @override
  State<_Bump> createState() => _BumpState();
}

class _BumpState extends State<_Bump> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), value: 1);

  @override
  void didUpdateWidget(_Bump old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !MediaQuery.disableAnimationsOf(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScaleTransition(
    scale: TweenSequence([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.22).chain(CurveTween(curve: Curves.easeOutCubic)), weight: 35),
      TweenSequenceItem(tween: Tween(begin: 1.22, end: 1.0).chain(CurveTween(curve: Curves.easeInOutCubic)), weight: 65),
    ]).animate(_c),
    child: widget.child,
  );
}

class _LiveDot extends StatefulWidget {
  const _LiveDot();

  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c
        ..stop()
        ..value = 0;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 1.0, end: 0.35).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
    child: Container(
      width: 9,
      height: 9,
      decoration: const BoxDecoration(color: Color(0xFFFF5A52), shape: BoxShape.circle),
    ),
  );
}

/// The match's clock from its kick-off time: 34:07, and the full time once it is up.
class MatchClock extends StatefulWidget {
  const MatchClock({super.key, required this.startsAt, required this.endsAt, this.now, this.size = 20});

  final DateTime startsAt, endsAt;
  final DateTime Function()? now;
  final double size;

  static String read(DateTime startsAt, DateTime endsAt, DateTime now) {
    final whole = endsAt.difference(startsAt);
    var run = now.difference(startsAt);
    if (run.isNegative) run = Duration.zero;
    if (run > whole) run = whole;
    return '${run.inMinutes.toString().padLeft(2, '0')}:${(run.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  State<MatchClock> createState() => _MatchClockState();
}

class _MatchClockState extends State<MatchClock> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    MatchClock.read(widget.startsAt, widget.endsAt, (widget.now ?? DateTime.now)()),
    textDirection: TextDirection.ltr,
    style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontWeight: FontWeight.w700, fontSize: widget.size, color: context.colors.accent),
  );
}
