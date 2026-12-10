import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../core/audio_focus.dart';
import '../core/media.dart';
import '../core/theme.dart';
import 'glass.dart';
import 'icons.dart';
import 'kit.dart';
import 'toast.dart';

/// A signed link to a private file, made again (they last an hour; a chat
/// may stay open longer). Null when it can't be.
typedef FreshUrl = Future<String?> Function();

VideoPlayerOptions get _options => VideoPlayerOptions(mixWithOthers: callAudioActive.value);

/// Opens [url] as a player, or a freshly signed link when the old one fails.
Future<VideoPlayerController?> _openPlayer(String url, FreshUrl? fresh) async {
  for (final attempt in [url, null]) {
    final link = attempt ?? await fresh?.call();
    if (link == null) return null;
    final p = VideoPlayerController.networkUrl(Uri.parse(link), videoPlayerOptions: _options);
    try {
      await p.initialize().timeout(const Duration(seconds: 25));
      return p;
    } catch (_) {
      await p.dispose();
      if (fresh == null) return null;
    }
  }
  return null;
}

/// Saves a chat's picture or video to the phone's photos, and says how it went.
Future<void> _save(BuildContext context, String url, FreshUrl? fresh, {required bool video}) async {
  HapticFeedback.selectionClick();
  showToast(context, video ? 'جارٍ حفظ الفيديو…' : 'جارٍ حفظ الصورة…');
  var error = await saveToPhotos(url, video: video);
  if (error == 'save_failed' && fresh != null) {
    final again = await fresh();
    if (again != null) error = await saveToPhotos(again, video: video);
  }
  if (!context.mounted) return;
  showToast(context, switch (error) {
    null => video ? 'حُفظ الفيديو في الصور' : 'حُفظت الصورة في الصور',
    'photos_denied' => 'اسمح للتطبيق بالوصول إلى الصور من الإعدادات',
    _ => 'تعذّر الحفظ. حاول مجدداً',
  }, tone: error == null ? Tone.success : Tone.danger);
}

String _clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// A voice note: play or pause, how far along, and its length. The player
/// is made on the first tap (a long chat holds many notes).
class VoiceNote extends StatefulWidget {
  const VoiceNote({super.key, required this.url, this.mine = false, this.fresh});

  final String url;
  final bool mine;
  final FreshUrl? fresh;

  @override
  State<VoiceNote> createState() => _VoiceNoteState();
}

