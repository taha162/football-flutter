import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/deposit.dart';
import 'package:al_malab/features/venues/deposit_payment.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _booking = DepositBooking(
  id: 'b1',
  venueId: 'v1',
  venueName: 'ملعب النخيل',
  price: 30000,
  deposit: 5000,
  currency: 'IQD',
  instructions: 'حوّل على زين كاش 07701234567',
);

Widget _app(Widget child, {Palette palette = Palette.light}) => MaterialApp(
  theme: buildTheme(palette),
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: child,
);

void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));

  testWidgets("shows the venue's card and its Zain Cash, and waits for the receipt", (tester) async {
    await tester.pumpWidget(
      _app(
        const DepositPaymentScreen(
          booking: _booking,
          methods: DepositMethods(card: '9573289825', holder: 'مبشر رعد', zainCash: '07832417131'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('9573 2898 25'), findsOneWidget);
    expect(find.text('مبشر رعد'), findsOneWidget);
    expect(find.text('نسخ رقم الحساب'), findsOneWidget);
    expect(find.textContaining('المتبقي عند الملعب'), findsOneWidget);
    await tester.tap(find.text('زين كاش'));
    await tester.pumpAndSettle();
    expect(find.text('07832417131'), findsOneWidget);
    expect(find.text('نسخ الرقم'), findsOneWidget);
    // No receipt yet: the confirmation can't be pressed.
    expect(tester.widget<Semantics>(find.bySemanticsLabel(RegExp('تأكيد الدفع')).first).properties.enabled, isFalse);
  });

  testWidgets('a venue without a card or a wallet keeps its instructions and takes a reference', (tester) async {
    await tester.pumpWidget(_app(const DepositPaymentScreen(booking: _booking, methods: DepositMethods())));
    await tester.pumpAndSettle();
    expect(find.text('حوّل على زين كاش 07701234567'), findsOneWidget);
    expect(find.text('ارفع صورة الوصل (سكرين شوت)'), findsNothing);
    await tester.enterText(find.byType(TextField), 'from 0770');
    await tester.pumpAndSettle();
    expect(tester.widget<Semantics>(find.bySemanticsLabel(RegExp('تأكيد الدفع')).first).properties.enabled, isTrue);
  });
}
