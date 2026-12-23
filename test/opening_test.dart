import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PictureRecorder;

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/admin/opening_section.dart';
import 'package:al_malab/features/opening/logo_player.dart';
import 'package:al_malab/features/opening/opening_file.dart';
import 'package:al_malab/features/opening/opening_look.dart';
import 'package:al_malab/features/opening/opening_screen.dart';
import 'package:al_malab/ui/logo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The opening screen at each start, chosen by the admins (…0065).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <String>[];
  late Directory support;

  setUpAll(() => Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>));
  setUp(() {
    asked.clear();
    support = Directory.systemTemp.createTempSync('opening');
    SharedPreferences.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('malaab/opening'), (c) async {
      asked.add(c.method);
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => support.path);
  });
  tearDown(() {
    Opening.end();
    Opening.look = null;
    support.deleteSync(recursive: true);
  });

  final now = DateTime.utc(2026, 12, 25, 12);
  Map<String, dynamic> row(String id, {String scene = 'kick', String? from, String? to, String? media, bool greet = true}) => {
    'id': id,
    'scene': scene,
    'title': id,
    'line': 'سطر',
    'background': '#0B1B3A',
    'accent': '#FFC83D',
    'effect': 'confetti',
    'sound': true,
    'greet': greet,
    'media_path': media,
    'seconds': 2,
    'starts_at': from,
    'ends_at': to,
  };

  group('which one shows', () {
    test('one with dates before an everyday one, only while it runs, then the newest', () {
      final looks = [
        for (final j in [row('everyday'), row('older'), row('eid', from: '2026-12-24T21:00:00Z', to: '2026-12-27T21:00:00Z')]) OpeningLook.fromJson(j),
      ];
      expect(openingAt(looks, now)?.id, 'eid');
      expect(openingAt(looks, DateTime.utc(2026, 12, 27, 21))?.id, 'everyday');
      expect(openingAt(looks, DateTime.utc(2026, 12, 24, 20))?.id, 'everyday');
      expect(openingAt(const [], now), isNull);
    });

    test('the slogan saved earlier with a comma is still the logo\'s own line', () {
      expect(OpeningLook.defaultLine, 'احنا الاسسنا الملعب واحنا النلعب بي');
      expect(OpeningLook.fromJson({'line': 'احنا الاسسنا الملعب، واحنا النلعب بي'}).line, OpeningLook.defaultLine);
      expect(OpeningLook.fromJson({'line': 'كل عام وأنتم بخير، والملعب يجمعنا'}).line, 'كل عام وأنتم بخير، والملعب يجمعنا');
    });

    test('what a later version adds, or a broken row, still opens', () {
      final odd = OpeningLook.fromJson({
        'scene': 'hologram',
        'effect': 'snow',
        'background': 'red',
        'accent': null,
        'media_path': '../../secret.png',
        'seconds': 99,
      });
      expect((odd.scene, odd.effect, odd.background, odd.accent), (OpeningScene.kick, OpeningEffect.none, OpeningLook.night, OpeningLook.lime));
      expect(odd.media, isNull);
      expect(odd.seconds, 6);
    });

    test('from the phone alone: the saved list, its file, and the next one while the file is missing', () async {
      final list = jsonEncode([row('own', scene: 'file', media: 'a-1.mp4'), row('everyday')]);
      SharedPreferences.setMockInitialValues({'opening.list': list});
      await Opening.load(now: now);
      expect(Opening.look?.id, 'everyday');
      expect(Opening.playing, isTrue);
      Opening.end();

      File('${support.path}/openings/a-1.mp4').createSync(recursive: true);
      await Opening.load(now: now);
      expect(Opening.look?.id, 'own');
      expect(Opening.file?.path, endsWith('a-1.mp4'));
    });

    test('nothing saved, or a list that broke: the own one; «none»: straight in', () async {
      await Opening.load(now: now);
      expect(Opening.look?.title, OpeningLook.defaultTitle);
      Opening.end();
      SharedPreferences.setMockInitialValues({'opening.list': '{broken'});
      await Opening.load(now: now);
      expect(Opening.look?.scene, OpeningScene.kick);
      Opening.end();
      SharedPreferences.setMockInitialValues({
        'opening.list': jsonEncode([row('off', scene: 'none')]),
      });
      await Opening.load(now: now);
      expect(Opening.look, isNull);
      expect(Opening.playing, isFalse);
    });
  });

  test('the greeting: the match later today, Friday, the time of day; none signed out', () {
    String? say(DateTime at, {String? name = 'علي', String? match}) => openingGreeting(name: name, match: match, now: at);
    final wednesday = DateTime.utc(2026, 12, 23, 6);
    expect(say(wednesday), 'صباح الخير يا علي');
    expect(say(wednesday.add(const Duration(hours: 8))), 'مساء الخير يا علي');
    expect(say(now), 'جمعة مباركة يا علي');
    expect(say(wednesday, match: '2026-12-23T17:30:00Z'), 'يا علي، مباراتك اليوم 8:30 مساءً');
    expect(say(wednesday, match: '2026-12-24T17:30:00Z'), 'صباح الخير يا علي'); // tomorrow
    expect(say(wednesday, match: '2026-12-23T05:00:00Z'), 'صباح الخير يا علي'); // over
    expect(say(wednesday, name: null, match: '2026-12-23T17:30:00Z'), isNull);
  });

  group("the owner's logo", () {
    Future<List<int>> drawn(void Function(Canvas) paint) async {
      final r = PictureRecorder();
      final c = Canvas(r)..scale(3);
      c.drawColor(logoInk, BlendMode.src);
      paint(c);
      final image = await r.endRecording().toImage(1050, 1040);
      return (await image.toByteData())!.buffer.asUint8List();
    }

    testWidgets('the player who kicks ends as the very player of the logo', (tester) async {
      await tester.runAsync(() async {
        final logo = await drawn((c) => c.drawPath(LogoShapes.playerOnly, Paint()..color = logoLime));
        final posed = await drawn((c) => LogoPlayer.paint(c, PlayerPose.kick, accent: logoLime, ground: logoInk));
        var ink = 0, off = 0;
        for (var i = 1; i < logo.length; i += 4) {
          if (logo[i] > 130) ink++;
          if ((logo[i] - posed[i]).abs() > 130) off++;
        }
        expect(ink, greaterThan(5000));
        expect(off / ink, lessThan(.02));
      });
    });

    testWidgets('the tile: lime over and under a black band that runs to its edges', (tester) async {
      await tester.runAsync(() async {
        final tile = await drawn(paintLogoTile);
        Color at(double x, double y) {
          final i = ((y * 3).round() * 1050 + (x * 3).round()) * 4;
          return Color.fromARGB(255, tile[i], tile[i + 1], tile[i + 2]);
        }

        for (final o in const [Offset(175, 20), Offset(20, 140), Offset(20, 211), Offset(300, 330)]) {
          expect(at(o.dx, o.dy), logoLime, reason: '$o');
        }
        for (final o in const [Offset(0, 170), Offset(349.5, 170), Offset(20, 148), Offset(20, 204), Offset(175, 60), Offset(2, 2)]) {
          expect(at(o.dx, o.dy), logoInk, reason: '$o');
        }
      });
    });
  });

  group('playing', () {
    Widget app({bool calm = false}) => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: calm),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: OpeningHost(child: child!),
        ),
      ),
      home: const Scaffold(body: Center(child: Text('home'))),
    );

    Future<int> untilOver(WidgetTester tester) async {
      var ms = 0;
      while (Opening.playing && ms < 9000) {
        await tester.pump(const Duration(milliseconds: 50));
        ms += 50;
      }
      return ms;
    }

    for (final scene in ['kick', 'pitch', 'lights', 'pulse']) {
      for (final effect in OpeningEffect.values) {
        testWidgets('$scene with ${effect.name}: kicks once, then the page', (tester) async {
          SharedPreferences.setMockInitialValues({
            'opening.name': 'علي',
            'opening.list': jsonEncode([
              {...row('العيد', scene: scene), 'effect': effect.name},
            ]),
          });
          await Opening.load(now: now);
          await tester.pumpWidget(app());
          expect(find.byType(OpeningScreen), findsOneWidget);
          final ms = await untilOver(tester);
          await tester.pump();
          expect(ms, inInclusiveRange(1500, 3500));
          expect(asked, ['load', 'play']);
          expect(find.byType(OpeningScreen), findsNothing);
          expect(find.text('home').hitTestable(), findsOneWidget);
        });
      }
    }

    testWidgets('a tap goes straight to the way out', (tester) async {
      await Opening.load(now: now);
      await tester.pumpWidget(app());
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(const Offset(200, 300));
      expect(await untilOver(tester), lessThan(800));
    });

    testWidgets('«reduce motion»: the logo, still, then in', (tester) async {
      await Opening.load(now: now);
      await tester.pumpWidget(app(calm: true));
      expect(await untilOver(tester), lessThan(1700));
      expect(asked, ['load']); // no kick to hear
    });

    testWidgets("the admins' own picture stays its seconds; one that can't be read gives way to the own opening", (tester) async {
      final file = File('${support.path}/openings/x-1.gif')..createSync(recursive: true);
      SharedPreferences.setMockInitialValues({
        'opening.list': jsonEncode([row('own', scene: 'file', media: 'x-1.gif')]),
      });
      for (final good in [true, false]) {
        file.writeAsBytesSync(good ? base64Decode('R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7') : [1, 2, 3]);
        imageCache.clear();
        await tester.runAsync(() => Opening.load(now: now));
        expect(Opening.look?.scene, OpeningScene.file);
        await tester.pumpWidget(KeyedSubtree(key: ValueKey(good), child: app()));
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        expect(find.byType(Image), good ? findsOneWidget : findsNothing);
        await untilOver(tester);
        await tester.pump();
        expect(Opening.playing, isFalse);
        expect(find.text('home').hitTestable(), findsOneWidget);
        expect(asked, good ? isEmpty : ['load', 'play']);
      }
    });
  });

  group("the admins' page", () {
    test('days are days in Baghdad, the last one whole', () {
      final day = DateTime(2026, 12, 25);
      expect(openingDayStart(day), DateTime.utc(2026, 12, 24, 21));
      expect(openingDayStart(day, end: true), DateTime.utc(2026, 12, 25, 21));
      expect(openingDay(openingDayStart(day)), day);
      expect(openingDay(openingDayStart(day, end: true), end: true), day);
      final look = OpeningLook.fromJson(row('x', from: '2026-12-24T21:00:00Z', to: '2026-12-27T21:00:00Z'));
      expect(openingDates(look), 'من 2026/12/25 إلى 2026/12/27');
    });

    test('where each stands', () {
      AdminOpening o(String id, {bool on = true, String? from, String? to}) => adminOpening({...row(id, from: from, to: to), 'name': id, 'is_active': on});
      final list = [o('a'), o('b'), o('c', from: '2027-01-01T00:00:00Z'), o('d', to: '2026-12-25T12:00:00Z'), o('e', on: false)];
      final shown = openingAt([
        for (final x in list)
          if (x.active) x.look,
      ], now);
      expect([for (final x in list) openingStanding(x, shown, now)], ['تعمل الآن', 'مفعّلة، وغيرها يظهر قبلها', 'مجدولة', 'انتهت', 'متوقفة']);
    });

    test('the same ready ones as the site', () {
      for (final (name, look) in openingPresets) {
        expect(name, isNotEmpty);
        expect(look.title.length, lessThanOrEqualTo(40));
        expect(look.line.length, lessThanOrEqualTo(90));
        expect(look.effect, isNot(OpeningEffect.none));
      }
    });

    test('files are known by what they hold', () {
      Uint8List of(List<Object> parts) => Uint8List.fromList([for (final p in parts) ...p is String ? latin1.encode(p) : p as List<int>]);
      Uint8List mp4(String brand, String kind) => of([
        [0, 0, 0, 24],
        'ftyp$brand',
        [0, 0, 0, 0],
        'isommp42',
        [0, 0, 0, 90],
        'stsd',
        [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 80],
        kind,
        List.filled(20, 0),
      ]);
      String? why(Uint8List b, {bool video = true}) => openingKind(b, video: video).error;
      expect(openingKind(mp4('mp42', 'avc1'), video: true), (ext: 'mp4', type: 'video/mp4', error: null));
      expect(why(mp4('mp42', 'hvc1')), 'opening_video_format');
      expect(why(mp4('qt  ', 'avc1')), 'opening_video_format');
      expect(why(mp4('mp42', 'avc1'), video: false), 'opening_logo_picture');
      expect(openingKind(of(['GIF89a', List.filled(20, 0)]), video: false).ext, 'gif');
      expect(why(of(['GIF89a', List.filled(maxOpeningBytes, 0)]), video: false), 'opening_too_large');
      expect(
        openingKind(
          of([
            [0x89],
            'PNG',
            List.filled(20, 0),
          ]),
          video: false,
        ).ext,
        'png',
      );
      expect(
        openingKind(
          of([
            [0xFF, 0xD8, 0xFF, 0xE0],
            List.filled(20, 0),
          ]),
          video: false,
        ).ext,
        'jpg',
      );
      expect(why(of(['<svg onload=alert(1)>'])), 'opening_file_type');
      expect(why(Uint8List(0)), 'opening_file_type');
    });

    testWidgets('the editor: a ready one fills it, and it plays over the page', (tester) async {
      tester.view.physicalSize = const Size(393 * 2, 2600 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Palette.light),
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const OpeningEditor(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('رمضان'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.widgetWithText(TextField, 'رمضان كريم'), findsOneWidget);
      await tester.tap(find.text('شغّلها هسه'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final screen = tester.widget<OpeningScreen>(find.byType(OpeningScreen));
      expect((screen.look.title, screen.look.effect), ('رمضان كريم', OpeningEffect.ramadan));
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(OpeningScreen), findsNothing);

      // Its own file: asked for before it is saved.
      await tester.tap(find.text('ملف من عندي'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('الاسم الكبير'), findsNothing);
      await tester.tap(find.text('حفظ'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('اختر الفيديو أو الصورة أولاً.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
