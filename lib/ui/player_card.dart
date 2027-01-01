import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:material_ui/material_ui.dart';

import '../core/texts.dart';
import '../core/theme.dart';
import '../data/player_card.dart';
import 'icons.dart';
import 'logo.dart';

/// The foil (shaders/player_card.frag), read once. Until it is there, or on a
/// phone that can't run it, the card is painted in plain colours; it shines
/// from the moment the foil arrives.
abstract final class CardFoil {
  static final _program = ValueNotifier<ui.FragmentProgram?>(null);
  static Future<void>? _reading;

  @visibleForTesting
  static Future<ui.FragmentProgram> Function() read = () => ui.FragmentProgram.fromAsset('shaders/player_card.frag');

  static ui.FragmentProgram? get program => _program.value;
  static Listenable get arrives => _program;

  static Future<void> load() => program != null
      ? Future.value()
      : _reading ??= () async {
          try {
            final foil = await read();
            await _warm(foil);
            _program.value = foil;
          } catch (e) {
            debugPrint('card foil: $e');
          }
        }();

  /// The phone prepares a shader the first time it is drawn, and holds the
  /// screen meanwhile: that first time is one dot nobody sees.
  static Future<void> _warm(ui.FragmentProgram foil) async {
    final recorder = ui.PictureRecorder();
    final shader = foil.fragmentShader();
    Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 1, 1), Paint()..shader = shader);
    final picture = recorder.endRecording();
    (await picture.toImage(1, 1)).dispose();
    picture.dispose();
    shader.dispose();
  }
}

/// The player's card, always drawn at [size] and scaled to where it is put,
/// so it is the same on the page, on another player's page and in a story.
/// [light] is where the light falls (-1 to 1): the phone's tilt or a finger.
class PlayerCardFace extends StatelessWidget {
  const PlayerCardFace({super.key, required this.card, required this.light, this.level, this.sweep, this.pixel = 0.5, this.on});

  static const size = Size(340, 484);

  /// The centre circle, around the player's picture.
  static const circle = Offset(170, 186);
  static const radius = 88.0;

  final PlayerCardData card;
  final ValueListenable<Offset> light;

  /// Another level's look (the one before, as a new one arrives).
  final CardLevel? level;

  /// A new level passing over the card, 0 to 1.
  final Animation<double>? sweep;

  /// One pixel of the picture made, in the card's units: how soft its edges are.
  final double pixel;

  /// The day a picture of it was made, in the logo tile's place: a story
  /// carries the whole logo already, and the card goes on changing.
  final String? on;

