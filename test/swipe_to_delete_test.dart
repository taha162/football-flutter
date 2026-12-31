import 'package:al_malab/core/theme.dart';
import 'package:al_malab/ui/icons.dart';
import 'package:al_malab/ui/swipe_to_delete.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Six cards in a list, each to be swiped away; a tap on one is noted.
class _Cards extends StatefulWidget {
  const _Cards({required this.opened, required this.deleted, required this.kept});

  final List<int> opened, deleted;

  /// Those that can't be deleted.
  final Set<int> kept;

  @override
  State<_Cards> createState() => _CardsState();
}

class _CardsState extends State<_Cards> {
  final rows = [for (var i = 1; i <= 12; i++) i];

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    children: [
      for (final i in rows)
        SwipeToDelete(
          key: ValueKey(i),
          label: 'حذف الإشعار',
          gap: 8,
          onDelete: () => setState(() {
            widget.deleted.add(i);
            if (!widget.kept.contains(i)) rows.remove(i);
          }),
          child: GestureDetector(
            onTap: () => widget.opened.add(i),
            child: Container(height: 92, color: const Color(0xFF222222), alignment: Alignment.center, child: Text('بطاقة $i')),
          ),
        ),
    ],
  );
}

void main() {
  late List<int> opened, deleted;
  final kept = <int>{};
  setUp(kept.clear);
  Future<void> show(WidgetTester tester, {bool still = false}) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    opened = [];
    deleted = [];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.darkPalette),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
        home: Scaffold(
          body: _Cards(opened: opened, deleted: deleted, kept: kept),
        ),
      ),
    );
  }

  Finder card(int i) => find.text('بطاقة $i');
  final bin = find.byIcon(PhFill.trash);

  testWidgets('a short pull holds the button open; a touch elsewhere only closes it', (tester) async {
    await show(tester);
    final home = tester.getCenter(card(2)).dx;
    await tester.drag(card(2), const Offset(-80, 0));
    await tester.pumpAndSettle();
    // The round button and the space beside it.
    expect(tester.getCenter(card(2)).dx, closeTo(home - 62, 0.5));
    expect(tester.getCenter(bin), offsetMoreOrLessEquals(Offset(370 - 26, 100 + 46 - 11), epsilon: 1));
    await tester.tap(card(4));
    await tester.pumpAndSettle();
    expect(opened, isEmpty, reason: 'it only closes the open one');
    expect(tester.getCenter(card(2)).dx, home);
    expect(bin, findsNothing);
    await tester.tap(card(4));
    expect(opened, [4]);
    // A touch on the open card itself closes it too, and so does scrolling.
    await tester.drag(card(2), const Offset(-80, 0));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(card(2)));
    await tester.pumpAndSettle();
    expect(opened, [4]);
    expect(bin, findsNothing);
    await tester.drag(card(2), const Offset(-80, 0));
    await tester.pumpAndSettle();
    await tester.drag(card(2), const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(opened, [4]);
    expect(deleted, isEmpty);
    expect(bin, findsNothing);
  });

  testWidgets('one is open at a time, either way', (tester) async {
    await show(tester);
    await tester.drag(card(1), const Offset(-80, 0));
    await tester.pumpAndSettle();
    await tester.drag(card(3), const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(bin, findsOneWidget);
    expect(tester.getCenter(bin), offsetMoreOrLessEquals(Offset(20 + 26, 200 + 46 - 11), epsilon: 1));
    // In one pull it comes back to its place, not out the other side.
    await tester.drag(card(3), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(deleted, isEmpty);
    expect(bin, findsNothing);
  });

  testWidgets('dragged on, the button stretches and the bin runs to its end; back again it is kept', (tester) async {
    await show(tester);
    final finger = await tester.startGesture(tester.getCenter(card(1)) + const Offset(120, 0));
    await finger.moveBy(const Offset(-30, 0));
    await finger.moveBy(const Offset(-130, 0));
    await tester.pump(const Duration(milliseconds: 400));
    final middle = tester.getCenter(bin).dx, edge = tester.getCenter(card(1)).dx + 175;
    expect(middle, closeTo((370 + edge + 10) / 2, 1), reason: 'in the middle of the stretched button');
    await finger.moveBy(const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(bin).dx, closeTo(tester.getCenter(card(1)).dx + 175 + 10 + 26, 1), reason: 'at its far end');
    await finger.moveBy(const Offset(130, 0));
    await tester.pumpAndSettle();
    await finger.up();
    await tester.pumpAndSettle();
    expect(deleted, isEmpty);
    expect(card(1), findsOneWidget);
  });

  testWidgets('let go past the middle it flies out, and those under it close the gap', (tester) async {
    await show(tester);
    final second = tester.getTopLeft(card(2)).dy;
    await tester.drag(card(1), const Offset(-230, 0));
    var last = second;
    for (var i = 0; i < 40 && deleted.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final y = tester.getTopLeft(card(2)).dy;
      expect(y, lessThanOrEqualTo(last + 0.01));
      last = y;
    }
    expect(deleted, [1]);
    expect(last, closeTo(second - 100, 0.5), reason: 'its room and the gap under it are closed before it goes');
    await tester.pumpAndSettle();
    expect(card(1), findsNothing);
    expect(tester.getTopLeft(card(2)).dy, closeTo(second - 100, 0.5));
  });

  testWidgets('one that could not be deleted comes back whole', (tester) async {
    kept.add(1);
    await show(tester);
    final home = tester.getCenter(card(1)), second = tester.getCenter(card(2));
    await tester.drag(card(1), const Offset(-230, 0));
    await tester.pumpAndSettle();
    expect(deleted, [1]);
    expect(tester.getCenter(card(1)), home);
    expect(tester.getCenter(card(2)), second);
    expect(bin, findsNothing);
    await tester.tap(card(1));
    expect(opened, [1]);
  });

  testWidgets('reduced motion: the same, without the flying', (tester) async {
    await show(tester, still: true);
    await tester.drag(card(1), const Offset(-80, 0));
    await tester.pump();
    await tester.tap(bin);
    await tester.pump();
    expect(deleted, [1]);
  });

  testWidgets('a screen reader has it as an action of the card', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester);
    final node = tester.getSemantics(card(1));
    expect(node, isSemantics(customActions: const [CustomSemanticsAction(label: 'حذف الإشعار')]));
    tester.semantics.customAction(find.semantics.byLabel('بطاقة 1'), const CustomSemanticsAction(label: 'حذف الإشعار'));
    await tester.pumpAndSettle();
    expect(deleted, [1]);
    handle.dispose();
  });
}
