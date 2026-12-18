import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:al_malab/ui/motion_icons.dart';

Widget _wrap(Widget child, {bool reduce = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduce),
    child: Center(child: child),
  ),
);

double _angle(WidgetTester t) {
  final r = t.widget<Transform>(find.descendant(of: find.byType(RingIcon), matching: find.byType(Transform)).first);
  return r.transform.getRotation().entry(1, 0);
}

void main() {
  testWidgets('the bell rings when a notification comes in, and settles', (t) async {
    await t.pumpWidget(_wrap(const RingIcon(count: 0, child: Icon(Icons.notifications))));
    expect(_angle(t), 0);
    await t.pumpWidget(_wrap(const RingIcon(count: 1, child: Icon(Icons.notifications))));
    await t.pump(const Duration(milliseconds: 60));
    expect(_angle(t).abs(), greaterThan(0.05));
    await t.pumpAndSettle();
    expect(_angle(t), 0);
  });

  testWidgets('the bell keeps still when the phone asks for less motion', (t) async {
    await t.pumpWidget(_wrap(const RingIcon(count: 0, child: Icon(Icons.notifications)), reduce: true));
    await t.pumpWidget(_wrap(const RingIcon(count: 2, child: Icon(Icons.notifications)), reduce: true));
    await t.pump(const Duration(milliseconds: 60));
    expect(_angle(t), 0);
  });

  testWidgets('a picked icon springs up and lands at full size', (t) async {
    await t.pumpWidget(_wrap(const PopIcon(child: Icon(Icons.home))));
    await t.pumpAndSettle();
    final scale = t.widgetList<Transform>(find.descendant(of: find.byType(PopIcon), matching: find.byType(Transform))).last;
    expect(scale.transform.getMaxScaleOnAxis(), closeTo(1, 0.001));
  });
}
