import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/venues/venue_screen.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _bar({String label = 'احجز موعداً', double scale = 1}) => MaterialApp(
  theme: buildTheme(Palette.darkPalette),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: MediaQuery(
      data: MediaQueryData(size: const Size(390, 844), textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Expanded(child: Text('من 30,000 د.ع / ساعة', maxLines: 1, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 12),
                BookButton(label: label, onTap: () {}),
              ],
            ),
          ),
        ),
      ),
    ),
  ),
);

RenderParagraph _label(WidgetTester tester, String label) => tester.renderObject<RenderParagraph>(find.text(label));

void main() {
  // The test font gives every letter the width of a capital: «احجز» fits on
  // one line, «احجز موعداً» doesn't (a real Arabic font fits both words).
  testWidgets('the book button lays its label out within a set width, as wide as the label', (tester) async {
    await tester.pumpWidget(_bar(label: 'احجز'));
    final p = _label(tester, 'احجز');
    // Laid out with no limit, the label was measured and laid out again at
    // exactly its own width, and on iPhone its last word fell to a hidden line.
    expect(p.constraints.maxWidth.isFinite, isTrue);
    expect(p.didExceedMaxLines, isFalse);
    expect(p.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 4)).map((b) => b.top).toSet(), hasLength(1));
    // As wide as its label, not stretched over the bar.
    expect(tester.getSize(find.byType(BookButton)).width, lessThan(150));
    expect(tester.getSize(find.byType(BookButton)).height, 52);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a label too long for the button goes onto another line, all of it, and the button grows', (tester) async {
    await tester.pumpWidget(_bar());
    final p = _label(tester, 'احجز موعداً');
    expect(p.constraints.maxWidth.isFinite, isTrue);
    expect(p.didExceedMaxLines, isFalse);
    expect(tester.getSize(find.byType(BookButton)).height, greaterThan(52));
    expect(tester.getSize(find.byType(BookButton)).width, lessThanOrEqualTo(390 * 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a large text size never cuts the label or breaks the bar', (tester) async {
    await tester.pumpWidget(_bar(label: 'احجز', scale: 2.2));
    expect(_label(tester, 'احجز').didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });
}
