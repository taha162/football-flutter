// ignore_for_file: invalid_use_of_visible_for_testing_member
// Temporary: the app on a virtual iPhone, with sample answers in place of the
// database, asking tool/look/server.py for a picture at each step.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:al_malab/app.dart';
import 'package:al_malab/core/phone_font.dart';
import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/messages/chat_screen.dart';
import 'package:al_malab/features/opening/opening_look.dart';
import 'package:al_malab/features/opening/opening_screen.dart';
import 'package:al_malab/features/season/season.dart';
import 'package:al_malab/features/season/season_layer.dart';
import 'package:al_malab/ui/emoji.dart';
import 'package:al_malab/ui/emoji_picker.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:al_malab/ui/keyboard.dart';
import 'package:al_malab/ui/message_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

const _me = '11111111-1111-4111-8111-111111111111', _friend = '22222222-2222-4222-8222-222222222222';
const _chat = '7c9e6679-7425-40de-944b-e07fc1f90ae7';
final _joy = OwnEmoji.joy.code, _cup = OwnEmoji.cup.code, _heart = OwnEmoji.heart.code, _fire = OwnEmoji.fire.code;

class SignedIn extends AuthState {
  @override
  String? get userId => _me;
  @override
  bool get signedIn => true;
}

Map<String, Object?> _m(int id, bool mine, String body) => {
  'id': id,
  'sender_id': mine ? _me : _friend,
  'body': body,
  'created_at': '2026-12-31T17:${10 + id}:01Z',
};

final _rows = [
  _m(1, false, 'هلو خوية شلونك؟'),
  _m(2, true, 'تمام الحمد لله، نلعب اليوم؟'),
  _m(3, false, 'اي أكيد، الساعة 8 بملعب الزهور وجيب وياك الكرة والقمصان لأن ما عندي'),
  _m(4, true, 'Ok bro see you there'),
  _m(5, false, '❤️❤️ حلو 😂'),
  _m(6, true, '$_cup$_fire'),
  _m(7, true, 'مبروك الفوز $_cup خوش لعبة'),
  _m(8, false, _joy),
];
var _reactions = <Map<String, Object?>>[
  {'message_id': 2, 'emoji': _heart, 'count': 1, 'mine': false},
  {'message_id': 3, 'emoji': '😂', 'count': 3, 'mine': true},
];

Future<http.Response> answer(http.Request r) async {
  http.Response json(Object? v, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(v)), status, headers: {'content-type': 'application/json; charset=utf-8'}, request: r);
  final path = r.url.path;
  if (path.endsWith('/rpc/message_reactions_of')) return json(_reactions);
  if (path.endsWith('/rpc/message_reactors')) {
    return json([
      {'user_id': _me, 'display_name': 'علي حسن', 'avatar_path': null, 'emoji': _heart},
      {'user_id': _friend, 'display_name': 'Omar Hassan', 'avatar_path': null, 'emoji': _joy},
    ]);
  }
  if (path.endsWith('/rpc/react_to_message')) {
    final body = jsonDecode(r.body) as Map;
    _reactions = [
      ..._reactions.where((x) => x['message_id'] != body['p_message_id'] || x['mine'] != true),
      if (body['p_emoji'] != null) {'message_id': body['p_message_id'], 'emoji': body['p_emoji'], 'count': 1, 'mine': true},
    ];
    return json([
      if (body['p_emoji'] != null) {'emoji': body['p_emoji'], 'count': 1},
    ]);
  }
  if (path.endsWith('/messages') && r.method == 'GET') {
    final after = int.tryParse((r.url.queryParameters['id'] ?? '').replaceFirst('gt.', '')) ?? 0;
    final list = _rows.where((m) => (m['id']! as int) > after).toList();
    return json((r.url.queryParameters['order'] ?? '').contains('desc') ? list.reversed.toList() : list);
  }
  final one = (r.headers['accept'] ?? r.headers['Accept'] ?? '').contains('pgrst.object');
  if (path.endsWith('/conversations')) {
    final row = {'kind': 'direct', 'is_locked': false, 'photo_path': null};
    return json(one ? row : [row]);
  }
  if (one) return json({'code': 'PGRST116', 'message': '0 rows', 'details': 'The result contains 0 rows', 'hint': null}, 406);
  return json(const []);
}

Future<void> Function(String path) ask = _get;
Future<void> _get(String path) async {
  final client = HttpClient();
  try {
    final answer = await (await client.getUrl(Uri.parse('http://127.0.0.1:8123$path'))).close();
    await answer.drain<void>();
  } finally {
    client.close();
  }
}

/// Which of the parts to show this time (an iPhone keeps the environment from the app).
Future<String> _part() async {
  final client = HttpClient();
  try {
    final answer = await (await client.getUrl(Uri.parse('http://127.0.0.1:8123/part'))).close();
    return (await answer.transform(utf8.decoder).join()).trim();
  } finally {
    client.close();
  }
}

Future<void> Function(int ms) wait = (ms) => Future<void>.delayed(Duration(milliseconds: ms));
Future<void> _shot(String name, [int after = 1400]) async {
  await wait(after);
  await ask('/shot/$name');
}

