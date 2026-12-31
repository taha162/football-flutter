// ignore_for_file: invalid_use_of_visible_for_testing_member
// Temporary: the app on a virtual iPhone, with sample answers in place of the
// database, asking tool/look/server.py for a picture at each step.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:al_malab/app.dart';
import 'package:al_malab/core/calls.dart';
import 'package:al_malab/core/peer_link.dart';
import 'package:al_malab/core/phone_font.dart';
import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/venue_manage.dart';
import 'package:al_malab/features/calls/call_overlay.dart';
import 'package:al_malab/data/deposit.dart';
import 'package:al_malab/features/manage/venue_dashboard.dart';
import 'package:al_malab/features/venues/deposit_payment.dart';
import 'package:al_malab/features/opening/opening_look.dart';
import 'package:al_malab/features/opening/opening_screen.dart';
import 'package:al_malab/features/season/season.dart';
import 'package:al_malab/features/season/season_layer.dart';
import 'package:al_malab/ui/emoji.dart';
import 'package:al_malab/ui/glass.dart';
import 'package:al_malab/ui/keyboard.dart';
import 'package:al_malab/ui/kit.dart';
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
  if (path.endsWith('/rpc/my_conversations')) {
    return json([
      for (final (i, name) in const [
        'خماسي الجمعة',
        'مصطفى الجبوري',
        'Omar Hassan',
        'فريق الموصل',
        'علي حسن',
        'حسين كريم',
        'ياسر محمد',
        'أحمد صالح',
        'سيف علي',
      ].indexed)
        {
          'conversation_id': '7c9e6679-7425-40de-944b-e07fc1f90a0$i',
          'kind': i == 0 ? 'group' : 'direct',
          'title': name,
          'last_message_at': '2026-12-31T1$i:10:00Z',
          'last_message': 'اي أكيد، الساعة 8 بملعب الزهور',
          'unread_count': i < 2 ? 3 : 0,
        },
    ]);
  }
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
  final scope = ProviderContainer(overrides: [authProvider.overrideWith((ref) => SignedIn()), callProvider.overrideWith((ref) => _engine)]);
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
    final look = LiveWidgetController(WidgetsBinding.instance);
    switch (await _part()) {
      case 'glass':
        await glass(router);
      case 'chat':
        await chat(router, look);
      case 'venue':
        await venue(router);
      case 'call':
        await call(router);
      case 'bars':
        await bars(router);
      default:
        await snow(router, look);
    }
  } catch (e, s) {
    await _say('stopped: $e\n$s');
  }
  await _say('problems ${problems.length}\n${problems.join('\n\n')}');
  await ask('/done');
}

BuildContext _on(GoRouter router) => router.routerDelegate.navigatorKey.currentContext!;

/// Apple's own glass behind the app's windows, over a page full of colours.
Future<void> glass(GoRouter router) async {
  router.go('/messages');
  await _shot('messages', 2200);
  Widget form(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const T('نافذة من التطبيق', size: 20, weight: FontWeight.w700),
        const SizedBox(height: 8),
        T('كلام عادي بلون هادئ حتى نشوف وضوح القراءة فوق الزجاج.', color: context.colors.muted),
        const SizedBox(height: 16),
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: T('سطر من القائمة رقم $i', weight: FontWeight.w600),
          ),
        PrimaryButton(label: 'حفظ', onPressed: () {}),
      ],
    ),
  );
  for (final mode in const ['dark', 'light']) {
    await ask('/ui/appearance/$mode');
    await wait(900);
    unawaited(showGlassSheet<void>(_on(router), builder: form));
    await _shot('sheet-$mode-moving', 180);
    await _shot('sheet-$mode', 1200);
    Navigator.of(_on(router), rootNavigator: true).pop();
    await wait(700);
    unawaited(showGlassOptions(_on(router), title: 'خيارات', options: const [GlassAction('كتم'), GlassAction('تثبيت'), GlassAction('حذف', destructive: true)]));
    await _shot('options-$mode', 1200);
    Navigator.of(_on(router), rootNavigator: true).pop();
    await wait(700);
  }
  await ask('/ui/appearance/dark');
}

Future<void> chat(GoRouter router, WidgetController look) async {
  unawaited(router.push('/chat/$_chat', extra: 'Omar Hassan'));
  await wait(2600);
  for (final mode in const ['light', 'dark']) {
    await ask('/ui/appearance/$mode');
    await wait(900);
    await look.longPress(find.byWidgetPredicate((w) => w is MessageText && w.text.startsWith('Ok bro')));
    await _shot('menu-$mode');
    if (mode == 'light') {
      await look.tapAt(const Offset(200, 90));
      await wait(700);
    }
  }
  await look.tap(find.text(st('messages.edit')).last);
  await _shot('editing', 1800);
}

