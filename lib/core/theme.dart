import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder, CupertinoTextThemeData, NoDefaultCupertinoThemeData;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'phone_font.dart';

/// The two palettes from the site's brand (the lime of the logo, the pitch's
/// green), the same values as the React Native app. Light by default, dark
/// when the phone is dark.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.line,
    required this.lineStrong,
    required this.ink,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accentInk,
    required this.accentText,
    required this.pitch,
    required this.pitchDeep,
    required this.danger,
    required this.warning,
    required this.success,
    required this.info,
    required this.mine,
    required this.stadium,
  });

  final Brightness brightness;
  final Color bg, surface, surface2, surface3, line, lineStrong, ink, muted, faint;

  /// The lime: fills (buttons, badges), with [accentInk] on it.
  final Color accent, accentInk;

  /// Lime as text or an icon on the page: readable on both backgrounds.
  final Color accentText;
  final Color pitch, pitchDeep, danger, warning, success, info;

  /// My message's bubble.
  final Color mine;

  /// Deep stadium forest: the dark pill of main buttons in light mode, the
  /// player card, the hero banners.
  final Color stadium;

  /// The main call to action: a dark pill in light mode, a lime one in dark.
  Color get cta => dark ? accent : stadium;
  Color get onCta => dark ? accentInk : Colors.white;

  /// The round badge at the end of a main button (the other of the two).
  Color get ctaBadge => dark ? stadium : accent;
  Color get onCtaBadge => dark ? accent : stadium;

  bool get dark => brightness == Brightness.dark;

  static const light = Palette(
    brightness: Brightness.light,
    // A white page; cards are a soft grey fill on it, flat, with no border
    // or shadow.
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFF4F5F2),
    surface2: Color(0xFFECEEE9),
    surface3: Color(0xFFE3E6DF),
    line: Color(0x0F0D261A),
    lineStrong: Color(0x240D261A),
    ink: Color(0xFF0D1B14),
    muted: Color(0xFF5C6B63),
    faint: Color(0xFF8C9A92),
    accent: Color(0xFFBFF53B),
    accentInk: Color(0xFF0A0E0B),
    accentText: Color(0xFF3A7D14),
    pitch: Color(0xFF2F8A4C),
    pitchDeep: Color(0xFF1D5E32),
    danger: Color(0xFFD64545),
    warning: Color(0xFFB86E00),
    success: Color(0xFF1F9D55),
    info: Color(0xFF2B6CB0),
    mine: Color(0xFFDCF98E),
    stadium: Color(0xFF0E2419),
  );

  static const darkPalette = Palette(
    brightness: Brightness.dark,
    bg: Color(0xFF090E0C),
    surface: Color(0xFF131C18),
    surface2: Color(0xFF18231E),
    surface3: Color(0xFF1F2B25),
    line: Color(0x12FFFFFF),
    lineStrong: Color(0x24FFFFFF),
    ink: Color(0xFFF4F7F5),
    muted: Color(0xFF8E9F96),
    faint: Color(0xFF66766D),
    accent: Color(0xFFBFF53B),
    accentInk: Color(0xFF0D1B14),
    accentText: Color(0xFFBFF53B),
    pitch: Color(0xFF1F6B3A),
    pitchDeep: Color(0xFF123F22),
    danger: Color(0xFFFF6B6B),
    warning: Color(0xFFFFB547),
    success: Color(0xFF4ADE80),
    info: Color(0xFF6CB8FF),
    mine: Color(0xFF1F4D2B),
    stadium: Color(0xFF0E2419),
  );

  @override
  Palette copyWith({Color? ink, Color? muted, Color? faint, Color? accentText}) => Palette(
    brightness: brightness,
    bg: bg,
    surface: surface,
    surface2: surface2,
    surface3: surface3,
    line: line,
    lineStrong: lineStrong,
    ink: ink ?? this.ink,
    muted: muted ?? this.muted,
    faint: faint ?? this.faint,
    accent: accent,
    accentInk: accentInk,
    accentText: accentText ?? this.accentText,
    pitch: pitch,
    pitchDeep: pitchDeep,
    danger: danger,
    warning: warning,
    success: success,
    info: info,
    mine: mine,
    stadium: stadium,
  );

  /// The colours for text and icons that sit on the lime: dark, in light
  /// and dark mode alike (white on lime can't be read).
  Palette get onAccent => copyWith(ink: accentInk, muted: accentInk.withValues(alpha: 0.68), faint: accentInk.withValues(alpha: 0.5), accentText: accentInk);

  @override
  Palette lerp(Palette? other, double t) => t < 0.5 || other == null ? this : other;
}