  @override
  Widget build(BuildContext context) {
    final look = level ?? card.level;
    final numbers = [
      (card.matches, 'المباريات'),
      if (card.keeper) (card.cleanSheets, 'شباك نظيفة') else (card.goals, 'الأهداف'),
      if (card.keeper) (card.goals, 'الأهداف') else (card.assists, 'الصناعة'),
      if (!card.keeper && card.cleanSheets > 0) (card.cleanSheets, 'شباك نظيفة') else if (card.keeper) (card.assists, 'الصناعة'),
    ];
    final position = card.positions.firstOrNull;
    final under = [if (position != null) st('enums.position.$position'), ?card.city].join('، ');
    const white = Colors.white;
    return Semantics(
      container: true,
      image: true,
      label: [
        'كارت ${card.name}',
        'المستوى ${look.label}',
        if (under.isNotEmpty) under,
        if (card.rating != null) 'التقييم ${card.rating!.toStringAsFixed(1)} من 5',
        for (final (n, label) in numbers) '$label $n',
      ].join('، '),
      child: ExcludeSemantics(
        child: MediaQuery.withNoTextScaling(
          child: SizedBox.fromSize(
            size: size,
            child: CustomPaint(
              painter: _FoilPainter(look, light, sweep, pixel),
              child: Stack(
                children: [
                  // The rating, or nothing until there are enough of them.
                  if (card.rating != null)
                    PositionedDirectional(
                      top: 24,
                      start: 28,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                card.rating!.toStringAsFixed(1),
                                style: const TextStyle(fontFamily: Fonts.score, fontWeight: FontWeight.w700, fontSize: 44, height: 1, color: white),
                              ),
                              const SizedBox(width: 4),
                              Icon(PhFill.star, size: 17, color: look.foil),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text('التقييم', style: _small(white.withValues(alpha: 0.75))),
                        ],
                      ),
                    ),
                  if (on == null)
                    const PositionedDirectional(
                      top: 27,
                      end: 28,
                      child: SizedBox(
                        width: 46 * LogoMark.width / LogoMark.height,
                        height: 46,
                        child: CustomPaint(painter: _Tile()),
                      ),
                    )
                  else
                    PositionedDirectional(
                      top: 31,
                      end: 28,
                      child: Text(
                        on!,
                        style: TextStyle(fontFamily: Fonts.score, fontWeight: FontWeight.w600, fontSize: 18, height: 1, color: white.withValues(alpha: 0.85)),
                      ),
                    ),
                  // The picture in the centre circle; the circle lights up with the way made to the next level.
                  Positioned.fromRect(
                    rect: Rect.fromCircle(center: circle, radius: radius),
                    child: CustomPaint(
                      painter: _Ring(look, look.progress(card.matches)),
                      child: Padding(
                        padding: const EdgeInsets.all(9),
                        child: ClipOval(
                          child: _Photo(card: card, level: look),
                        ),
                      ),
                    ),
                  ),
                  // The level, worn as a captain's armband across the circle's foot.
                  Positioned(
                    top: circle.dy + radius - 15,
                    left: 0,
                    right: 0,
                    child: Center(child: _Armband(look)),
                  ),
                  Positioned(
                    top: 306,
                    left: 26,
                    right: 26,
                    child: Column(
                      children: [
                        SizedBox(
                          height: 42,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              card.name,
                              maxLines: 1,
                              style: const TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w800, fontSize: 29, height: 1.3, color: white),
                            ),
                          ),
                        ),
                        if (under.isNotEmpty)
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(under, maxLines: 1, style: _small(white.withValues(alpha: 0.78), 15)),
                          ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 34,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (i, (n, label)) in numbers.indexed) ...[
                          if (i > 0) Container(width: 1, height: 40, margin: const EdgeInsets.only(top: 5), color: look.foil.withValues(alpha: 0.22)),
                          Expanded(
                            child: Column(
                              children: [
                                SizedBox(
                                  height: 42,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '$n',
                                      style: const TextStyle(fontFamily: Fonts.score, fontWeight: FontWeight.w700, fontSize: 38, height: 1.1, color: white),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 3),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(label, maxLines: 1, style: _small(look.foil.withValues(alpha: 0.9), 12.5)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static TextStyle _small(Color color, [double size = 12.5]) =>
      TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w600, fontSize: size, height: 1.35, color: color);
}

/// The card's other side: the levels, and what is left to the next one.
class PlayerCardBack extends StatelessWidget {
  const PlayerCardBack({super.key, required this.card, required this.light, required this.mine});

  final PlayerCardData card;
  final ValueListenable<Offset> light;

  /// Only the owner reads what is left to the next level.
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final now = card.level;
    final ahead = levelAhead(card.matches);
    return MediaQuery.withNoTextScaling(
      child: SizedBox.fromSize(
        size: PlayerCardFace.size,
        child: CustomPaint(
          painter: _FoilPainter(now, light, null, 0.5, back: true),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 38, 28, 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'المستويات',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w800, fontSize: 24, height: 1.3, color: Colors.white),
                ),
                const SizedBox(height: 2),
                Text('كل مباراة تلعبها تقرّبك من التالي', textAlign: TextAlign.center, style: PlayerCardFace._small(Colors.white.withValues(alpha: 0.7), 13)),
                const SizedBox(height: 14),
                for (final l in CardLevel.values.reversed)
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: ShapeDecoration(
                        color: l == now ? l.foil.withValues(alpha: 0.16) : Colors.transparent,
                        shape: RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(color: l == now ? l.foil.withValues(alpha: 0.7) : Colors.white.withValues(alpha: 0.08)),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: l.holo > 0
                                  ? const SweepGradient(
                                      colors: [
                                        Color(0xFFFF8FB1),
                                        Color(0xFFFFE48F),
                                        Color(0xFF9CF7B0),
                                        Color(0xFF8FCBFF),
                                        Color(0xFFD59CFF),
                                        Color(0xFFFF8FB1),
                                      ],
                                    )
                                  : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [l.foil, l.grass]),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              l.label,
                              style: TextStyle(
                                fontFamily: Fonts.text,
                                fontWeight: l == now ? FontWeight.w800 : FontWeight.w600,
                                fontSize: 17,
                                color: Colors.white.withValues(alpha: card.matches >= l.from ? 1 : 0.6),
                              ),
                            ),
                          ),
                          Text(l.from == 0 ? 'البداية' : 'من ${l.from} مباراة', style: PlayerCardFace._small(Colors.white.withValues(alpha: 0.7), 13)),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 22,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(mine && ahead != null ? ahead : 'المستوى الآن: ${now.label}', style: PlayerCardFace._small(now.foil, 14.5)),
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

class _Armband extends StatelessWidget {
  const _Armband(this.level);

  final CardLevel level;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 3, 18, 4),
    decoration: ShapeDecoration(
      color: level.foil,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: level.deep, width: 3, strokeAlign: BorderSide.strokeAlignOutside),
      ),
    ),
    child: Text(
      level.label,
      style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w800, fontSize: 15.5, height: 1.35, color: level.deep),
    ),
  );
}

/// The player's picture, or their first letter.
class _Photo extends StatelessWidget {
  const _Photo({required this.card, required this.level});

  final PlayerCardData card;
  final CardLevel level;

  @override
  Widget build(BuildContext context) {
    final letter = Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [level.grass, level.deep]),
      ),
      child: Text(
        card.name.isEmpty ? '?' : card.name.characters.first,
        style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w800, fontSize: 74, height: 1.2, color: level.foil),
      ),
    );
    final photo = cardPhoto(card);
    if (photo == null) return letter;
    return Image(
      image: photo,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (_, child, frame, now) => now || frame != null ? child : letter,
      errorBuilder: (_, _, _) => letter,
    );
  }
}

