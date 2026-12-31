import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/calls.dart';
import '../../core/peer_link.dart';
import '../../core/texts.dart';
import '../../core/theme.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';

String _clock(int seconds) => '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

/// The call over every screen: ringing, calling, talking (with its time,
/// mute, speaker and hang up), or minimized to a glass pill at the top while
/// the member uses the app; how it ended, for a moment. In a group's call,
/// everyone on it.
class CallOverlay extends ConsumerStatefulWidget {
  const CallOverlay({super.key});

  @override
  ConsumerState<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends ConsumerState<CallOverlay> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final call = ref.watch(callProvider);
    // The talk time moves every second.
    if (call.phase == CallPhase.active && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    } else if (call.phase != CallPhase.active && _tick != null) {
      _tick?.cancel();
      _tick = null;
    }
    if (call.phase == CallPhase.idle) return const SizedBox.shrink();
    final seconds = call.connectedAt == null ? 0 : DateTime.now().difference(call.connectedAt!).inSeconds;
    final group = call.group;
    // In a group's call, once there is someone to show besides the group itself.
    final people = group == null || call.phase == CallPhase.incoming || call.phase == CallPhase.ended ? const <CallPerson>[] : group.people;
    final status = switch (call.phase) {
      CallPhase.incoming => group == null ? st('calls.incoming') : (group.by == null ? st('calls.groupCall') : st('calls.groupIncoming', {'name': group.by})),
      CallPhase.outgoing => call.ringing ? st(group == null ? 'calls.ringing' : 'calls.groupRinging') : st('calls.calling'),
      CallPhase.connecting => st('calls.connecting'),
      CallPhase.active => call.reconnecting ? st('calls.reconnecting') : _clock(seconds),
      CallPhase.ended =>
        call.note == CallNote.ended && call.durationAtEnd != null
            ? '${st('calls.note.ended')} · ${_clock(call.durationAtEnd!)}'
            : st('calls.note.${call.note?.name ?? 'ended'}'),
      CallPhase.idle => '',
    };
    final known = group == null ? call.peer?.name ?? '' : group.title;
    final name = known.trim().isEmpty ? st(group == null ? 'calls.someone' : 'calls.groupCall') : known;

