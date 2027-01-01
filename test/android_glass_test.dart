import 'dart:math' as math;

import 'package:al_malab/core/theme.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance() + 0.05, b.computeLuminance() + 0.05);
  return math.max(x, y) / math.min(x, y);
}

void main() {
  // The bar of pages stands over anything: a white page, a dark card, a lime button.
  test('the words on Android\'s glass are read over anything', () {
    for (final (c, glass) in [(Palette.light, androidGlass.light), (Palette.darkPalette, androidGlass.dark)]) {
      for (final under in [Colors.white, Colors.black, Palette.darkPalette.accent, const Color(0xFF0B2A17)]) {
        final seen = Color.alphaBlend(glass.settings!.glassColor!, under);
        expect(_contrast(c.muted, seen), greaterThan(3), reason: 'dark ${c.dark}, over $under');
        expect(_contrast(c.ink, seen), greaterThan(7), reason: 'dark ${c.dark}, over $under');
      }
    }
  });
}
