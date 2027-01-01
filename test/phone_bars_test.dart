import 'package:al_malab/core/theme.dart';
import 'package:al_malab/ui/bits.dart';
import 'package:al_malab/ui/phone_bars.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The app's pages, as lib/app.dart holds them, over the phone's bars.
Future<SystemUiOverlayStyle> seen(WidgetTester t, {required bool dark, required double bottom, PreferredSizeWidget? bar, Widget? page}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  t.view.physicalSize = const Size(400, 800);
  t.view.devicePixelRatio = 1;
  t.view.padding = FakeViewPadding(top: 30, bottom: bottom);
  t.view.viewPadding = FakeViewPadding(top: 30, bottom: bottom);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: buildTheme(dark ? Palette.darkPalette : Palette.light),
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(value: phoneBars(context), child: child!),
      home: page ?? Scaffold(appBar: bar, body: const SizedBox.expand()),
    ),
  );
  await t.pumpAndSettle();
  debugDefaultTargetPlatformOverride = null;
  return SystemChrome.latestStyle!;
}

void main() {
  const clear = Color(0x00000000), black = Color(0xFF000000);

  for (final (name, bar) in [('with no bar', null), ('with the page bar', const PageBar(title: 'الإعدادات'))]) {
    testWidgets('the clock is read on a light page $name, with no strip behind it', (t) async {
      final style = await seen(t, dark: false, bottom: 24, bar: bar);
      expect(style.statusBarIconBrightness, Brightness.dark);
      expect(style.statusBarBrightness, Brightness.light);
      expect(style.statusBarColor, clear);
      expect((style.systemNavigationBarColor, style.systemNavigationBarIconBrightness), (clear, Brightness.dark));
    });
    testWidgets('and on a dark page $name', (t) async {
      final style = await seen(t, dark: true, bottom: 24, bar: bar);
      expect((style.statusBarIconBrightness, style.statusBarColor), (Brightness.light, clear));
      expect((style.systemNavigationBarColor, style.systemNavigationBarIconBrightness), (clear, Brightness.light));
    });
  }

  testWidgets('a dark header on a light page: a light clock, dark buttons', (t) async {
    final style = await seen(
      t,
      dark: false,
      bottom: 48,
      page: Builder(
        builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(value: phoneBars(context, lightIcons: true), child: const SizedBox.expand()),
      ),
    );
    expect(style.statusBarIconBrightness, Brightness.light);
    expect(style.systemNavigationBarIconBrightness, Brightness.dark);
  });

  testWidgets('Android 9 and older keep their buttons on black', (t) async {
    final style = await seen(t, dark: false, bottom: 0);
    expect((style.systemNavigationBarColor, style.systemNavigationBarIconBrightness), (black, Brightness.light));
  });
}
