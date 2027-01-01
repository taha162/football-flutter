import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/media.dart' show savePictureToPhotos;
import '../../core/session.dart';
import '../../core/share.dart';
import '../../core/theme.dart';
import '../../core/tilt.dart';
import '../../data/player_card.dart';
import '../../data/repository.dart' show dbCode;
import '../../ui/bits.dart';
import '../../ui/icons.dart';
import '../../ui/kit.dart';
import '../../ui/phone_bars.dart';
import '../../ui/player_card.dart';
import '../../ui/toast.dart';

/// The way to a player's card: the card itself, small, with its level.
class PlayerCardEntry extends ConsumerWidget {
  const PlayerCardEntry({super.key, required this.id, required this.mine});

  final String id;
  final bool mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final card = ref.watch(playerCardProvider(id)).value;
    if (card == null) return const SizedBox.shrink();
    final ahead = levelAhead(card.matches);
    return Tap(
      onTap: () => context.push('/card/$id'),
      label: mine ? 'كارت اللاعب الخاص بك' : 'كارت ${card.name}',
      depth: 0.98,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: ShapeDecoration(
          color: c.surface,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: c.line),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              height: 72 * PlayerCardFace.size.height / PlayerCardFace.size.width,
              child: _Small(card: card),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  T(mine ? 'كارتك' : 'كارت اللاعب', weight: FontWeight.w700, size: 17),
                  T('المستوى: ${card.level.label}', color: c.accentText, weight: FontWeight.w600),
                  if (mine) T(ahead ?? 'وصلت إلى أعلى مستوى', muted: true, size: 13),
                ],
              ),
            ),
            Icon(PhBold.caretLeft, size: 16, color: c.faint),
          ],
        ),
      ),
    );
  }
}

/// Drawn small and still: the foil is read first, then drawn once.
class _Small extends StatefulWidget {
  const _Small({required this.card});

  final PlayerCardData card;

  @override
  State<_Small> createState() => _SmallState();
}

class _SmallState extends State<_Small> {
  @override
  void initState() {
    super.initState();
    unawaited(CardFoil.load());
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: FittedBox(
      child: PlayerCardFace(card: widget.card, light: const AlwaysStoppedAnimation(Offset(0.2, -0.25)), pixel: 1.6),
    ),
  );
}

/// A player's card, on the night: it shines and leans as the phone turns,
/// turns under a finger, and flips at a tap to the levels. Its owner shares
/// it as a story, or keeps the picture.
class PlayerCardScreen extends ConsumerWidget {
  const PlayerCardScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref.watch(playerCardProvider(id));
    final mine = ref.watch(authProvider.select((a) => a.userId)) == id;
    // The night, in a light app too: foil needs the dark around it.
    return Theme(
      data: buildTheme(Palette.darkPalette).copyWith(platform: Theme.of(context).platform),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: phoneBars(context, night: true),
        child: Scaffold(
          backgroundColor: Palette.darkPalette.bg,
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            scrolledUnderElevation: 0,
            leadingWidth: GlassBack.width,
            leading: GlassBack(onTap: () => context.pop()),
          ),
          body: switch (card) {
            AsyncValue(:final value?) => PlayerCardView(card: value, mine: mine),
            AsyncValue(hasValue: true) => const EmptyState(icon: PhFill.lock, title: 'هذا الكارت خاص', body: 'يحتفظ هذا اللاعب بإحصائياته خاصة.'),
            AsyncValue(:final error?) => EmptyState(icon: PhFill.warning, title: 'تعذّر فتح الكارت', body: errorText(dbCode(error))),
            _ => const Center(child: SizedBox(width: 270, height: 384, child: Skeleton(height: 384, radius: 26))),
          },
        ),
      ),
    );
  }
}

/// Each picture is a new file: Photos dates a picture by the day its file was
/// first made, so one written over the last would sit among that day's. The
/// ones before it go.
Future<File> writeCardPicture(Directory dir, List<int> png, {DateTime? now}) async {
  await for (final old in dir.list()) {
    if (old is File && old.uri.pathSegments.last.startsWith('almalab-card')) await old.delete().catchError((_) => old);
  }
  return File('${dir.path}/almalab-card-${(now ?? DateTime.now()).millisecondsSinceEpoch}.png').writeAsBytes(png, flush: true);
}

class PlayerCardView extends StatefulWidget {
  const PlayerCardView({super.key, required this.card, required this.mine});

