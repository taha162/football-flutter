import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:video_player/video_player.dart';

import '../core/audio_focus.dart';
import '../core/theme.dart';
import 'glass.dart';
import 'icons.dart';
import 'kit.dart';
import 'phone_bars.dart';

/// What the player shows: where it is, how long, playing or not.
@immutable
class VideoPlayback {
  const VideoPlayback({
    this.ready = false,
    this.playing = false,
    this.buffering = true,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.aspect = 16 / 9,
  });

  final bool ready, playing, buffering;
  final Duration position, duration;
  final double aspect;

  /// Some files state a length shorter than they play: never less than where it is.
  Duration get total => position > duration ? position : duration;

  VideoPlayback copy({bool? ready, bool? playing, bool? buffering, Duration? position, Duration? duration, double? aspect}) => VideoPlayback(
    ready: ready ?? this.ready,
    playing: playing ?? this.playing,
    buffering: buffering ?? this.buffering,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    aspect: aspect ?? this.aspect,
  );
}

/// The engine under the player. On Android, libmpv (media_kit): it plays
/// what the phone's own decoder can't (an iPhone's HEVC). On iPhone, the
/// system's player, which also shares the sound with a call in progress.
abstract class VideoEngine {
  final state = ValueNotifier(const VideoPlayback());

  /// True once the video plays; false when this link can't be played.
  Future<bool> open(String url);
  Widget view();
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration to);
  Future<void> dispose();
}

class _MpvEngine extends VideoEngine {
  final _player = mk.Player();
  late final _video = mkv.VideoController(_player);
  final _subs = <StreamSubscription<Object?>>[];

  @override
  Future<bool> open(String url) async {
    final first = Completer<bool>();
    void done(bool ok) => first.isCompleted ? null : first.complete(ok);
    _subs.addAll([
      _player.stream.playing.listen((v) => state.value = state.value.copy(playing: v)),
      _player.stream.buffering.listen((v) => state.value = state.value.copy(buffering: v)),
      _player.stream.position.listen((v) => state.value = state.value.copy(position: v)),
      _player.stream.duration.listen((v) {
        state.value = state.value.copy(duration: v);
        if (v > Duration.zero) done(true);
      }),
      _player.stream.width.listen((w) {
        final h = _player.state.height;
        if (w != null && h != null && w > 0 && h > 0) state.value = state.value.copy(aspect: w / h, ready: true);
      }),
      _player.stream.height.listen((h) {
        final w = _player.state.width;
        if (w != null && h != null && w > 0 && h > 0) state.value = state.value.copy(aspect: w / h, ready: true);
      }),
      _player.stream.error.listen((_) => done(false)),
    ]);
    await _player.open(mk.Media(url), play: true);
    final ok = await first.future.timeout(const Duration(seconds: 25), onTimeout: () => false);
    if (ok) state.value = state.value.copy(ready: true);
    return ok;
  }

  @override
  Widget view() => mkv.Video(controller: _video, controls: null, fill: Colors.black);

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration to) => _player.seek(to);

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    state.dispose();
    await _player.dispose();
  }
}

class _AvEngine extends VideoEngine {
  VideoPlayerController? _c;

  void _sync() {
    final v = _c?.value;
    if (v == null) return;
    state.value = VideoPlayback(
      ready: v.isInitialized,
      playing: v.isPlaying,
      buffering: v.isBuffering,
      position: v.position,
      duration: v.duration,
      aspect: v.isInitialized && v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
    );
  }

  @override
  Future<bool> open(String url) async {
    // Mixed with a call in progress instead of taking its sound.
    final c = VideoPlayerController.networkUrl(Uri.parse(url), videoPlayerOptions: VideoPlayerOptions(mixWithOthers: callAudioActive.value));
    try {
      await c.initialize().timeout(const Duration(seconds: 25));
    } catch (_) {
      await c.dispose();
      return false;
    }
    _c = c..addListener(_sync);
    _sync();
    await c.play();
    return true;
  }

  @override
  Widget view() => _c == null ? const SizedBox() : VideoPlayer(_c!);

  @override
  Future<void> play() async => _c?.play();

  @override
  Future<void> pause() async => _c?.pause();

  @override
  Future<void> seek(Duration to) async => _c?.seekTo(to);

  @override
  Future<void> dispose() async {
    _c?.removeListener(_sync);
    state.dispose();
    await _c?.dispose();
  }
}

bool _mpvReady = false;