/// The picture at the size a story needs; read before the story is made.
ImageProvider? cardPhoto(PlayerCardData card) =>
    card.photo == null ? null : ResizeImage(CachedNetworkImageProvider(card.photo!), width: 540, policy: ResizeImagePolicy.fit);

/// The owner's logo tile, as they drew it.
class _Tile extends CustomPainter {
  const _Tile();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.height / LogoMark.height);
    paintLogoTile(canvas);
  }

  @override
  bool shouldRepaint(_Tile old) => false;
}

/// The centre circle, drawn in metal as far as the player has come.
class _Ring extends CustomPainter {
  const _Ring(this.level, this.made);

  final CardLevel level;
  final double made;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * pi, false, p..color = level.foil.withValues(alpha: 0.24));
    if (made > 0) canvas.drawArc(rect, -pi / 2, -2 * pi * made, false, p..color = level.foil);
  }

  @override
  bool shouldRepaint(_Ring old) => old.level != level || old.made != made;
}

class _FoilPainter extends CustomPainter {
  _FoilPainter(this.level, this.light, this.sweep, this.pixel, {this.back = false}) : super(repaint: Listenable.merge([light, sweep, CardFoil.arrives]));

  final CardLevel level;
  final ValueListenable<Offset> light;
  final Animation<double>? sweep;
  final double pixel;
  final bool back;

