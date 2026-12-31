import 'dart:ui' show TextDirection;

import 'phone_font.dart' show hasArabic;

final _letter = RegExp(r'\p{L}', unicode: true);

/// The way a text runs, from its first letter (the site's dir="auto"); null
/// when it has none (digits, emoji): the page's own way.
TextDirection? directionOf(String text) {
  final first = _letter.firstMatch(text);
  if (first == null) return null;
  return hasArabic(first[0]!) || _hebrew.hasMatch(first[0]!) ? TextDirection.rtl : TextDirection.ltr;
}

final _hebrew = RegExp('[\u0590-\u05FF\u0700-\u074F]');

/// A text with letters and none of them Arabic: a name, an address or a
/// sentence that has to run left to right inside an Arabic page (its last dot
/// and its … at its right end).
bool leftToRight(String text) => !hasArabic(text) && directionOf(text) == TextDirection.ltr;
