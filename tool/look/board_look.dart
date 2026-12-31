// Temporary: the player's card on a virtual iPhone, and the lock screen as a match kicks off.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/player_card.dart';
import 'package:al_malab/features/profile/player_card_screen.dart';
import 'package:al_malab/ui/player_card.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

Future<String> _get(String path) async {
  final client = HttpClient();
  try {
    final answer = await (await client.getUrl(Uri.parse('http://127.0.0.1:8123$path'))).close();
    return (await answer.transform(utf8.decoder).join()).trim();
  } finally {
    client.close();
  }
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

final _page = ValueNotifier<Widget>(const SizedBox());

PlayerCardData _card(int m, {List<String> positions = const ['forward']}) =>
    PlayerCardData(id: 'x$m', name: 'كرار حيدر', positions: positions, city: 'الموصل', matches: m, goals: 23, assists: 11, cleanSheets: 6, rating: 4.7);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Texts.load();
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      theme: buildTheme(Palette.darkPalette),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: ValueListenableBuilder(valueListenable: _page, builder: (_, w, _) => w),
        ),
      ),
    ),
  );
  await _wait(3000);
  final part = await _get('/part');
  if (part == 'card') {
    final frames = <int>[];
    WidgetsBinding.instance.addTimingsCallback((t) => frames.addAll(t.map((f) => f.totalSpan.inMicroseconds)));
    final t = Stopwatch()..start();
    var foil = -1;
    void came() => foil = t.elapsedMilliseconds;
    CardFoil.arrives.addListener(came);
    _page.value = PlayerCardView(key: const ValueKey(61), card: _card(61), mine: true);
    await _wait(700);
    final a = t.elapsedMilliseconds;
    await _get('/shot/first-a');
    final b = t.elapsedMilliseconds;
    await _get('/shot/first-b');
    await _wait(1500);
    await _get('/shot/first-c');
    await _get('/say?first+foil=${foil}ms+a=${a}ms+b=${b}ms');
    // A finger turning it.
    final size = WidgetsBinding.instance.platformDispatcher.views.first;
    final middle = Offset(size.physicalSize.width / size.devicePixelRatio / 2, 330);
    final g = GestureBinding.instance;
    g.handlePointerEvent(PointerDownEvent(position: middle));
    for (var i = 1; i <= 20; i++) {
      g.handlePointerEvent(PointerMoveEvent(position: middle + Offset(i * 7.0, i * 2.0), delta: const Offset(7, 2)));
      await _wait(16);
    }
    await _get('/shot/card-turned');
    g.handlePointerEvent(PointerUpEvent(position: middle + const Offset(140, 40)));
    await _wait(1500);
    g.handlePointerEvent(PointerDownEvent(position: middle));
    g.handlePointerEvent(PointerUpEvent(position: middle));
    await _wait(1200);
    await _get('/shot/card-back');
    _page.value = Center(child: FittedBox(child: PlayerCardStory(card: _card(22, positions: const ['goalkeeper']), on: '31/12/2026')));
    await _wait(900);
    await _get('/shot/card-story');
    frames.sort();
    await _get('/say?card+foil=${CardFoil.program != null}+frames=${frames.length}+median=${frames[frames.length ~/ 2]}us+p95=${frames[frames.length * 95 ~/ 100]}us');
  } else {
    const board = MethodChannel('malaab/board');
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    await board.invokeMethod<void>('end');
    final shown = await board.invokeMethod<bool>('show', {
      'matchId': '7c9e6679-7425-40de-944b-e07fc1f90a0a',
      'key': '0' * 48,
      'report': 'https://127.0.0.1:1/api/board',
      'state': jsonEncode({
        'title': 'خماسي الثلاثاء',
        'place': 'ملعب الزهور',
        'startsAt': now + 45,
        'endsAt': now + 45 + 5400,
        'players': 9,
        'total': 10,
        'phase': 'on',
      }),
    });
    await _get('/say?kick+$shown+dismissed=${(await board.invokeListMethod<String>('dismissed'))?.length}');
  }
  await _get('/done');
}