/// Tests put a stand-in player here.
@visibleForTesting
VideoEngine Function()? debugVideoEngine;

VideoEngine _engine() {
  if (debugVideoEngine != null) return debugVideoEngine!();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    if (!_mpvReady) {
      mk.MediaKit.ensureInitialized();
      _mpvReady = true;
    }
    return _MpvEngine();
  }
  return _AvEngine();
}

String _clock(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// A video full screen, the app's own player on both phones: the video on
/// black; a large play button; a slim bar with the time and a scrubber that
/// grows under the finger; a double tap at either side jumps ten seconds;
/// the controls step aside while it plays and come back with a tap; a swipe
/// down closes it.
class VideoScreen extends StatefulWidget {
  const VideoScreen({super.key, required this.url, this.fresh, this.onSave});

  final String url;

  /// A freshly signed link, when the first one has run out.
  final Future<String?> Function()? fresh;

  /// Saves the video to the phone's photos (a chat's video), or null.
  final VoidCallback? onSave;

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  VideoEngine? _player;
  bool _failed = false, _controls = true;
  Timer? _hide;

  /// −10 or +10 while that jump shows.
  int? _jump;
  Timer? _jumpOff;

  /// Where the finger holds the scrubber (0…1), or null.
  double? _scrub;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    setState(() => _failed = false);
    for (final attempt in [widget.url, null]) {
      final link = attempt ?? await widget.fresh?.call();
      if (link == null) break;
      final p = _engine();
      final ok = await p.open(link);
      if (!mounted) return p.dispose();
      if (ok) {
        p.state.addListener(_changed);
        setState(() => _player = p);
        _later();
        return;
      }
      await p.dispose();
      if (widget.fresh == null) break;
    }
    if (mounted) setState(() => _failed = true);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// The controls step aside a moment after the video starts playing.
  void _later() {
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 2800), () {
      if (mounted && (_player?.state.value.playing ?? false) && _scrub == null) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _later();
  }

  Future<void> _playPause() async {
    final p = _player;
    if (p == null) return;
    HapticFeedback.selectionClick();
    final s = p.state.value;
    if (s.playing) {
      await p.pause();
      _hide?.cancel();
      setState(() => _controls = true);
    } else {
      // At the end: from the start again.
      if (s.total > Duration.zero && s.position >= s.total - const Duration(milliseconds: 300)) await p.seek(Duration.zero);
      await p.play();
      _later();
    }
  }

  Future<void> _jumpBy(int seconds) async {
    final p = _player;
    if (p == null) return;
    HapticFeedback.selectionClick();
    final s = p.state.value;
    var to = s.position + Duration(seconds: seconds);
    if (to < Duration.zero) to = Duration.zero;
    if (s.total > Duration.zero && to > s.total) to = s.total;
    await p.seek(to);
    _jumpOff?.cancel();
    setState(() => _jump = seconds);
    _jumpOff = Timer(const Duration(milliseconds: 650), () => mounted ? setState(() => _jump = null) : null);
  }

  @override
  void dispose() {
    _hide?.cancel();
    _jumpOff?.cancel();
    _player?.state.removeListener(_changed);
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _player;
    final s = p?.state.value ?? const VideoPlayback();
    final total = s.total;
    final share = _scrub ?? (total > Duration.zero ? (s.position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0) : 0.0);
    final shown = _scrub != null && total > Duration.zero ? total * _scrub! : s.position;
    final reduce = MediaQuery.of(context).disableAnimations;
    final fade = Duration(milliseconds: reduce ? 0 : 220);

    Widget video;
    if (_failed) {
      video = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(PhFill.warning, color: Colors.white70, size: 34),
          const SizedBox(height: 10),
          const T('تعذّر تشغيل الفيديو', color: Colors.white, weight: FontWeight.w700),
          const SizedBox(height: 14),
          Tap(
            onTap: _open,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
              child: const T('أعد المحاولة', color: Colors.white, weight: FontWeight.w700),
            ),
          ),
        ],
      );
    } else if (p == null || !s.ready) {
      video = const CircularProgressIndicator.adaptive(backgroundColor: Colors.white24);
    } else {
      video = AspectRatio(aspectRatio: s.aspect, child: p.view());
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: phoneBars(context, night: true),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).pop();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(child: video),

              // A double tap on either half jumps ten seconds, as players do.
              if (p != null && s.ready)
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    children: [
                      for (final side in const [-10, 10])
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: _toggleControls,
                            onDoubleTap: () => _jumpBy(side),
                            child: AnimatedOpacity(
                              opacity: _jump == side ? 1 : 0,
                              duration: fade,
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(999)),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(side < 0 ? PhBold.caretLeft : PhBold.caretRight, color: Colors.white, size: 18),
                                      const SizedBox(width: 4),
                                      const T('١٠ ث', color: Colors.white, weight: FontWeight.w700),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

              if (p != null && s.ready && s.buffering && s.playing) const Center(child: CircularProgressIndicator.adaptive(backgroundColor: Colors.white24)),

              // The large play button in the middle.
              if (p != null && s.ready)
                IgnorePointer(
                  ignoring: !_controls,
                  child: AnimatedOpacity(
                    opacity: _controls && !(s.buffering && s.playing) ? 1 : 0,
                    duration: fade,
                    child: Center(
                      child: Semantics(
                        button: true,
                        label: s.playing ? 'إيقاف مؤقت' : 'تشغيل',
                        excludeSemantics: true,
                        child: Tap(
                          onTap: _playPause,
                          child: SizedBox.square(
                            dimension: 72,
                            child: LiquidGlass(
                              radius: null,
                              onDark: true,
                              child: Center(child: Icon(s.playing ? PhFill.pause : PhFill.play, size: 32, color: Colors.white)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // A soft shade behind the controls, so they read over a bright video.
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _controls && p != null && s.ready ? 1 : 0,
                  duration: fade,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0, 0.16, 0.8, 1],
                        colors: [Color(0x8C000000), Color(0x00000000), Color(0x00000000), Color(0x99000000)],
                      ),
                    ),
                  ),
                ),
              ),

              // Close and save at the top.
              IgnorePointer(
                ignoring: !_controls && !_failed,
                child: AnimatedOpacity(
                  opacity: _controls || _failed ? 1 : 0,
                  duration: fade,
                  child: SafeArea(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        child: Row(
                          children: [
                            GlassIconButton(icon: PhBold.x, label: 'إغلاق', onDark: true, onTap: () => Navigator.of(context).pop()),
                            const Spacer(),
                            if (widget.onSave != null) GlassIconButton(icon: PhBold.downloadSimple, label: 'حفظ في الصور', onDark: true, onTap: widget.onSave),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // The time and the scrubber at the bottom.
              if (p != null && s.ready)
                IgnorePointer(
                  ignoring: !_controls,
                  child: AnimatedOpacity(
                    opacity: _controls ? 1 : 0,
                    duration: fade,
                    child: SafeArea(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                          child: Directionality(
                            // Time runs left to right, as on every player.
                            textDirection: TextDirection.ltr,
                            child: Row(
                              children: [
                                SizedBox(width: 52, child: _Time(_clock(shown))),
                                Expanded(
                                  child: _Scrubber(
                                    value: share,
                                    active: _scrub != null,
                                    onStart: (x) {
                                      _hide?.cancel();
                                      setState(() => _scrub = x);
                                    },
                                    onMove: (x) => setState(() => _scrub = x),
                                    onEnd: (x) async {
                                      setState(() => _scrub = null);
                                      if (total > Duration.zero) await p.seek(total * x);
                                      _later();
                                    },
                                  ),
                                ),
                                SizedBox(width: 52, child: _Time('-${_clock(total - shown < Duration.zero ? Duration.zero : total - shown)}', end: true)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Time extends StatelessWidget {
  const _Time(this.text, {this.end = false});

  final String text;
  final bool end;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: end ? TextAlign.right : TextAlign.left,
    style: const TextStyle(fontFamily: Fonts.text, fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white, fontFeatures: Fonts.tabular),
  );
}

/// A slim line that thickens under the finger; drag anywhere along it.
class _Scrubber extends StatelessWidget {
  const _Scrubber({required this.value, required this.active, required this.onStart, required this.onMove, required this.onEnd});

  final double value;
  final bool active;
  final ValueChanged<double> onStart, onMove, onEnd;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      double at(double dx) => (dx / box.maxWidth).clamp(0.0, 1.0);
      double last = value;
      return Semantics(
        slider: true,
        label: 'موضع الفيديو',
        value: '${(value * 100).round()}%',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => onStart(last = at(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) => onMove(last = at(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => onEnd(last),
          onTapUp: (d) {
            onStart(last = at(d.localPosition.dx));
            onEnd(last);
          },
          child: SizedBox(
            height: 36,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                height: active ? 8 : 4,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.28), borderRadius: BorderRadius.circular(4)),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: value,
                    child: Container(
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
