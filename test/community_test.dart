import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/groups/groups.dart';
import 'package:al_malab/features/teams/opponents.dart';
import 'package:al_malab/features/teams/recruitment.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  testWidgets('choosing friends: search by name or @username, a tick on each one chosen', (tester) async {
    var picked = <String>{};
    const friends = <Friend>[(id: 'a', name: 'علي حسين', username: 'ali10', avatar: null), (id: 'b', name: 'حسن كريم', username: 'hassan', avatar: null)];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, set) => FriendPicker(friends: friends, picked: picked, onChanged: (p) => set(() => picked = p)),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('علي حسين'));
    await tester.pump();
    expect(picked, {'a'});
    await tester.enterText(find.byType(TextField), 'hass');
    await tester.pump();
    expect(find.text('علي حسين'), findsNothing);
    expect(find.text('حسن كريم'), findsOneWidget);
    await tester.tap(find.text('حسن كريم'));
    await tester.pump();
    expect(picked, {'a', 'b'});
    await tester.tap(find.text('حسن كريم'));
    await tester.pump();
    expect(picked, {'a'});
  });

  testWidgets('a new group, recruitment and challenges fit a small phone and an iPad', (tester) async {
    addTearDown(tester.view.reset);
    for (final page in <Widget Function()>[() => const NewGroupScreen(), () => const RecruitmentScreen(), () => const OpponentsScreen()]) {
      for (final size in const [Size(360, 740), Size(1024, 1366)]) {
        tester.view.physicalSize = size * 3;
        tester.view.devicePixelRatio = 3;
        for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                theme: buildTheme(Palette.light).copyWith(platform: platform),
                locale: const Locale('ar'),
                supportedLocales: const [Locale('ar')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: Readable(child: page()),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 600));
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull, reason: '$size $platform');
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