  /// The outline: a corner flag's arc out of each corner (as in the shader).
  static Path outline(Size size) {
    const r = Radius.circular(26);
    final w = size.width, h = size.height;
    return Path()
      ..moveTo(26, 0)
      ..lineTo(w - 26, 0)
      ..arcToPoint(Offset(w, 26), radius: r, clockwise: false)
      ..lineTo(w, h - 26)
      ..arcToPoint(Offset(w - 26, h), radius: r, clockwise: false)
      ..lineTo(26, h)
      ..arcToPoint(Offset(0, h - 26), radius: r, clockwise: false)
      ..lineTo(0, 26)
      ..arcToPoint(const Offset(26, 0), radius: r, clockwise: false)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final program = CardFoil.program;
    if (program == null) {
      canvas.drawPath(
        outline(size),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [level.grass, level.deep],
          ).createShader(Offset.zero & size),
      );
      canvas.drawPath(
        outline(size),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = level.foil,
      );
      return;
    }
    final at = light.value;
    final shader = program.fragmentShader();
    final values = [
      size.width, size.height, //
      at.dx, at.dy,
      for (final c in [level.deep, level.grass, level.foil]) ...[c.r, c.g, c.b],
      level.holo, back ? level.glitter * 0.4 : level.glitter, sweep?.value ?? 0, pixel,
      // The back has no circle: its line would run behind the levels.
      if (back) ...[-1000, -1000, 1] else ...[PlayerCardFace.circle.dx, PlayerCardFace.circle.dy, PlayerCardFace.radius + 5],
    ];
    for (final (i, v) in values.indexed) {
      shader.setFloat(i, v.toDouble());
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    if (back) canvas.drawPath(outline(size), Paint()..color = level.deep.withValues(alpha: 0.55));
    shader.dispose();
  }

  @override
  bool shouldRepaint(_FoilPainter old) => old.level != level || old.light != light || old.sweep != sweep || old.pixel != pixel || old.back != back;
}

/// The card as an icon, drawn as the others beside it are: its own outline
/// (an arc out of each corner), leaning a little, with the player in it.
class CardGlyph extends StatelessWidget {
  const CardGlyph({super.key, this.size = 22, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _GlyphPainter(color ?? context.colors.ink));
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // In the icon font's own measure: a square of 256, its lines 16 wide.
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / 256);
    canvas.rotate(-0.14);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    const w = 74.0, h = 102.0, r = Radius.circular(24);
    canvas.drawPath(
      Path()
        ..moveTo(-w + 24, -h)
        ..lineTo(w - 24, -h)
        ..arcToPoint(const Offset(w, -h + 24), radius: r, clockwise: false)
        ..lineTo(w, h - 24)
        ..arcToPoint(const Offset(w - 24, h), radius: r, clockwise: false)
        ..lineTo(-w + 24, h)
        ..arcToPoint(const Offset(-w, h - 24), radius: r, clockwise: false)
        ..lineTo(-w, -h + 24)
        ..arcToPoint(const Offset(-w + 24, -h), radius: r, clockwise: false)
        ..close(),
      line,
    );
    canvas.drawCircle(const Offset(0, -26), 30, line);
    canvas.drawLine(const Offset(-30, 52), const Offset(30, 52), line);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.color != color;
}

/// The card as an Instagram story, 1080 × 1920: on the pitch at night, over
/// the owner's logo with its slogan. All of it is inside what a story leaves
/// free of its own buttons.
class PlayerCardStory extends StatelessWidget {
  const PlayerCardStory({super.key, required this.card, required this.on});

  /// A third of the picture's size: it is made at three times this.
  static const size = Size(360, 640);

  final PlayerCardData card;

  /// The day it was made: 31/12/2026.
  final String on;

