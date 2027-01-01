// The opening, over the app each time it starts: its scene, the logo with the
// name and the slogan, then a door that opens onto the page behind. The app
// loads under it, and a tap goes straight to the way out.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../ui/logo.dart';
import '../../ui/phone_bars.dart';
import 'opening_look.dart';
import 'opening_scenes.dart';

const _sound = MethodChannel('malaab/opening');

/// The page behind, and the opening over it while it lasts.
class OpeningHost extends StatefulWidget {
  const OpeningHost({super.key, required this.child});

  final Widget child;

  @override
  State<OpeningHost> createState() => _OpeningHostState();
}

class _OpeningHostState extends State<OpeningHost> {
  late var _look = Opening.playing ? Opening.look : null;

  /// The page is laid out and loads under the opening, but isn't painted (nor
  /// its animations run) until just before the door opens.
  late var _behind = _look != null;

  @override
  Widget build(BuildContext context) {
    final look = _look;
    return Stack(
      fit: StackFit.expand,
      children: [
        Visibility.maintain(
          visible: !_behind,
          child: TickerMode(enabled: !_behind, child: widget.child),
        ),
        if (look != null)
          OpeningScreen(
            look: look,
            file: Opening.file?.path,
            greeting: Opening.greeting,
            onReveal: () => setState(() => _behind = false),
            onDone: () {
              setState(() {
                _behind = false;
                _look = null;
              });
              Opening.end();
            },
          ),
      ],
    );
  }
}

/// One opening, from its first frame to its last.
class OpeningScreen extends StatefulWidget {
  const OpeningScreen({super.key, required this.look, this.file, this.greeting, required this.onReveal, required this.onDone});

  final OpeningLook look;
  final String? file, greeting;

  /// Just before the way out: what is behind may be painted now.
  final VoidCallback onReveal, onDone;

  @override
  State<OpeningScreen> createState() => _OpeningScreenState();
}

class _OpeningScreenState extends State<OpeningScreen> with SingleTickerProviderStateMixin {
  late var _look = widget.look;
  late var _beats = _beatsOf(_look);
  late final _c = AnimationController(vsync: this, duration: _length)..addListener(_tick);
  VideoPlayerController? _video;
  var _hit = false, _revealed = false, _started = false, _calm = false;

  /// The admins' own file is on screen (its first frame at least).
  var _ready = false;

  Duration get _length => Duration(milliseconds: (_beats.end * 1000).round());
  double get _t => _c.value * _beats.end;

