// ignore_for_file: invalid_use_of_visible_for_testing_member
// Temporary: the app on a virtual Android, with sample answers in place of the
// database: pictures of its pages, and how long its frames take.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:al_malab/app.dart';
import 'package:al_malab/core/phone_font.dart';
import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/calls/call_overlay.dart';
import 'package:al_malab/features/opening/opening_look.dart';
import 'package:al_malab/features/opening/opening_screen.dart';
import 'package:al_malab/features/season/season.dart';
import 'package:al_malab/features/season/season_layer.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:al_malab/ui/keyboard.dart';
import 'package:al_malab/ui/phone_bars.dart';
import 'package:al_malab/ui/player_card.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart' show find, LiveWidgetController;
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

late final Map<String, dynamic> ids, answers;
late final String me;
final _time = RegExp(r'\d{4}-\d\d-\d\d(T|%20|\+)[0-9:.%A]+(Z|[+-][0-9:]+|%2B[0-9%A]+)?');

class SignedIn extends AuthState {
  SignedIn() {
    profile = Profile(
      id: me,
      displayName: 'عبدالرحمن عبدالقادر الجبوري',
      onboarded: true,
      positions: const ['midfielder'],
      skillLevel: 'intermediate',
      roles: const ['admin'],
      venueStaff: true,
    );
  }
  @override
  String? get userId => me;
  @override
  bool get signedIn => true;
}

final missed = <String>{};

Future<http.Response> answer(http.Request r) async {
  final accept = r.headers.entries.where((e) => e.key.toLowerCase() == 'accept').map((e) => e.value).join();
  final one = accept.contains('pgrst.object');
  final key = '${r.method} ${r.url.path}?${r.url.query} ${one ? 'one' : ''} ${r.body}'.replaceAll(_time, '~');
  var found = answers[key] as List?;
  if (found == null) {
    final like = answers.entries.where((e) => e.key.startsWith('${r.method} ${r.url.path}?') && e.key.contains(' one ') == one);
    if (like.isNotEmpty && (r.method == 'POST' || r.url.path.endsWith('/venues') && !one)) {
      found = like.map((e) => e.value as List).reduce((a, b) => '${b[3]}'.length > '${a[3]}'.length ? b : a);
    }
    missed.add('${r.method} ${r.url.path}');
  }
  // As long as a good connection takes.
  await Future<void>.delayed(const Duration(milliseconds: 60));
  if (found == null) {
    return one
        ? http.Response(
            '{"code":"PGRST116","message":"0 rows","details":"The result contains 0 rows","hint":null}',
            406,
            headers: {'content-type': 'application/json'},
            request: r,
          )
        : http.Response('[]', 200, headers: {'content-type': 'application/json', 'content-range': '*/0'}, request: r);
  }
  return http.Response.bytes(
    utf8.encode(found[3] as String),
    found[0] as int,
    headers: {
      'content-type': (found[1] as String).isEmpty ? 'application/json' : found[1] as String,
      if (found[2] != null) 'content-range': found[2] as String,
    },
    request: r,
  );
}

Future<String> ask(String path) async {
  final client = HttpClient();
  try {
    final answer = await (await client.getUrl(Uri.parse('http://127.0.0.1:8123$path'))).close();
    return (await answer.transform(utf8.decoder).join()).trim();
  } finally {
    client.close();
  }
}

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
Future<void> settle(int ms) => wait(slow ? ms * 3 : ms);
Future<void> shot(String name, [int after = 900]) async {
  await settle(after);
  await ask('/shot/$name');
}

Future<void> say(String line) => ask('/say?${Uri.encodeQueryComponent(line)}');

final _frames = <ui.FrameTiming>[];

/// Without a graphics card the newer renderer takes a second for a frame: its pictures only.
late final bool slow;
Future<void> measure(String name, Future<void> Function() run) async {
  if (slow && name.contains(RegExp('scrolling|tabs|still|turning|swiped|touched'))) return;
  await wait(450);
  _frames.clear();
  final t = Stopwatch()..start();
  await run();
  final took = t.elapsedMilliseconds;
  await wait(450);
  if (_frames.isEmpty) return say('$name: no frames in ${took}ms');
  String of(Duration Function(ui.FrameTiming) part) {
    final all = [for (final f in _frames) part(f).inMicroseconds / 1000]..sort();
    String at(double p) => all[((all.length - 1) * p).round()].toStringAsFixed(1);
    return '${at(.5)}/${at(.9)}/${at(1)}';
  }

  await say(
    '$name: ${_frames.length} frames in ${took}ms | ui ${of((f) => f.buildDuration)} | raster ${of((f) => f.rasterDuration)} | ui over 8ms ${_frames.where((f) => f.buildDuration.inMicroseconds > 8000).length}',
  );
}

