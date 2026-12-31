import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The iPhone's own Arabic font for the app's text. Flutter writes Latin
/// letters in the system font by itself, but falls back to an old one (Geeza
/// Pro) for Arabic; the iPhone side (`MalaabFont` in AppDelegate.swift) hands
/// over the font the phone writes Arabic with. Android finds its own.
abstract final class PhoneFont {
  static const _channel = MethodChannel('malaab/font');
  static const _arabic = 'PhoneArabic';

  /// The system font's name, first in every text once the Arabic one is
  /// loaded; null (the theme's own) before that and on Android.
  static String? family;

  /// Where the letters [family] lacks come from.
  static List<String>? fallback;

  /// Before the first page. Without it (an older build, a phone that gives no
  /// font) the app's text stays as Flutter draws it.
  static Future<void> load() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      final font = await _channel.invokeMapMethod<String, Object?>('load').timeout(const Duration(seconds: 2));
      final bytes = font?['arabic'];
      final name = font?['family'];
      if (bytes is! Uint8List || bytes.isEmpty || name is! String || name.isEmpty) return;
      await (FontLoader(_arabic)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      family = name;
      fallback = const [_arabic];
    } catch (_) {
      // Flutter's own choice of fonts.
    }
  }
}

/// San Francisco's own spacing at [size]: the iPhone sets it tighter as the
/// text grows, which Flutter leaves to the app. For text without Arabic
/// letters only: spacing pulls at their joins.
double sanFranciscoSpacing(double size) => switch (size) {
  < 12.5 => 0,
  < 13.5 => -0.08,
  < 14.5 => -0.15,
  < 15.5 => -0.23,
  < 16.5 => -0.31,
  < 20.5 => -0.43,
  < 21.5 => -0.36,
  < 22.5 => -0.26,
  < 23.5 => -0.1,
  _ => 0,
};

final _arabic = RegExp('[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFC]');

/// Whether [text] has Arabic letters (or Arabic marks) in it.
bool hasArabic(String text) => _arabic.hasMatch(text);

/// The letter spacing of a text in the phone's font: none for Arabic (and on
/// Android), San Francisco's own for the rest on iPhone.
double phoneSpacing(String text, double size) => defaultTargetPlatform == TargetPlatform.iOS && !hasArabic(text) ? sanFranciscoSpacing(size) : 0;
