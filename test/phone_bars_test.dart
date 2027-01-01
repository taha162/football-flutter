import 'package:al_malab/core/theme.dart';
import 'package:al_malab/ui/bits.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:al_malab/ui/glass_tab_bar.dart';
import 'package:al_malab/ui/icons.dart';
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

  group('over Android\'s three buttons', () {
    /// A phone 800 high: where the glass at the bottom ends.
    Future<void> phone(WidgetTester t, {required double bottom, required Widget page}) async {
      t.view.physicalSize = const Size(400, 800);
      t.view.devicePixelRatio = 1;
      t.view.padding = FakeViewPadding(top: 30, bottom: bottom);
      t.view.viewPadding = FakeViewPadding(top: 30, bottom: bottom);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme: buildTheme(Palette.darkPalette), home: page));
      await t.pump();
    }

    final tabs = Scaffold(
      extendBody: true,
      body: const SizedBox.expand(),
      bottomNavigationBar: GlassTabBar(
        items: [
          for (final n in const ['أ', 'ب', 'ت']) TabItem(label: n, icon: PhRegular.house, activeIcon: PhFill.house),
        ],
        index: 0,
        onSelect: (_) {},
      ),
    );
    double pillEnd(WidgetTester t) {
      final box = t.getRect(find.byType(GlassTabBar));
      return box.top + GlassTabBar.pillIn(box.size).bottom;
    }

    for (final (system, bottom, end) in [
      (TargetPlatform.android, 48.0, 800 - 48 - 8.0),
      // The line of the gestures, an old Android's own buttons, and the iPhone: as it was.
      (TargetPlatform.android, 24.0, 780.0),
      (TargetPlatform.android, 0.0, 780.0),
      (TargetPlatform.iOS, 34.0, 780.0),
    ]) {
      testWidgets('the tab bar ends at $end with $bottom at the bottom of $system', (t) async {
        debugDefaultTargetPlatformOverride = system;
        await phone(t, bottom: bottom, page: tabs);
        expect(pillEnd(t), moreOrLessEquals(end));
        expect(t.getRect(find.text('ب').first).bottom, lessThan(800 - (bottom > 32 && system == TargetPlatform.android ? bottom : 0)));
        debugDefaultTargetPlatformOverride = null;
      });
    }

    for (final (bottom, above) in [(48.0, 54.0), (24.0, 6.0), (0.0, 8.0)]) {
      testWidgets('a sheet stands $above above the edge with $bottom at the bottom', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        late BuildContext page;
        late double inside;
        await phone(
          t,
          bottom: bottom,
          page: Builder(
            builder: (context) {
              page = context;
              return const SizedBox.expand();
            },
          ),
        );
        showGlassSheet<void>(
          page,
          builder: (context) {
            inside = MediaQuery.paddingOf(context).bottom;
            return const SizedBox(key: ValueKey('last'), height: 120);
          },
        );
        await t.pumpAndSettle();
        expect(t.getRect(find.byKey(const ValueKey('last'))).bottom, moreOrLessEquals(800 - above));
        // The room for the buttons is counted once.
        expect(inside, bottom > 32 ? 0 : bottom);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });
}