Size get screen {
  final v = ui.PlatformDispatcher.instance.views.first;
  return v.physicalSize / v.devicePixelRatio;
}

/// A finger from one place to another (fractions of the screen), as fast as [ms].
Future<void> swipe(Offset from, Offset to, {int ms = 180}) async {
  final s = screen, g = GestureBinding.instance, t = Stopwatch()..start();
  Offset at(double k) => Offset(ui.lerpDouble(from.dx, to.dx, k)! * s.width, ui.lerpDouble(from.dy, to.dy, k)! * s.height);
  g.handlePointerEvent(PointerDownEvent(pointer: 77, position: at(0), timeStamp: t.elapsed));
  var was = at(0);
  while (t.elapsedMilliseconds < ms) {
    await wait(8);
    final now = at((t.elapsedMilliseconds / ms).clamp(0, 1));
    g.handlePointerEvent(PointerMoveEvent(pointer: 77, position: now, delta: now - was, timeStamp: t.elapsed));
    was = now;
  }
  g.handlePointerEvent(PointerUpEvent(pointer: 77, position: was, timeStamp: t.elapsed));
}

Future<void> scroll([int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await swipe(const Offset(.5, .72), const Offset(.5, .3));
    await wait(650);
  }
  for (var i = 0; i < times; i++) {
    await swipe(const Offset(.5, .35), const Offset(.5, .78));
    await wait(550);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final problems = <String>{};
  FlutterError.onError = (d) => problems.add('${d.exceptionAsString().split('\n').first}\n${d.stack.toString().split('\n').take(6).join('\n')}');
  ui.PlatformDispatcher.instance.onError = (e, s) {
    problems.add('$e\n${s.toString().split('\n').take(6).join('\n')}');
    return true;
  };
  slow = await ask('/part') == 'pictures';
  final all = jsonDecode(await ask('/answers')) as Map<String, dynamic>;
  me = all['me'] as String;
  ids = all['ids'] as Map<String, dynamic>;
  answers = all['answers'] as Map<String, dynamic>;
  await lg.LiquidGlassWidgets.initialize(enablePerformanceMonitor: false, warmUpMode: lg.GlassWarmUpMode.never);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await Future.wait([Texts.load(), PhoneFont.load()]);
  Opening.end();
  await Supabase.initialize(url: 'http://127.0.0.1:1', publishableKey: 'test', httpClient: MockClient(answer));
  final scope = ProviderContainer(overrides: [authProvider.overrideWith((ref) => SignedIn())]);
  runApp(
    lg.LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      theme: androidGlass,
      adaptiveQuality: true,
      adaptiveConfig: const lg.GlassAdaptiveScopeConfig(maxQuality: lg.GlassQuality.minimal, initialQuality: lg.GlassQuality.minimal, allowStepUp: false),
      child: UncontrolledProviderScope(container: scope, child: const Look()),
    ),
  );
  WidgetsBinding.instance.addTimingsCallback(_frames.addAll);
  await wait(3000);
  final view = ui.PlatformDispatcher.instance.views.first;
  await say(
    'screen ${screen.width.round()}x${screen.height.round()} ratio ${view.devicePixelRatio} bar ${view.viewPadding.bottom / view.devicePixelRatio} top ${view.viewPadding.top / view.devicePixelRatio} font ${PhoneFont.family} ${PhoneFont.fallback} rate ${view.display.refreshRate}',
  );
  try {
    await tour(scope.read(routerProvider)).timeout(const Duration(seconds: 380));
  } catch (e, s) {
    await say('stopped: $e\n$s');
  }
  await say('no answer kept for: ${missed.join(', ')}');
  await say('problems ${problems.length}\n${problems.join('\n\n')}');
  await ask('/done');
}