  static Beats _beatsOf(OpeningLook look) => look.scene == OpeningScene.file ? Beats(0, 0, look.seconds, look.seconds + .4) : Beats.of(look.scene);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // «Reduce motion» on the phone: the logo, still, then in.
    _calm = MediaQuery.disableAnimationsOf(context);
    if (_look.sound && _look.scene != OpeningScene.file) _native('load');
    if (_look.scene == OpeningScene.file) {
      unawaited(_openFile());
    } else if (_calm) {
      _run(from: _beats.out - .9);
    } else {
      _run();
    }
  }

  void _run({double from = 0}) => _c.forward(from: from / _beats.end).whenComplete(() {
    if (mounted && _c.isCompleted) widget.onDone();
  });

  Future<void> _openFile() async {
    try {
      final path = widget.file!;
      if (_look.isVideo) {
        final v = VideoPlayerController.file(File(path), videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
        _video = v;
        await v.setVolume(0);
        await v.initialize().timeout(const Duration(milliseconds: 2500));
        if (!mounted) return;
        final long = v.value.duration.inMilliseconds / 1000;
        if (long > 0 && long < _look.seconds) _beats = Beats(0, 0, math.max(.8, long - .1), math.max(.8, long - .1) + .4);
        unawaited(v.play());
      } else {
        // Its future ends well even when the picture can't be read: ask.
        Object? broken;
        await precacheImage(FileImage(File(path)), context, onError: (e, _) => broken = e).timeout(const Duration(milliseconds: 2500));
        if (broken != null) throw StateError('$broken');
      }
      if (!mounted) return;
      setState(() => _ready = true);
      _c.duration = _length;
      _run();
    } catch (e) {
      // A file this phone can't play: the app's own opening instead.
      debugPrint('opening file: $e');
      if (!mounted) return;
      setState(() {
        _look = const OpeningLook();
        _beats = _beatsOf(_look);
      });
      _c.duration = _length;
      _native('load');
      _run();
    }
  }

  void _tick() {
    if (!_hit && !_calm && _look.scene != OpeningScene.file && _t >= _beats.hit - .03 && _t < _beats.out) {
      _hit = true;
      if (_look.sound) {
        _native('play');
        HapticFeedback.mediumImpact();
      }
    }
    if (!_revealed && _t >= _beats.out - .12) {
      _revealed = true;
      widget.onReveal();
    }
  }

  /// The kick, played by the phone itself: silent when the phone is, and over
  /// whatever music is on (MainActivity.kt, AppDelegate.swift).
  void _native(String method) {
    if (kIsWeb) return;
    _sound.invokeMethod<void>(method, 'assets/sounds/kick.wav').catchError((_) {});
  }

  /// A tap: on to the way out.
  void _skip() {
    if (!_c.isAnimating || _t >= _beats.out) return;
    _run(from: _beats.out - .02);
  }

  @override
  void dispose() {
    _c.dispose();
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = _look.background.computeLuminance() > .4;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: phoneBars(context, lightIcons: !light, night: !light),
      child: BlockSemantics(
        child: Semantics(
          label: 'الملعب',
          child: ExcludeSemantics(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _skip,
              child: LayoutBuilder(
                builder: (context, box) => AnimatedBuilder(animation: _c, builder: (context, _) => _moment(box.biggest)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _moment(Size size) {
    final t = _t;
    if (_look.scene == OpeningScene.file) return _own(t);
    final place = Place(size);
    final kick = _look.scene == OpeningScene.kick;
    final picture = widget.file;
    final door = Door(
      place,
      kick && picture == null ? place.logo + (LogoMark.ball - LogoMark.centre) * place.unit : place.logo,
      kick && picture == null ? LogoMark.ballRadius * place.unit : 0,
      t,
      _beats,
    );
    final scene = Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(
          painter: switch (_look.scene) {
            OpeningScene.pitch => PitchPainter(t: t, look: _look, beats: _beats),
            OpeningScene.lights => LightsPainter(t: t, look: _look, beats: _beats),
            OpeningScene.pulse => PulsePainter(t: t, look: _look, beats: _beats),
            _ => KickPainter(t: t, look: _look, beats: _beats, picture: picture != null),
          },
        ),
        if (!kick || picture != null) _logo(place, t, picture),
        _words(place, t),
        if (_look.effect != OpeningEffect.none)
          CustomPaint(
            painter: EffectPainter(t: t, look: _look, from: _beats.logo - .1),
          ),
        if (door.p > 0) CustomPaint(painter: _DoorPainter(door, _look.accent)),
      ],
    );
    return ClipPath(clipper: door.p > 0 ? _Hole(door.centre, door.inner) : null, clipBehavior: door.p > 0 ? Clip.antiAlias : Clip.none, child: scene);
  }

  /// The logo landing in its place, or the admins' picture instead of it.
  Widget _logo(Place place, double t, String? picture) {
    final into = ((t - _beats.logo) / .42).clamp(0.0, 1.0);
    if (into <= 0) return const SizedBox.shrink();
    final beat = t > _beats.hit ? math.sin(((t - _beats.hit) / .3).clamp(0.0, 1.0) * math.pi) * .06 : 0.0;
    final w = LogoMark.width * place.unit * (picture == null ? 1 : 1.15), h = picture == null ? LogoMark.height * place.unit : w;
    return Positioned(
      left: place.logo.dx - w / 2,
      top: place.logo.dy - h / 2,
      width: w,
      height: h,
      child: Opacity(
        opacity: Curves.easeOut.transform(math.min(1, into * 2)),
        child: Transform.scale(
          scale: .55 + .45 * Curves.easeOutBack.transform(into) + beat,
          child: picture == null
              ? CustomPaint(painter: _BadgePainter(place.unit, _look))
              : Image.file(
                  File(picture),
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => CustomPaint(painter: _BadgePainter(place.unit, _look)),
                ),
        ),
      ),
    );
  }

  Widget _words(Place place, double t) {
    final ink = _look.background.computeLuminance() > .4 ? const Color(0xFF0C0E0B) : Colors.white;
    // The accent only where it can be read on this ground.
    final a = _look.accent.computeLuminance(), b = _look.background.computeLuminance();
    final bright = (math.max(a, b) + .05) / (math.min(a, b) + .05) >= 3 ? _look.accent : ink;
    final cut = _look.line.indexOf('،');
    final lines = cut > 0 && cut < _look.line.length - 1
        ? [_look.line.substring(0, cut + 1).trim(), _look.line.substring(cut + 1).trim()]
        : [_look.line.trim()];
    final greeting = widget.greeting;
    final start = _beats.logo + .04;
    Widget rise(double after, Widget child) {
      final p = Curves.easeOutCubic.transform(((t - start - after) / .4).clamp(0.0, 1.0));
      return Opacity(
        opacity: p,
        child: Transform.translate(offset: Offset(0, 20 * (1 - p)), child: child),
      );
    }

    // The words the logo itself carries are the logo's own lettering; the rest is written.
    final named = _look.title == OpeningLook.defaultTitle, sworn = _look.line == OpeningLook.defaultLine;
    double seen(double after) => Curves.easeOutCubic.transform(((t - start - after) / .4).clamp(0.0, 1.0));
    Widget lettering(List<double> seen, {double top = LogoMark.height, double bottom = LogoMark.wholeHeight}) => Semantics(
      label: [if (named) _look.title, if (sworn) _look.line].join('. '),
      child: CustomPaint(size: Size(LogoMark.width, bottom - top) * place.unit, painter: _WordsPainter(place.unit, bright, top, seen)),
    );

    return Positioned(
      left: 24,
      right: 24,
      top: place.logo.dy + place.half + (named && sworn ? 0 : 20),
      child: DefaultTextStyle.merge(
        textAlign: TextAlign.center,
        style: TextStyle(color: ink, height: 1.35),
        child: Column(
          children: [
            if (named && sworn)
              lettering([seen(0), seen(.1)])
            else if (named)
              lettering([seen(0), 0], top: LogoMark.name.top, bottom: LogoMark.sloganTop)
            else if (_look.title.isNotEmpty)
              rise(0, Text(_look.title, style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900, height: 1.2))),
            if (sworn && !named) ...[
              const SizedBox(height: 10),
              lettering([0, seen(.1)], top: LogoMark.sloganTop, bottom: LogoMark.sloganBottom),
            ] else if (!sworn && _look.line.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final (i, l) in lines.indexed)
                rise(
                  .1 + i * .08,
                  Text(
                    l,
                    style: TextStyle(fontSize: 18, fontWeight: i == 0 ? FontWeight.w600 : FontWeight.w800, color: i == 1 ? bright : ink.withValues(alpha: .86)),
                  ),
                ),
            ],
            if (greeting != null) ...[
              const SizedBox(height: 20),
              rise(
                .28,
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: ink.withValues(alpha: .09),
                    shape: StadiumBorder(side: BorderSide(color: ink.withValues(alpha: .14))),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                    child: Text(greeting, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The admins' own video or moving picture, over the whole screen.
  Widget _own(double t) {
    final out = ((t - _beats.out) / (_beats.end - _beats.out)).clamp(0.0, 1.0);
    final v = _video;
    return Opacity(
      opacity: 1 - Curves.easeIn.transform(out),
      child: Transform.scale(
        scale: 1 + .06 * out,
        child: ColoredBox(
          color: _look.background,
          child: !_ready
              ? const SizedBox.expand()
              : _look.isVideo && v != null
              ? FittedBox(
                  fit: BoxFit.cover,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(width: v.value.size.width, height: v.value.size.height, child: VideoPlayer(v)),
                )
              : Image.file(File(widget.file!), fit: BoxFit.cover, width: double.infinity, height: double.infinity, gaplessPlayback: true),
        ),
      ),
    );
  }
}

class _BadgePainter extends CustomPainter {
  _BadgePainter(this.unit, this.look);

  final double unit;
  final OpeningLook look;

  @override
  void paint(Canvas canvas, Size size) => paintBadge(canvas, size.center(Offset.zero), unit, look.accent, look.background);

  @override
  bool shouldRepaint(_BadgePainter old) => old.unit != unit || old.look != look;
}

/// The logo's own lettering, from [top] (in the logo's units) down.
class _WordsPainter extends CustomPainter {
  _WordsPainter(this.unit, this.color, this.top, this.seen);

  final double unit, top;
  final Color color;
  final List<double> seen;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(unit);
    canvas.translate(0, -top);
    paintLogoWords(canvas, accent: color, seen: seen, from: 20 / unit);
  }

  @override
  bool shouldRepaint(_WordsPainter old) => old.unit != unit || old.color != color || old.top != top || !listEquals(old.seen, seen);
}

class _DoorPainter extends CustomPainter {
  _DoorPainter(this.door, this.accent);

  final Door door;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawCircle(door.centre, door.outer, Paint()..color = accent);

  @override
  bool shouldRepaint(_DoorPainter old) => true;
}

/// Everything but a circle.
class _Hole extends CustomClipper<Path> {
  _Hole(this.centre, this.radius);

  final Offset centre;
  final double radius;

  @override
  Path getClip(Size size) {
    final all = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    if (radius > 0) all.addOval(Rect.fromCircle(center: centre, radius: radius));
    return all;
  }

  @override
  bool shouldReclip(_Hole old) => old.radius != radius || old.centre != centre;
}

/// The very first start, while the site is asked where the database is: the
/// ball of the phone's own launch screen, keeping itself up.
class OpeningWait extends StatefulWidget {
  const OpeningWait({super.key});

  @override
  State<OpeningWait> createState() => _OpeningWaitState();
}

class _OpeningWaitState extends State<OpeningWait> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: OpeningLook.night,
      child: Center(
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, child) => Transform.translate(offset: Offset(0, -math.sin(_c.value * math.pi) * 26), child: child),
          child: const SizedBox.square(
            dimension: KickPainter.launchBall * 2,
            child: DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: OpeningLook.lime),
            ),
          ),
        ),
      ),
    );
  }
}
