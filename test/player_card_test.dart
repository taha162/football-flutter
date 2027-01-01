import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FragmentProgram;
import 'dart:ui' as ui;

import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/core/tilt.dart';
import 'package:al_malab/data/player_card.dart';
import 'package:al_malab/features/home/home_screen.dart';
import 'package:al_malab/features/profile/player_card_screen.dart';
import 'package:al_malab/features/profile/profile_screen.dart';
import 'package:al_malab/ui/player_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

PlayerCardData _card(int matches, {List<String> positions = const ['forward'], double? rating = 4.7}) =>
    PlayerCardData(id: 'me', name: 'كرار حيدر', positions: positions, city: 'الموصل', matches: matches, goals: 23, assists: 11, cleanSheets: 4, rating: rating);

class _SignedIn extends AuthState {
  _SignedIn() {
    profile = const Profile(id: 'me', displayName: 'عبدالرحمن عبدالقادر الجبوري');
  }

  @override
  String? get userId => 'me';
  @override
  bool get signedIn => true;
}

Widget _app(Widget child, {bool still = false, double text = 1}) => MaterialApp(
  theme: buildTheme(Palette.darkPalette),
  home: Builder(
    builder: (context) => Directionality(
      textDirection: TextDirection.rtl,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still, textScaler: TextScaler.linear(text)),
        child: Scaffold(body: child),
      ),
    ),
  ),
);