Future<void> tour(GoRouter router) async {
  final look = LiveWidgetController(WidgetsBinding.instance);
  await shot('home');
  await measure('home, still', () => wait(1500));
  await measure('home, scrolling', scroll);
  await measure('tabs', () async {
    for (final t in const ['/matches', '/venues', '/messages', '/profile', '/']) {
      router.go(t);
      await wait(600);
    }
  });
  for (final t in const ['matches', 'venues', 'messages', 'profile']) {
    router.go('/$t');
    await shot(t, 1200);
    await measure('$t, scrolling', () => scroll(2));
  }
  // Light, for the same bars.
  Look.mode.value = ThemeMode.light;
  await shot('profile-light');
  router.go('/');
  await shot('home-light', 1200);
  for (final (name, page) in [('settings', '/settings'), ('chat', '/chat/${ids['chat']}'), ('match', '/match/${ids['coming']}')]) {
    unawaited(router.push(page));
    await shot('$name-light', 1500);
    router.pop();
    await wait(600);
  }
  Look.mode.value = ThemeMode.dark;
  // The player's card, from its button.
  await swipe(const Offset(.5, .3), const Offset(.5, .85));
  await wait(900);
  await measure('card, opening', () async {
    await look.tap(find.byType(CardGlyph));
    await wait(1200);
  });
  await shot('card', 1600);
  await measure('card, still', () => wait(1500));
  await measure('card, turning', () async {
    for (var i = 0; i < 3; i++) {
      await swipe(const Offset(.3, .4), const Offset(.75, .45), ms: 700);
      await wait(300);
    }
  });
  for (var i = 0; i < 2; i++) {
    await look.tap(find.text('حفظ في الصور'));
    await settle(3200);
    if (i == 0) await ask('/shot/card-saved');
  }
  await say('photos at ${DateTime.now().millisecondsSinceEpoch}:\n${await ask('/photos')}');
  await look.tap(find.text('مشاركة في ستوري'));
  await shot('card-share', 3500);
  await ask('/key/BACK');
  await settle(1200);
  await ask('/key/BACK');
  await settle(1200);
  await say('after back: ${router.routerDelegate.currentConfiguration.last.matchedLocation}');
  await shot('after-back', 300);
  // A chat, its keyboard, and the match as it is played.
  unawaited(router.push('/chat/${ids['chat']}', extra: 'Mohammed Mouth'));
  await shot('chat', 1800);
  await measure('chat, keyboard', () async {
    await look.tap(find.byType(EditableText).last);
    await wait(1500);
  });
  await shot('chat-keyboard', 600);
  await ask('/key/BACK');
  await settle(900);
  router.pop();
  await wait(700);
  unawaited(router.push('/match/${ids['live']}'));
  await shot('match', 1800);
  await measure('match, scrolling', () => scroll(2));
  router.pop();
  await wait(600);
  unawaited(router.push('/venue/${ids['venue']}'));
  await shot('venue', 1800);
  await measure('venue, scrolling', () => scroll(2));
  router.pop();
  await wait(600);
  unawaited(router.push('/notifications'));
  await shot('notifications', 1500);
  await measure('notice, swiped', () => swipe(const Offset(.3, .35), const Offset(.75, .35), ms: 500));
  router.pop();
  await wait(600);
  await measure('sheet', () async {
    unawaited(
      showGlassOptions(
        router.routerDelegate.navigatorKey.currentContext!,
        title: 'خيارات',
        options: const [GlassAction('كتم'), GlassAction('تثبيت'), GlassAction('حذف', destructive: true)],
      ),
    );
    await wait(900);
  });
  await shot('sheet', 300);
  await ask('/key/BACK');
  await settle(900);
  for (final (name, page) in [
    ('new-match', '/new-match'),
    ('book', '/book/${ids['venue']}'),
    ('team', '/team/${ids['team']}'),
    ('cup', '/tournament/${ids['cup']}'),
    ('bookings', '/bookings'),
    ('group', '/group-new'),
  ]) {
    unawaited(router.push(page));
    await shot(name, 1700);
    router.pop();
    await wait(500);
  }
  await say('the sheet went with Back: ${find.text('تثبيت').evaluate().isEmpty}');
  // The snow.
  Seasons.use([
    Season(
      id: 'x',
      effects: SeasonEffect.values,
      transition: true,
      starts: DateTime.now().subtract(const Duration(days: 1)),
      ends: DateTime.now().add(const Duration(days: 1)),
      active: true,
    ),
  ]);
  await measure('snow, starting', () => wait(2500));
  await measure('snow', () => wait(4000));
  await shot('snow', 2500);
  await measure('snow, page scrolling', () => scroll(2));
  await measure('snow, touched', () => swipe(Offset(.25, 1 - 120 / screen.height), Offset(.75, 1 - 120 / screen.height), ms: 900));
  await shot('snow-touched', 50);
  await measure('snow, tabs', () async {
    for (final t in const ['/matches', '/venues', '/']) {
      router.go(t);
      await wait(900);
    }
  });
}

/// The app's own frame (app.dart), without what asks for notifications.
class Look extends ConsumerWidget {
  const Look({super.key});

  static final mode = ValueNotifier(ThemeMode.dark);

  @override
  Widget build(BuildContext context, WidgetRef ref) => ValueListenableBuilder(
    valueListenable: mode,
    builder: (context, mode, _) => MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),
      theme: buildTheme(Palette.light),
      darkTheme: buildTheme(Palette.darkPalette),
      themeMode: mode,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.35,
        child: BackdropGroup(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(platformBrightness: Theme.of(context).brightness, disableAnimations: false),
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: phoneBars(context),
              child: Material(
                type: MaterialType.transparency,
                child: DefaultTextStyle.merge(
                  style: const TextStyle(fontFamily: Fonts.text),
                  child: KeyboardHelper(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        OpeningHost(child: child!),
                        const SeasonLayer(),
                        const CallOverlay(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