/// Text is in the phone's own font (San Francisco on iPhone, the system
/// font on Android), which the theme's text styles name (core/phone_font.dart);
/// Barlow Condensed is kept for the scoreboard's numbers.
abstract final class Fonts {
  static const String? text = null;
  static const score = 'BarlowCondensed';

  /// Equal-width digits, so scores, prices and timers don't jiggle as they change.
  static const tabular = [FontFeature.tabularFigures()];
}

/// The app's motion vocabulary: one strong ease-out for anything the system moves.
abstract final class Motion {
  static const easeOut = Cubic(0.23, 1, 0.32, 1);
}

/// What is inside reads on the lime: its text and icons turn dark.
class OnAccent extends StatelessWidget {
  const OnAccent({super.key, required this.child, this.on = true});

  final Widget child;

  /// False leaves the colours as they are (for a choice that isn't chosen).
  final bool on;

  @override
  Widget build(BuildContext context) {
    if (!on) return child;
    final theme = Theme.of(context);
    final p = context.colors.onAccent;
    return Theme(
      data: theme.copyWith(extensions: [p]),
      child: IconTheme.merge(
        data: IconThemeData(color: p.ink),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: p.ink),
          child: child,
        ),
      ),
    );
  }
}

extension PaletteOf on BuildContext {
  Palette get colors => Theme.of(this).extension<Palette>() ?? Palette.light;
}

ThemeData buildTheme(Palette p) {
  final scheme = ColorScheme.fromSeed(
    seedColor: p.pitch,
    brightness: p.brightness,
  ).copyWith(primary: p.pitch, onPrimary: Colors.white, secondary: p.accent, onSecondary: p.accentInk, surface: p.surface, onSurface: p.ink, error: p.danger);
  // No spacing between letters: Material's own pulls Arabic's joins apart.
  final type = Typography.material2021(platform: defaultTargetPlatform, colorScheme: scheme);
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: p.brightness,
    typography: type.copyWith(
      englishLike: type.englishLike.apply(letterSpacingFactor: 0),
      dense: type.dense.apply(letterSpacingFactor: 0),
      tall: type.tall.apply(letterSpacingFactor: 0),
    ),
  );
  return base.copyWith(
    scaffoldBackgroundColor: p.bg,
    // Apple's own controls (alerts, pickers) in the app's font and colours.
    cupertinoOverrideTheme: NoDefaultCupertinoThemeData(
      brightness: p.brightness,
      primaryColor: p.dark ? p.accent : p.pitch,
      textTheme: CupertinoTextThemeData(
        textStyle: TextStyle(fontFamily: PhoneFont.family, fontFamilyFallback: PhoneFont.fallback, fontSize: 16, color: p.ink),
        actionTextStyle: TextStyle(fontFamily: PhoneFont.family, fontFamilyFallback: PhoneFont.fallback, fontSize: 16, color: p.info),
      ),
    ),
    extensions: [p],
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontFamily: PhoneFont.family,
        fontFamilyFallback: PhoneFont.fallback,
        fontWeight: FontWeight.w700,
        fontSize: 17,
        letterSpacing: 0,
        color: p.ink,
      ),
    ),
    textTheme: base.textTheme.apply(bodyColor: p.ink, displayColor: p.ink, fontFamily: PhoneFont.family, fontFamilyFallback: PhoneFont.fallback),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: p.lineStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: p.lineStrong),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: p.pitch, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: p.danger),
      ),
      hintStyle: TextStyle(color: p.faint),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: PredictiveBackPageTransitionsBuilder(), TargetPlatform.iOS: CupertinoPageTransitionsBuilder()},
    ),
  );
}