    if (call.minimized && call.phase != CallPhase.incoming && call.phase != CallPhase.ended) {
      return Positioned(
        top: MediaQuery.paddingOf(context).top + 6,
        left: 16,
        right: 16,
        child: Center(
          child: Semantics(
            button: true,
            label: st('calls.expand'),
            child: Tap(
              onTap: () => call.setMinimized(false),
              child: LiquidGlass(
                radius: null,
                tint: const Color(0xFF1F9D55),
                tintStrength: 0.92,
                interactive: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(PhFill.phone, size: 16, color: Colors.white),
                      const SizedBox(width: 8),
                      Flexible(
                        child: T('${st('calls.inCall')} · $name · $status', size: 13, weight: FontWeight.w700, color: Colors.white, maxLines: 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Positioned.fill(
      child: Material(
        color: Colors.transparent,
        child: DecoratedBox(
          // Night on the pitch: a deep emerald glow behind the caller.
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.25),
              radius: 1.1,
              colors: [Color(0xFF1F6B3A), Color(0xFF0E2419), Color(0xFF050A07)],
              stops: [0, 0.55, 1],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: AlignmentDirectional.topStart,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: call.phase == CallPhase.incoming || call.phase == CallPhase.ended
                        ? const SizedBox(height: 44)
                        : GlassIconButton(icon: PhBold.caretDown, label: st('calls.minimize'), onDark: true, onTap: () => call.setMinimized(true)),
                  ),
                ),
                if (people.isEmpty) ...[
                  const Spacer(),
                  _PulseRings(
                    active: call.phase == CallPhase.incoming || call.phase == CallPhase.outgoing || call.phase == CallPhase.connecting,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white.withValues(alpha: 0.25), width: 2),
                      ),
                      child: group != null && group.photoUrl == null
                          ? Container(
                              width: 112,
                              height: 112,
                              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), shape: BoxShape.circle),
                              child: const Icon(PhFill.usersThree, size: 50, color: Colors.white),
                            )
                          : Avatar(name: name, url: group == null ? call.peer?.avatarUrl : group.photoUrl, size: 112),
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
                T(name, size: 26, weight: FontWeight.w700, color: Colors.white, align: TextAlign.center, maxLines: 2),
                const SizedBox(height: 6),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    status,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontFamily: Fonts.score, fontFeatures: Fonts.tabular, fontSize: 20, color: Colors.white.withValues(alpha: 0.8)),
                  ),
                ),
                if (people.isEmpty)
                  const Spacer(flex: 2)
                else
                  Expanded(
                    child: _People(people: people, talking: call.talking, muted: call.muted),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                  child: switch (call.phase) {
                    CallPhase.incoming => Row(
                      children: [
                        Expanded(
                          child: _Round(icon: PhFill.phoneX, label: st('calls.decline'), color: const Color(0xFFD64545), onTap: call.decline),
                        ),
                        Expanded(
                          child: _Round(icon: PhFill.phone, label: st('calls.accept'), color: const Color(0xFF1F9D55), onTap: call.accept),
                        ),
                      ],
                    ),
                    CallPhase.ended => _Round(icon: PhBold.x, label: st('calls.close'), onTap: call.dismiss),
                    _ => Row(
                      children: [
                        Expanded(
                          child: _Round(
                            icon: call.muted ? PhFill.microphoneSlash : PhFill.microphone,
                            label: call.muted ? st('calls.unmute') : st('calls.mute'),
                            on: call.muted,
                            onTap: call.toggleMute,
                          ),
                        ),
                        Expanded(
                          child: _Round(icon: PhFill.phoneX, label: st('calls.hangUp'), color: const Color(0xFFD64545), onTap: call.hangUp),
                        ),
                        Expanded(
                          child: _Round(
                            icon: call.speaker ? PhFill.speakerHigh : PhFill.ear,
                            label: call.speaker ? st('calls.speaker') : st('calls.earpiece'),
                            on: call.speaker,
                            onTap: call.toggleSpeaker,
                          ),
                        ),
                      ],
                    ),
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Everyone on a group's call: a lime ring around who is speaking, a crossed
/// microphone on who is muted, and a word under who is still ringing or whose
/// connection is being made (again).
class _People extends StatelessWidget {
  const _People({required this.people, required this.talking, required this.muted});

  final List<CallPerson> people;
  final Set<String> talking;

  /// This member's own microphone.
  final bool muted;

  @override
  Widget build(BuildContext context) {
    // Those on it first, this member last among them; the ones still ringing after.
    int order(CallPerson p) => !p.joined ? 2 : (p.me ? 1 : 0);
    final list = [
      for (final at in const [0, 1, 2]) ...people.where((p) => order(p) == at),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = list.length > 4 ? 3 : 2;
        final width = box.maxWidth.clamp(0.0, 440.0) - 32;
        final small = list.length > 6 || box.maxHeight < 330;
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Semantics(
              container: true,
              label: st('calls.people'),
              child: SizedBox(
                width: width,
                child: Wrap(
                  alignment: WrapAlignment.center,
                  runSpacing: 18,
                  children: [
                    for (final p in list)
                      SizedBox(
                        key: ValueKey(p.id),
                        width: width / columns,
                        child: _Person(person: p, speaking: talking.contains(p.id), muted: p.me ? muted : p.muted, size: small ? 58 : 76),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({required this.person, required this.speaking, required this.muted, required this.size});

  final CallPerson person;
  final bool speaking, muted;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = person;
    final word = p.me
        ? null
        : !p.joined
        ? st('calls.personRinging')
        : switch (p.link) {
            LinkState.connected => null,
            LinkState.reconnecting => st('calls.personReconnecting'),
            _ => st('calls.personConnecting'),
          };
    final name = p.name.trim().isEmpty ? st('calls.someone') : p.name;
    return Semantics(
      container: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: speaking ? const Color(0xFFB8F23F) : Colors.white.withValues(alpha: 0.14), width: 3),
                ),
                child: Opacity(
                  opacity: word == null ? 1 : 0.5,
                  child: ExcludeSemantics(
                    child: Avatar(name: name, url: p.avatarUrl, size: size),
                  ),
                ),
              ),
              if (p.joined && muted)
                PositionedDirectional(
                  bottom: -2,
                  end: -2,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: const Color(0xFF22302A),
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFF0E2419), width: 2),
                    ),
                    child: Icon(PhFill.microphoneSlash, size: 14, color: Colors.white, semanticLabel: st('calls.personMuted')),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: T(p.me ? st('calls.you') : name, size: 14, weight: FontWeight.w600, color: Colors.white, align: TextAlign.center, maxLines: 1),
          ),
          if (word != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: T(word, size: 12, color: Colors.white.withValues(alpha: 0.65), align: TextAlign.center, maxLines: 1),
            ),
        ],
      ),
    );
  }
}

/// A round glass button of the call screen, with its name under it.
class _Round extends StatelessWidget {
  const _Round({required this.icon, required this.label, required this.onTap, this.color, this.on = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final bool on;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: Tap(
      onTap: onTap,
      haptic: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 72,
            child: LiquidGlass(
              radius: null,
              onDark: color == null && !on,
              tint: color ?? (on ? Colors.white : null),
              tintStrength: 0.92,
              interactive: true,
              child: Center(child: Icon(icon, size: 30, color: on && color == null ? const Color(0xFF0A0E0B) : Colors.white)),
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: T(label, size: 13, weight: FontWeight.w600, color: Colors.white, maxLines: 1),
          ),
        ],
      ),
    ),
  );
}

/// Rings of lime light spreading from the photo while the call rings.
class _PulseRings extends StatefulWidget {
  const _PulseRings({required this.child, required this.active});

  final Widget child;
  final bool active;

  @override
  State<_PulseRings> createState() => _PulseRingsState();
}

class _PulseRingsState extends State<_PulseRings> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_PulseRings old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final run = widget.active && !MediaQuery.of(context).disableAnimations;
    if (run && !_c.isAnimating) _c.repeat();
    if (!run && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The rings spread past the photo without taking room in the layout.
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        if (widget.active)
          Positioned.fill(
            child: OverflowBox(
              maxWidth: 220,
              maxHeight: 220,
              child: AnimatedBuilder(
                animation: _c,
                builder: (context, _) => Stack(
                  alignment: Alignment.center,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Builder(
                        builder: (context) {
                          final t = (_c.value + i / 3) % 1;
                          return Container(
                            width: 124 + 96 * t,
                            height: 124 + 96 * t,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: const Color(0xFFBFF53B).withValues(alpha: 0.35 * (1 - t)), width: 2),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
        widget.child,
      ],
    );
  }
}