  final PlayerCardData card;
  final bool mine;

  @override
  State<PlayerCardView> createState() => _PlayerCardViewState();
}

class _PlayerCardViewState extends State<PlayerCardView> with TickerProviderStateMixin, WidgetsBindingObserver {
  /// How it came in (from its side), flipped, a new level passing, and the finger's turn.
  late final _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 760));
  late final _flip = AnimationController(vsync: this, duration: const Duration(milliseconds: 460));
  late final _level = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));
  late final _back = AnimationController.unbounded(vsync: this);

  /// The phone's tilt, the finger's turn, and the light the two make.
  Offset _held = Offset.zero;
  Offset _turn = Offset.zero, _from = Offset.zero;
  final _light = ValueNotifier(Offset.zero);
  StreamSubscription<Offset>? _tilt;
  bool _still = false, _ready = false;

  /// The level shown until the new one arrives.
  CardLevel? _was;
  bool _newLevel = false;

  final _story = GlobalKey();
  bool _drawing = false;
  String? _busy;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _back.addListener(() => _set(turn: _from * (1 - _back.value)));
    _level.addStatusListener((s) {
      if (s == AnimationStatus.completed && mounted) _level.value = 0;
    });
    _level.addListener(() {
      // The front is over the middle of the card: the new level is under it from here.
      if (_was != null && _level.value > 0.42 && mounted) {
        setState(() => _was = null);
        HapticFeedback.heavyImpact();
      }
    });
    unawaited(_open());
  }

  Future<void> _open() async {
    final reached = await _reached();
    // The foil is waited for a moment only: late, it comes to a card already in front of the player.
    await CardFoil.load().timeout(const Duration(milliseconds: 350), onTimeout: () {});
    if (!mounted) return;
    setState(() {
      _was = reached;
      _newLevel = reached != null;
      _ready = true;
    });
    if (_still) {
      _enter.value = 1;
      setState(() => _was = null);
      return;
    }
    await _enter.forward();
    if (mounted && _was != null) unawaited(_level.forward(from: 0));
  }

  /// The level seen last on this phone, when there is a higher one now.
  Future<CardLevel?> _reached() async {
    if (!widget.mine) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'malaab.cardLevel.${widget.card.id}', now = widget.card.level.index, seen = prefs.getInt(key);
      if (seen != now) await prefs.setInt(key, now);
      return seen != null && seen < now ? CardLevel.values[seen.clamp(0, now)] : null;
    } catch (_) {
      return null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _still ? _rest() : _follow();
  }

  /// The sensor runs only while the card is in front of someone.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => state == AppLifecycleState.resumed && !_still ? _follow() : _rest();

  void _follow() => _tilt ??= Tilt.changes().listen((held) => _set(held: held), onError: (_) {});

  void _rest() {
    _tilt?.cancel();
    _tilt = null;
  }

  void _set({Offset? held, Offset? turn}) {
    _held = held ?? _held;
    _turn = turn ?? _turn;
    final light = _held + _turn * 1.6;
    _light.value = Offset(light.dx.clamp(-1, 1).toDouble(), light.dy.clamp(-1, 1).toDouble());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rest();
    for (final c in [_enter, _flip, _level, _back]) {
      c.dispose();
    }
    _light.dispose();
    super.dispose();
  }

  void _drag(DragUpdateDetails d) {
    _back.stop();
    final to = _turn + Offset(d.delta.dx / 260, d.delta.dy / 320);
    _set(turn: Offset(to.dx.clamp(-1, 1).toDouble(), to.dy.clamp(-1, 1).toDouble()));
  }

  void _letGo() {
    _from = _turn;
    _back.value = 0;
    _still ? _set(turn: Offset.zero) : _back.animateWith(SpringSimulation(const SpringDescription(mass: 1, stiffness: 130, damping: 13), 0, 1, 0));
  }

  void _tap() {
    HapticFeedback.selectionClick();
    final to = _flip.value > 0.5 ? 0.0 : 1.0;
    _still ? _flip.value = to : _flip.animateTo(to, curve: Curves.easeInOutCubic);
  }

  /// The story as a picture file, made only when asked for.
  Future<File?> _picture() async {
    final photo = cardPhoto(widget.card);
    if (photo != null) await precacheImage(photo, context, onError: (_, _) {});
    if (!mounted) return null;
    setState(() => _drawing = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;
      final box = _story.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (box == null) return null;
      final image = await box.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (png == null) return null;
      return await writeCardPicture(await getTemporaryDirectory(), png.buffer.asUint8List());
    } catch (e) {
      debugPrint('player card: $e');
      return null;
    } finally {
      if (mounted) setState(() => _drawing = false);
    }
  }

  Future<void> _do(String what, Future<String?> Function(File picture) work) async {
    if (_busy != null) return;
    setState(() => _busy = what);
    final file = await _picture();
    final error = file == null ? 'save_failed' : await work(file);
    if (!mounted) return;
    setState(() => _busy = null);
    if (error != null) {
      showToast(context, error == 'photos_denied' ? 'اسمح للتطبيق بالوصول إلى الصور من الإعدادات' : 'تعذّر تجهيز الصورة. حاول مرة أخرى.', tone: Tone.danger);
    } else if (what == 'save') {
      HapticFeedback.mediumImpact();
      showToast(context, 'حُفظ الكارت في الصور', tone: Tone.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final c = context.colors;
    final safe = MediaQuery.paddingOf(context);
    return Stack(
      children: [
        // Under the page while the picture is made: never seen. Its place in
        // the stack is always taken, so the page over it keeps its state.
        Positioned(
          left: 0,
          top: 0,
          width: PlayerCardStory.size.width,
          height: PlayerCardStory.size.height,
          child: _drawing
              ? ExcludeSemantics(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      key: _story,
                      child: PlayerCardStory(card: card, on: dayMonthYear(DateTime.now())),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        Positioned.fill(child: ColoredBox(color: c.bg)),
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, box) {
              const ratio = 484 / 340;
              final buttons = widget.mine ? 54.0 + 12 + 52 : 0.0;
              final tall = box.maxHeight - safe.top - safe.bottom - 24 - buttons - 70;
              // Air over the card, which a short phone gives to the card and its buttons.
              final air = (tall - 300 * ratio).clamp(0.0, 56.0);
              final top = safe.top + air, room = tall - air;
              final width = min(min(box.maxWidth - 48, 420.0), max(room / ratio, 220.0));
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(24, top, 24, safe.bottom + 24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight - top - safe.bottom - 24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _turning(width, width * ratio),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: _newLevel
                            ? T('مستوى جديد: ${card.level.label}', weight: FontWeight.w700, size: 17, color: c.accentText, align: TextAlign.center)
                            : T('حرّك الهاتف ليلمع، والمسه لترى المستويات', muted: true, size: 13, align: TextAlign.center),
                      ),
                      if (widget.mine)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Builder(
                                builder: (context) => PrimaryButton(
                                  label: 'مشاركة في ستوري',
                                  busy: _busy == 'share',
                                  onPressed: () => _do('share', (file) => sharePicture(context, file.path)),
                                ),
                              ),
                              const SizedBox(height: 12),
                              WideButton(
                                icon: PhBold.downloadSimple,
                                label: _busy == 'save' ? 'يُحفظ…' : 'حفظ في الصور',
                                onTap: () => _do('save', (file) => savePictureToPhotos(file.path)),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _turning(double width, double height) {
    if (!_ready) return SizedBox(width: width, height: height);
    final pixel = PlayerCardFace.size.width / width / MediaQuery.devicePixelRatioOf(context);
    final face = FittedBox(
      child: PlayerCardFace(card: widget.card, light: _light, level: _was, sweep: _level, pixel: pixel),
    );
    final back = FittedBox(
      child: PlayerCardBack(card: widget.card, light: _light, mine: widget.mine),
    );
    return GestureDetector(
      onTap: _tap,
      onPanUpdate: _drag,
      onPanEnd: (_) => _letGo(),
      onPanCancel: _letGo,
      child: SizedBox(
        width: width,
        height: height,
        child: AnimatedBuilder(
          animation: Listenable.merge([_light, _enter, _flip]),
          builder: (context, _) {
            final came = Curves.easeOutBack.transform(_enter.value);
            final flipped = _flip.value > 0.5;
            final angle = (1 - came) * 1.25 + _held.dx * 0.16 + _turn.dx * 0.55 + _flip.value * pi - (flipped ? pi : 0);
            return Opacity(
              opacity: (_enter.value * 2.5).clamp(0, 1).toDouble(),
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.0011)
                  ..rotateY(-angle)
                  ..rotateX(_held.dy * 0.1 + _turn.dy * 0.4),
                child: flipped ? back : face,
              ),
            );
          },
        ),
      ),
    );
  }
}
