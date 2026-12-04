import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder, CupertinoTextThemeData, NoDefaultCupertinoThemeData;
import 'package:material_ui/material_ui.dart';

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

  bool get dark => brightness == Brightness.dark;

  static const light = Palette(
    brightness: Brightness.light,
    bg: Color(0xFFF4F7F1),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFEEF3EA),
    surface3: Color(0xFFE2EADC),
    line: Color(0xFFDFE7DA),
    lineStrong: Color(0xFFC6D3BF),
    ink: Color(0xFF0F1A12),
    muted: Color(0xFF55665A),
    faint: Color(0xFF8A998E),
    accent: Color(0xFFB8F23F),
    accentInk: Color(0xFF0A0E0B),
    accentText: Color(0xFF3A7D14),
    pitch: Color(0xFF2F8A4C),
    pitchDeep: Color(0xFF1D5E32),
    danger: Color(0xFFD64545),
    warning: Color(0xFFB86E00),
    success: Color(0xFF1F9D55),
    info: Color(0xFF2B6CB0),
    mine: Color(0xFFDCF8B9),
  );

  static const darkPalette = Palette(
    brightness: Brightness.dark,
    bg: Color(0xFF0A0E0B),
    surface: Color(0xFF111712),
    surface2: Color(0xFF172019),
    surface3: Color(0xFF1E2A21),
    line: Color(0xFF263329),
    lineStrong: Color(0xFF34453A),
    ink: Color(0xFFE9F1EB),
    muted: Color(0xFF9DAEA3),
    faint: Color(0xFF6F8276),
    accent: Color(0xFFB8F23F),
    accentInk: Color(0xFF0A0E0B),
    accentText: Color(0xFFB8F23F),
    pitch: Color(0xFF1F6B3A),
    pitchDeep: Color(0xFF123F22),
    danger: Color(0xFFFF6B6B),
    warning: Color(0xFFFFB547),
    success: Color(0xFF4ADE80),
    info: Color(0xFF6CB8FF),
    mine: Color(0xFF1F4D2B),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) => t < 0.5 || other == null ? this : other;
}

/// The fonts the site uses: Cairo for text, Barlow Condensed for scoreboard numbers.
abstract final class Fonts {
  static const text = 'Cairo';
  static const score = 'BarlowCondensed';
}

extension PaletteOf on BuildContext {
  Palette get colors => Theme.of(this).extension<Palette>() ?? Palette.light;
}

ThemeData buildTheme(Palette p) {
  final scheme = ColorScheme.fromSeed(
    seedColor: p.pitch,
    brightness: p.brightness,
  ).copyWith(primary: p.pitch, onPrimary: Colors.white, secondary: p.accent, onSecondary: p.accentInk, surface: p.surface, onSurface: p.ink, error: p.danger);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: p.brightness, fontFamily: Fonts.text);
  return base.copyWith(
    scaffoldBackgroundColor: p.bg,
    // Apple's own controls (alerts, pickers) in the app's font and colours.
    cupertinoOverrideTheme: NoDefaultCupertinoThemeData(
      brightness: p.brightness,
      primaryColor: p.dark ? p.accent : p.pitch,
      textTheme: CupertinoTextThemeData(
        textStyle: TextStyle(fontFamily: Fonts.text, fontSize: 16, color: p.ink),
        actionTextStyle: TextStyle(fontFamily: Fonts.text, fontSize: 16, color: p.info),
      ),
    ),
    extensions: [p],
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w700, fontSize: 17, color: p.ink),
    ),
    textTheme: base.textTheme.apply(bodyColor: p.ink, displayColor: p.ink, fontFamily: Fonts.text),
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