class _VoiceNoteState extends State<VoiceNote> {
  VideoPlayerController? _player;
  bool _loading = false, _failed = false;

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    HapticFeedback.selectionClick();
    var p = _player;
    if (p == null) {
      setState(() => _loading = true);
      p = await _openPlayer(widget.url, widget.fresh);
      if (p == null) {
        if (mounted) {
          setState(() {
            _loading = false;
            _failed = true;
          });
        }
        return;
      }
      if (!mounted) return p.dispose();
      p.addListener(() => mounted ? setState(() {}) : null);
      setState(() {
        _player = p;
        _loading = false;
      });
    }
    final v = p.value;
    if (v.isPlaying) return p.pause();
    if (v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 200)) await p.seekTo(Duration.zero);
    await p.play();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final v = _player?.value;
    final playing = v?.isPlaying ?? false;
    final total = v?.duration ?? Duration.zero;
    final at = v?.position ?? Duration.zero;
    final share = total > Duration.zero ? (at.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    return SizedBox(
      width: 210,
      child: Row(
        children: [
          Semantics(
            button: true,
            label: playing ? 'إيقاف مؤقت' : 'تشغيل الرسالة الصوتية',
            excludeSemantics: true,
            child: Tap(
              onTap: _loading ? null : _toggle,
              child: SizedBox.square(
                dimension: 40,
                child: LiquidGlass(
                  radius: null,
                  tint: c.accent,
                  tintStrength: 0.92,
                  interactive: true,
                  child: Center(
                    child: _loading
                        ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.accentInk))
                        : Icon(_failed ? PhFill.warning : (playing ? PhFill.pause : PhFill.play), size: 18, color: c.accentInk),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  label: 'موضع التشغيل',
                  value: '${(share * 100).round()}٪',
                  child: ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(value: share, minHeight: 4, backgroundColor: c.line, color: c.accentText),
                  ),
                ),
                const SizedBox(height: 4),
                T(
                  _failed ? 'تعذّر التشغيل' : (total == Duration.zero ? 'رسالة صوتية' : _clock(playing || at > Duration.zero ? at : total)),
                  size: 11,
                  muted: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A video in a chat: its still with a play button of glass; a tap opens it
/// full screen.
class VideoThumb extends StatelessWidget {
  const VideoThumb({super.key, required this.url, this.poster, this.fresh});

  final String url;
  final String? poster;
  final FreshUrl? fresh;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      button: true,
      label: 'تشغيل الفيديو',
      excludeSemantics: true,
      child: Tap(
        onTap: () => openVideo(context, url, fresh: fresh),
        child: ClipRSuperellipse(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 220,
            height: 220,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.black),
                if (poster != null)
                  CachedNetworkImage(imageUrl: poster!, fit: BoxFit.cover, memCacheWidth: (220 * dpr).round(), errorWidget: (_, _, _) => const SizedBox()),
                Center(
                  child: SizedBox.square(
                    dimension: 56,
                    child: LiquidGlass(
                      radius: null,
                      onDark: true,
                      child: const Center(child: Icon(PhFill.play, size: 26, color: Colors.white)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A video full screen: play, pause, the time and where it is; a tap shows
/// or hides the controls; close with the glass button or a swipe down.
void openVideo(BuildContext context, String url, {FreshUrl? fresh}) {
  Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: true,
      pageBuilder: (_, _, _) => _VideoScreen(url: url, fresh: fresh),
      transitionsBuilder: (_, anim, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: child,
      ),
    ),
  );
}

class _VideoScreen extends StatefulWidget {
  const _VideoScreen({required this.url, this.fresh});

  final String url;
  final FreshUrl? fresh;

  @override
  State<_VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<_VideoScreen> {
  VideoPlayerController? _player;
  bool _controls = true, _failed = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    setState(() => _failed = false);
    final p = await _openPlayer(widget.url, widget.fresh);
    if (!mounted) return p?.dispose();
    if (p == null) return setState(() => _failed = true);
    p.addListener(() => mounted ? setState(() {}) : null);
    setState(() => _player = p);
    await p.play();
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final v = player?.value ?? const VideoPlayerValue.uninitialized();
    // Some files state a length shorter than they play: never less than where it is.
    final total = v.position > v.duration ? v.position : v.duration;
    final share = total > Duration.zero ? (v.position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _controls = !_controls),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).pop();
        },
        child: Stack(
          children: [
            Center(
              child: _failed
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const T('تعذّر تشغيل الفيديو', color: Colors.white),
                        TextButton(
                          onPressed: _open,
                          child: const T('أعد المحاولة', color: Colors.white, weight: FontWeight.w700),
                        ),
                        // A format this phone's player can't decode (an older iPhone video on
                        // some Android phones): the phone's own video app may.
                        TextButton(
                          onPressed: () async {
                            final link = await widget.fresh?.call() ?? widget.url;
                            await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
                          },
                          child: const T('فتح في مشغّل الفيديو', color: Colors.white70),
                        ),
                      ],
                    )
                  : v.isInitialized && player != null
                  ? AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(player))
                  : const CircularProgressIndicator.adaptive(),
            ),
            if (_controls) ...[
              SafeArea(
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: GlassIconButton(icon: PhBold.x, label: 'إغلاق', onDark: true, onTap: () => Navigator.of(context).pop()),
                  ),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: AlignmentDirectional.topEnd,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: GlassIconButton(
                      icon: PhBold.downloadSimple,
                      label: 'حفظ في الصور',
                      onDark: true,
                      onTap: () => _save(context, widget.url, widget.fresh, video: true),
                    ),
                  ),
                ),
              ),
              if (v.isInitialized && player != null)
                SafeArea(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      // A bar of its own height: glass fills whatever room it is given.
                      child: SizedBox(
                        height: 56,
                        child: LiquidGlass(
                          radius: null,
                          backdrop: true,
                          onDark: true,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              children: [
                                IconButton(
                                  tooltip: v.isPlaying ? 'إيقاف مؤقت' : 'تشغيل',
                                  onPressed: () => v.isPlaying ? player.pause() : player.play(),
                                  icon: Icon(v.isPlaying ? PhFill.pause : PhFill.play, color: Colors.white),
                                ),
                                Expanded(
                                  child: Directionality(
                                    // Time runs left to right, as on every player.
                                    textDirection: TextDirection.ltr,
                                    child: Slider(
                                      value: share,
                                      activeColor: Colors.white,
                                      inactiveColor: Colors.white24,
                                      onChanged: (x) => player.seekTo(total * x),
                                    ),
                                  ),
                                ),
                                T('${_clock(v.position)} / ${_clock(total)}', size: 12, color: Colors.white),
                                const SizedBox(width: 6),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A profile or group photo, as it is shown (square, cropped), large over
/// everything; no saving, for the person's privacy. Tap or swipe to close.
void openPhoto(BuildContext context, String url) {
  Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (context, _, _) => GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0).abs() > 300) Navigator.of(context).pop();
        },
        child: Stack(
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: 1,
                child: CachedNetworkImage(imageUrl: url, fit: BoxFit.cover),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: GlassIconButton(icon: PhBold.x, label: 'إغلاق', onDark: true, onTap: () => Navigator.of(context).pop()),
                ),
              ),
            ),
          ],
        ),
      ),
      transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
    ),
  );
}

/// A picture, whole, over everything: pinch to zoom, tap or swipe to close.
void openImage(BuildContext context, String url, {FreshUrl? fresh, bool saveable = true}) {
  Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (context, _, _) => GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0).abs() > 300) Navigator.of(context).pop();
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 4,
                child: Center(
                  child: CachedNetworkImage(imageUrl: url, fit: BoxFit.contain),
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: GlassIconButton(icon: PhBold.x, label: 'إغلاق', onDark: true, onTap: () => Navigator.of(context).pop()),
                ),
              ),
            ),
            if (saveable)
              SafeArea(
                child: Align(
                  alignment: AlignmentDirectional.topEnd,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: GlassIconButton(
                      icon: PhBold.downloadSimple,
                      label: 'حفظ في الصور',
                      onDark: true,
                      onTap: () => _save(context, url, fresh, video: false),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
    ),
  );
}