/// The page of the owner's picture.
Future<void> venue(GoRouter router) async {
  final sample = ManagedVenue({
    'id': _chat,
    'name': 'الاندلس',
    'city_id': 'c1',
    'verification_status': 'verified',
    'booking_mode': 'platform',
    'facilities': ['parking', 'showers'],
    'buffer_minutes': 10,
    'min_notice_minutes': 60,
    'max_advance_days': 14,
    'cancellation_deadline_hours': 6,
    'city': {'name_ar': 'الموصل', 'currency': 'IQD'},
    'fields': [
      for (var i = 1; i < 6; i++)
        {
          'id': 'f$i',
          'name': 'ساحة $i',
          'surface': 'artificial_turf',
          'formats': ['5v5'],
          'price_per_hour': 30000,
          'is_active': true,
          'rules': <Object>[],
        },
    ],
    'hours': <Object>[],
    'images': <Object>[],
  });
  for (final tab in const ['fields', 'bookings']) {
    unawaited(
      Navigator.of(_on(router)).push(
        MaterialPageRoute<void>(
          builder: (_) => ManageVenueScreen(id: _chat, tab: tab, preview: (venue: sample, role: 'owner', deposit: 5000)),
        ),
      ),
    );
    await _shot('venue-$tab', 1800);
    final page = LiveWidgetController(WidgetsBinding.instance);
    await page.drag(find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last, const Offset(0, -140));
    await _shot('venue-$tab-scrolled', 900);
    Navigator.of(_on(router)).pop();
    await wait(700);
  }
}

final _engine = CallEngine();
Future<void> call(GoRouter router) async {
  _engine
    ..phase = CallPhase.active
    ..connectedAt = DateTime.now().subtract(const Duration(minutes: 3, seconds: 12))
    ..talking = const {'p0'}
    ..group = CallGroup(
      conversationId: 'g1',
      title: 'خماسي الجمعة',
      by: 'أحمد',
      people: [
        const CallPerson(id: 'me', name: 'أحمد', me: true, joined: true, muted: false),
        for (final (i, n) in const ['مصطفى', 'علي', 'حسين', 'ياسر', 'عمر'].indexed)
          CallPerson(id: 'p$i', name: n, me: false, joined: i != 4, muted: i == 1, link: i == 2 ? LinkState.reconnecting : LinkState.connected),
      ],
    )
    ..setMinimized(false);
  await _shot('call', 1600);
  _engine.setMinimized(true);
  await _shot('call-small', 1200);
}

/// The floating glass under a page's main action, over the page's end.
Future<void> bars(GoRouter router) async {
  const page = DepositPaymentScreen(
    booking: DepositBooking(id: 'b', venueId: 'v', venueName: 'الاندلس', price: 30000, deposit: 5000, currency: 'IQD', cancelHours: 24, sendBy: '2027-12-31T19:00:00Z'),
    methods: DepositMethods(card: '1234567890', holder: 'اسم صاحب البطاقة', zainCash: '07800000000'),
  );
  for (final mode in const ['dark', 'light']) {
    await ask('/ui/appearance/$mode');
    await wait(900);
    unawaited(Navigator.of(_on(router)).push(MaterialPageRoute<void>(builder: (_) => page)));
    await _shot('pay-$mode', 1800);
    final look = LiveWidgetController(WidgetsBinding.instance);
    await look.drag(find.byType(ListView).last, const Offset(0, -260));
    await _shot('pay-$mode-scrolled', 900);
    await look.drag(find.byType(ListView).last, const Offset(0, -900));
    await _shot('pay-$mode-end', 900);
    Navigator.of(_on(router)).pop();
    await wait(700);
  }
}

Future<void> snow(GoRouter router, WidgetController look) async {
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
  await _shot('snow-1', 1500);
  await _shot('snow-2', 3200);
  await _shot('snow-3', 7000);
  final size = PlatformDispatcher.instance.views.first.physicalSize / PlatformDispatcher.instance.views.first.devicePixelRatio;
  await look.dragFrom(Offset(size.width * 0.3, size.height - 128), Offset(size.width * 0.35, 0));
  await _shot('snow-touched', 120);
  await _shot('snow-after', 1500);
  router.go('/matches');
  await _shot('snow-bar', 6000);
  router.go('/');
  await _shot('snow-back', 5000);
  await ask('/ui/appearance/light');
  await _shot('snow-light', 6000);
  unawaited(router.push('/chat/$_chat', extra: 'Omar Hassan'));
  await _shot('snow-turn', 260);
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
                  const CallOverlay(),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