Future<void> _say(String line) => ask('/say?${Uri.encodeQueryComponent(line)}');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final problems = <String>{};
  FlutterError.onError = (d) => problems.add('${d.exceptionAsString().split('\n').first}\n${d.stack.toString().split('\n').take(6).join('\n')}');
  await lg.LiquidGlassWidgets.initialize(enablePerformanceMonitor: false, warmUpMode: lg.GlassWarmUpMode.auto);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await Future.wait([Texts.load(), PhoneFont.load()]);
  Opening.end();
  await Supabase.initialize(url: 'http://127.0.0.1:1', publishableKey: 'test', httpClient: MockClient(answer));
  final scope = ProviderContainer(overrides: [authProvider.overrideWith((ref) => SignedIn())]);
  runApp(
    lg.LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      child: UncontrolledProviderScope(container: scope, child: const Look()),
    ),
  );
  await wait(2500);
  await _say('font ${PhoneFont.family} ${PhoneFont.fallback} locale ${PlatformDispatcher.instance.locale}');
  final router = scope.read(routerProvider);
  try {
    switch (await _part()) {
      case 'alert':
        unawaited(
          showGlassAlert(
            router.routerDelegate.navigatorKey.currentContext!,
            title: st('messages.deleteTitle'),
            message: '${st('messages.deleteBody')} $_cup',
            actions: const [GlassAction('إلغاء'), GlassAction('حذف', destructive: true)],
          ),
        );
        await _shot('alert', 1800);
      case 'field':
        unawaited(
          showGlassAlert(
            router.routerDelegate.navigatorKey.currentContext!,
            title: 'أضف رابطاً',
            message: 'يظهر الرابط في بروفايلك.',
            field: TextEditingController(),
            placeholder: 'الاسم الذي يظهر',
            actions: const [GlassAction('إلغاء'), GlassAction('حفظ')],
          ),
        );
        await _shot('alert-field', 2600);
      case 'season':
        await seasons(router);
      default:
        await pages(router, LiveWidgetController(WidgetsBinding.instance));
    }
  } catch (e, s) {
    await _say('stopped: $e\n$s');
  }
  await _say('problems ${problems.length}\n${problems.join('\n\n')}');
  await ask('/done');
}

Future<void> pages(GoRouter router, WidgetController look) async {
  await _shot('home');
  unawaited(router.push('/match/99999999-9999-4999-8999-999999999999'));
  await _shot('no-match', 2200);
  router.pop();
  await wait(600);
  unawaited(router.push('/chat/$_chat', extra: 'Omar Hassan'));
  await _shot('chat', 2600);
  await ask('/ui/appearance/light');
  await _shot('chat-light');
  await ask('/ui/appearance/dark');
  await ask('/ui/content_size/accessibility-large');
  await _shot('chat-large');
  await ask('/ui/content_size/extra-small');
  await _shot('chat-small');
  await ask('/ui/content_size/large');
  await wait(800);
  await look.tap(find.byType(TextField));
  await _shot('keyboard', 1800);
  final smiley = find.descendant(
    of: find.byType(ChatComposer),
    matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.label == st('messages.emojiOpen')),
  );
  await look.tap(smiley.first);
  await _shot('panel-60ms', 60);
  await _shot('panel');
  final cells = find.descendant(of: find.byType(EmojiPanel), matching: find.byType(OwnEmojiImage));
  await _say('cells ${cells.evaluate().length}');
  final written = look.widget<TextField>(find.byType(TextField)).controller!;
  written.value = const TextEditingValue(text: 'هلا بيك ', selection: TextSelection.collapsed(offset: 8));
  await wait(200);
  for (final i in [1, 4, 2]) {
    await look.tap(cells.at(i));
    await wait(350);
  }
  await _shot('typed');
  final keys = find.descendant(
    of: find.byType(ChatComposer),
    matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.label == st('messages.keyboard')),
  );
  await look.tap(keys.first);
  await _shot('keyboard-again');
  FocusManager.instance.primaryFocus?.unfocus();
  await wait(900);
  await look.longPress(find.byType(MessageText).at(1));
  await _shot('menu');
  final strip = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == OwnEmoji.fire.label);
  await look.tap(strip.last);
  await _shot('reacted', 1600);
  await look.tap(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'ReactionChip').first);
  await _shot('reactors', 1800);
}

Future<void> seasons(GoRouter router) async {
  Season season(Occasion occasion) => Season(
    id: occasion.key,
    occasion: occasion,
    effects: SeasonEffect.values,
    transition: true,
    starts: DateTime.now().subtract(const Duration(days: 1)),
    ends: DateTime.now().add(const Duration(days: 1)),
    active: true,
  );
  for (final o in Occasion.values) {
    Seasons.use([season(o)]);
    await _shot('season-${o.name}-1', 2400);
    await _shot('season-${o.name}-2', 1200);
    await wait(4000);
    unawaited(router.push('/chat/$_chat', extra: 'Omar Hassan'));
    await _shot('season-${o.name}-turn', 220);
    await _shot('season-${o.name}-chat', 1600);
    router.pop();
    await wait(1500);
  }
}

/// The app's own frame (app.dart), without what asks for notifications.
class Look extends ConsumerWidget {
  const Look();

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    debugShowCheckedModeBanner: false,
    routerConfig: ref.watch(routerProvider),
    theme: buildTheme(Palette.light),
    darkTheme: buildTheme(Palette.darkPalette),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: BackdropGroup(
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
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
