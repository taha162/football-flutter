import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/auth/sign_in_screen.dart';
import 'package:al_malab/ui/form.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:al_malab/ui/keyboard.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

/// The app as main.dart builds it, with a keyboard of [keyboard] points open.
Widget _app(Widget home, {TargetPlatform platform = TargetPlatform.iOS, double keyboard = 0}) => ProviderScope(
  child: MaterialApp(
    theme: buildTheme(Palette.light).copyWith(platform: platform),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(viewInsets: EdgeInsets.only(bottom: keyboard)),
      child: KeyboardHelper(child: child!),
    ),
    home: home,
  ),
);

class _Form extends StatefulWidget {
  const _Form({super.key});

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  final name = TextEditingController();
  final price = TextEditingController();

  @override
  Widget build(BuildContext context) => FormPage(
    title: 'تجربة',
    children: [
      Field(label: 'الاسم', controller: name),
      Field(label: 'السعر', controller: price, keyboardType: TextInputType.number),
      const SizedBox(height: 400),
    ],
  );
}

bool _keyboardUp() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  test('the keyboards without a return key are known', () {
    expect(keyboardNeedsDone(TextInputType.number), isTrue);
    expect(keyboardNeedsDone(const TextInputType.numberWithOptions(decimal: true)), isTrue);
    expect(keyboardNeedsDone(TextInputType.phone), isTrue);
    expect(keyboardNeedsDone(TextInputType.emailAddress), isFalse);
    expect(keyboardNeedsDone(TextInputType.text), isFalse);
    expect(keyboardNeedsDone(null), isFalse);
  });

  testWidgets('a tap on empty space puts the keyboard away', (tester) async {
    await tester.pumpWidget(_app(const _Form(), keyboard: 300));
    await tester.showKeyboard(find.byType(TextField).first);
    await tester.pump();
    expect(_keyboardUp(), isTrue);
    await tester.tapAt(const Offset(200, 300));
    await tester.pump();
    expect(_keyboardUp(), isFalse);
  });

  testWidgets('on iPhone the number pad gets «تم» above it; the letters keyboard and Android do not', (tester) async {
    await tester.pumpWidget(_app(const _Form(), keyboard: 300));
    await tester.showKeyboard(find.byType(TextField).first);
    await tester.pump();
    expect(find.text('تم'), findsNothing, reason: 'the letters keyboard has its own key');
    await tester.showKeyboard(find.byType(TextField).at(1));
    await tester.pump();
    expect(find.text('تم'), findsOneWidget);
    // Just above the keyboard.
    expect(tester.getBottomLeft(find.byType(LiquidGlass).last).dy, lessThanOrEqualTo(tester.view.physicalSize.height / tester.view.devicePixelRatio - 300));
    await tester.tap(find.text('تم'));
    await tester.pump();
    await tester.pump();
    expect(_keyboardUp(), isFalse);
    expect(find.text('تم'), findsNothing);

    await tester.pumpWidget(_app(const _Form(key: ValueKey('a')), platform: TargetPlatform.android, keyboard: 300));
    // The change of theme animates.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.showKeyboard(find.byType(TextField).at(1));
    await tester.pump();
    expect(find.text('تم'), findsNothing, reason: "Android's number pad has its own done key");
  });

  testWidgets('with the keyboard open on a small phone, the sign-in button can still be reached', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(320, 568) * 2;
    tester.view.devicePixelRatio = 2;
    await tester.pumpWidget(_app(const SignInScreen(), keyboard: 260));
    await tester.pumpAndSettle();
    await tester.showKeyboard(find.byType(TextField).first);
    await tester.pump();
    final button = find.text(st('auth.signIn'));
    await tester.ensureVisible(button.first);
    await tester.pump();
    final y = tester.getCenter(button.first).dy;
    expect(y, lessThan(568 - 260), reason: 'the button sits above the keyboard once scrolled to');
    expect(tester.takeException(), isNull);
  });
}