void main() {
  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a level by the matches played, and what is left to the next', () {
    expect([0, 4, 5, 14, 15, 39, 40, 99, 100, 700].map((m) => CardLevel.of(m).name), [
      'rookie',
      'rookie',
      'starter',
      'starter',
      'star',
      'star',
      'captain',
      'captain',
      'legend',
      'legend',
    ]);
    expect(CardLevel.rookie.progress(0), 0);
    expect(CardLevel.starter.progress(10), 0.5);
    expect(CardLevel.legend.progress(100), 1);
    expect(levelAhead(4), 'بقيت مباراة واحدة لتصل إلى الأساسي');
    expect(levelAhead(13), 'بقيت مباراتان لتصل إلى النجم');
    expect(levelAhead(5), 'بقيت 10 مباريات لتصل إلى النجم');
    expect(levelAhead(61), 'بقيت 39 مباراة لتصل إلى الأسطورة');
    expect(levelAhead(100), isNull);
  });

  test('only what the database says, and nothing when it is private', () {
    const profile = {
      'id': 'x',
      'display_name': 'كرار',
      'avatar_path': null,
      'positions': ['goalkeeper'],
      'city': {'name_ar': 'الموصل'},
    };
    expect(PlayerCardData.read(profile, null, null), isNull);
    expect(PlayerCardData.read(null, const {'goals': 1}, null), isNull);
    final card = PlayerCardData.read(
      profile,
      const {'matches_played': 7, 'goals': 1, 'assists': 2, 'clean_sheets': 3},
      const {'visible': true, 'reliability': 5, 'punctuality': 4, 'sportsmanship': 4.5, 'organization': null},
    )!;
    expect((card.matches, card.goals, card.assists, card.cleanSheets, card.rating, card.keeper), (7, 1, 2, 3, 4.5, true));
    // Too few ratings for the site to show them: none on the card.
    expect(PlayerCardData.read(profile, const {'matches_played': 7}, const {'visible': false, 'count': 1})!.rating, isNull);
  });

  testWidgets('the card says its numbers aloud, and shows no rating without one', (tester) async {
    await tester.pumpWidget(
      _app(
        Center(
          child: PlayerCardFace(card: _card(61, rating: null), light: const AlwaysStoppedAnimation(Offset.zero)),
        ),
      ),
    );
    expect(find.bySemanticsLabel(RegExp('كارت كرار حيدر، المستوى الكابتن، مهاجم، الموصل، المباريات 61، الأهداف 23، الصناعة 11')), findsOneWidget);
    expect(find.text('التقييم'), findsNothing);
    // A goalkeeper's clean sheets come before their goals.
    await tester.pumpWidget(
      _app(
        Center(
          child: PlayerCardFace(
            card: _card(61, positions: const ['goalkeeper']),
            light: const AlwaysStoppedAnimation(Offset.zero),
          ),
        ),
      ),
    );
    expect(tester.getCenter(find.text('شباك نظيفة')).dx, greaterThan(tester.getCenter(find.text('الأهداف')).dx));
  });

  // Before every test that reads the foil: here it has not come yet.
  testWidgets('the card is in front of the player before its foil, which joins it when it comes', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    const tilt = EventChannel('malaab/tilt');
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(tilt, MockStreamHandler.inline(onListen: (_, _) {}));
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockStreamHandler(tilt, null));
    // A foil that takes its time.
    final read = CardFoil.read, foil = Completer<FragmentProgram>();
    CardFoil.read = () => foil.future;
    addTearDown(() => CardFoil.read = read);
    await tester.pumpWidget(_app(PlayerCardView(card: _card(61), mine: false)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('كرار حيدر'), findsOneWidget);
    expect(tester.widget<Opacity>(find.ancestor(of: find.byType(PlayerCardFace), matching: find.byType(Opacity)).first).opacity, 1);
    expect(CardFoil.program, isNull, reason: 'the card did not wait for it');
    foil.complete(await tester.runAsync(read));
    for (var i = 0; i < 100 && CardFoil.program == null; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(CardFoil.program, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('its page fits every screen, flips at a tap, and only its owner shares it', (tester) async {
    addTearDown(tester.view.reset);
    await tester.runAsync(CardFoil.load);
    expect(CardFoil.program, isNotNull, reason: 'the foil is built with the app');
    for (final (size, text) in const [(Size(280, 653), 1.35), (Size(320, 568), 1.0), (Size(390, 844), 1.0), (Size(844, 390), 1.35), (Size(1024, 1366), 1.0)]) {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      await tester.pumpWidget(
        _app(
          PlayerCardView(key: ValueKey(size), card: _card(22), mine: true),
          text: text,
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: '$size');
      expect(find.text('مشاركة في ستوري'), findsOneWidget);
    }
    tester.view.physicalSize = const Size(780, 1688);
    await tester.pumpWidget(_app(PlayerCardView(card: _card(22), mine: false)));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('مشاركة في ستوري'), findsNothing);
    await tester.tap(find.byType(PlayerCardFace));
    await tester.pumpAndSettle();
    expect(find.text('المستويات'), findsOneWidget);
    expect(find.textContaining('بقيت'), findsNothing, reason: 'what is left is the owner\'s');
    await tester.tap(find.byType(PlayerCardBack));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerCardFace), findsOneWidget);
  });

  testWidgets('both of its buttons are seen on a short phone without scrolling', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (size, top, bottom) in [
      (const Size(384, 592), 24.0, 0.0),
      (const Size(360, 640), 24.0, 48.0),
      (const Size(375, 667), 20.0, 0.0),
      (const Size(393, 852), 59.0, 34.0),
    ]) {
      tester.view.physicalSize = size;
      tester.view.padding = tester.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Palette.darkPalette),
          home: Scaffold(
            extendBodyBehindAppBar: true,
            appBar: AppBar(backgroundColor: Colors.transparent),
            body: PlayerCardView(key: ValueKey(size), card: _card(22), mine: true),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getRect(find.text('حفظ في الصور')).bottom, lessThan(size.height - bottom - 24), reason: '$size');
      expect(tester.getRect(find.byType(PlayerCardFace).first).top, greaterThanOrEqualTo(top + kToolbarHeight), reason: '$size');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a new level arrives over the last one seen, once', (tester) async {
    SharedPreferences.setMockInitialValues({'malaab.cardLevel.me': CardLevel.starter.index});
    await tester.pumpWidget(_app(PlayerCardView(key: const ValueKey(1), card: _card(15), mine: true)));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('الأساسي'), findsOneWidget);
    expect(find.text('مستوى جديد: النجم'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('النجم'), findsOneWidget);
    // The next time it is simply their level.
    await tester.pumpWidget(_app(PlayerCardView(key: const ValueKey(2), card: _card(15), mine: true)));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('مستوى جديد: النجم'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('shared as a story: one picture, 1080 by 1920', (tester) async {
    final dir = Directory.systemTemp.createTempSync('card');
    addTearDown(() => dir.deleteSync(recursive: true));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final shared = <Object?>[];
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (call) async {
      shared.add(call.arguments);
      return 'com.burbn.instagram.shareextension';
    });
    await tester.pumpWidget(_app(PlayerCardView(card: _card(61), mine: true), still: true));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('مشاركة في ستوري'));
    for (var i = 0; i < 40 && shared.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final paths = ((shared.single as Map)['paths'] as List).cast<String>();
    expect(paths, hasLength(1));
    final size = await tester.runAsync(() async {
      final image = (await (await ui.instantiateImageCodec(File(paths.single).readAsBytesSync())).getNextFrame()).image;
      return (image.width, image.height);
    });
    expect(size, (1080, 1920));
    // The picture's own page is gone again.
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PlayerCardStory), findsNothing);
  });

  test('each picture is a new file, dated as it is made, and the last one goes', () async {
    final dir = Directory.systemTemp.createTempSync('card');
    addTearDown(() => dir.deleteSync(recursive: true));
    final other = File('${dir.path}/poster-1.jpg')..writeAsStringSync('x');
    File('${dir.path}/almalab-card.png').writeAsStringSync('from an older version');
    final first = await writeCardPicture(dir, const [1], now: DateTime(2027, 1, 1, 7, 59));
    final second = await writeCardPicture(dir, const [2], now: DateTime(2027, 1, 1, 15, 20));
    expect(second.path, isNot(first.path));
    expect({for (final f in dir.listSync()) f.path}, {other.path, second.path});
  });

  testWidgets('a button beside the bell opens it, and the account page has none', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(() => Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test'));
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 2;
    for (final size in const [Size(280, 653), Size(390, 844)]) {
      tester.view.physicalSize = size * 2;
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
          GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen()),
          GoRoute(path: '/card/:id', builder: (_, s) => Text('card of ${s.pathParameters['id']}')),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(size),
          overrides: [authProvider.overrideWith((ref) => _SignedIn())],
          child: MaterialApp.router(
            theme: buildTheme(Palette.darkPalette),
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            routerConfig: router,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      final card = find.bySemanticsLabel('كارت اللاعب الخاص بك'), bell = find.bySemanticsLabel('الإشعارات');
      // Right of the bell, as large, and level with it.
      expect(tester.getSize(card), tester.getSize(bell));
      expect(tester.getCenter(card).dy, tester.getCenter(bell).dy);
      expect(tester.getTopLeft(card).dx, greaterThan(tester.getTopRight(bell).dx));
      await tester.tap(card);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('card of me'), findsOneWidget);
      router.go('/profile');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(find.byType(PlayerCardEntry), findsNothing);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('the light follows the phone from the way it is held, and rests with reduced motion', (tester) async {
    const codec = StandardMethodCodec();
    final asked = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler('malaab/tilt', (data) async {
      asked.add(codec.decodeMethodCall(data).method);
      return codec.encodeSuccessEnvelope(null);
    });
    final lights = <Offset>[];
    final sub = Tilt.changes().listen(lights.add);
    await tester.pump();
    Future<void> hold(double x, double y) {
      unawaited(tester.binding.defaultBinaryMessenger.handlePlatformMessage('malaab/tilt', codec.encodeSuccessEnvelope([x, y]), (_) {}));
      return tester.pump();
    }

    for (var i = 0; i < 5; i++) {
      await hold(0, 0.7);
    }
    expect(lights.last.distance, lessThan(0.01));
    for (var i = 0; i < 20; i++) {
      await hold(0.3, 0.7);
    }
    expect(lights.last.dx, greaterThan(0.5));
    expect(lights.every((l) => l.dx.abs() <= 1 && l.dy.abs() <= 1), isTrue);
    unawaited(sub.cancel());
    await tester.pump();
    asked.clear();
    await tester.pumpWidget(_app(PlayerCardView(card: _card(3), mine: false), still: true));
    await tester.pump();
    await tester.pump();
    expect(asked, isEmpty);
  });
}