  @override
  Widget build(BuildContext context) {
    const width = 254.0;
    return SizedBox.fromSize(
      size: size,
      child: Theme(
        data: Theme.of(context).copyWith(brightness: Brightness.dark),
        child: CustomPaint(
          painter: _StadiumPainter(card.level),
          child: Column(
            children: [
              const SizedBox(height: 80),
              SizedBox(
                width: width,
                height: width * PlayerCardFace.size.height / PlayerCardFace.size.width,
                child: FittedBox(
                  child: PlayerCardFace(card: card, light: const AlwaysStoppedAnimation(Offset(0.24, -0.3)), pixel: 0.45, on: on),
                ),
              ),
              const SizedBox(height: 22),
              const BrandLogo(height: 92),
            ],
          ),
        ),
      ),
    );
  }
}

/// The night around the card: the pitch from the near end to the far one,
/// whole to the picture's edges, its mown stripes running to where they meet;
/// the centre circle around the logo; and the floodlights over all of it.
class _StadiumPainter extends CustomPainter {
  const _StadiumPainter(this.level);

  final CardLevel level;

  static const _night = Color(0xFF0A0E0B), _dark = Color(0xFF12351F), _light = Color(0xFF184528);

  /// Around the logo ([PlayerCardStory]'s, under the card).
  static const _circle = Rect.fromLTRB(28, 450, 332, 568);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, all = Offset.zero & size;
    canvas.drawRect(all, Paint()..color = _night);
    final far = h * 0.36, pitch = Rect.fromLTRB(0, far, w, h);
    canvas.save();
    canvas.clipRect(pitch);
    canvas.drawRect(pitch, Paint()..color = _dark);
    // Every other stripe, from the near edge to the point they all run to.
    final meet = Offset(w / 2, far - h * 0.12);
    const wide = 92.0;
    for (var i = -7; i <= 7; i += 2) {
      canvas.drawPath(
        Path()
          ..moveTo(meet.dx, meet.dy)
          ..lineTo(w / 2 + (i - 0.5) * wide, h)
          ..lineTo(w / 2 + (i + 0.5) * wide, h)
          ..close(),
        Paint()..color = _light,
      );
    }
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = Colors.white.withValues(alpha: 0.26);
    canvas.drawOval(_circle, line);
    // The halfway line, to the circle and no further: the logo is inside it.
    canvas.drawLine(Offset(0, _circle.center.dy), _circle.centerLeft, line);
    canvas.drawLine(_circle.centerRight, Offset(w, _circle.center.dy), line);
    canvas.restore();
    // The far end is lost in the night; the near one dims a little.
    canvas.drawRect(
      pitch,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_night, Color(0xB30A0E0B), Color(0x330A0E0B), Color(0x1A0A0E0B), Color(0x800A0E0B)],
          stops: [0, 0.2, 0.48, 0.72, 1],
        ).createShader(pitch),
    );
    // The floodlights: two heads of lamps, and their light.
    for (final side in const [-1, 1]) {
      final head = Offset(w / 2 + side * w * 0.37, 34);
      canvas.drawRect(
        all,
        Paint()
          ..shader = ui.Gradient.radial(
            head,
            210,
            [Colors.white.withValues(alpha: 0.3), Color.lerp(Colors.white, level.foil, 0.7)!.withValues(alpha: 0.09), level.foil.withValues(alpha: 0)],
            [0, 0.3, 1],
          ),
      );
      canvas.save();
      canvas.translate(head.dx, head.dy);
      canvas.rotate(side * 0.12);
      for (var row = 0; row < 2; row++) {
        for (var i = -2; i <= 2; i++) {
          final lamp = Offset(i * 11.0, row * 11.0 - 5.5);
          canvas.drawCircle(lamp, 6.5, Paint()..color = Colors.white.withValues(alpha: 0.18));
          canvas.drawCircle(lamp, 3.6, Paint()..color = Colors.white);
        }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_StadiumPainter old) => old.level != level;
}
