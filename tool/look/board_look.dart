// Temporary: the match's boards on a virtual iPhone's lock screen.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

Future<String> _get(String path) async {
  final client = HttpClient();
  try {
    final answer = await (await client.getUrl(Uri.parse('http://127.0.0.1:8123$path'))).close();
    return (await answer.transform(utf8.decoder).join()).trim();
  } finally {
    client.close();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ColoredBox(color: Color(0xFF1F6B3A)));
  await Future<void>.delayed(const Duration(seconds: 4));
  const board = MethodChannel('malaab/board');
  final part = await _get('/part');
  final now = DateTime.now().millisecondsSinceEpoch / 1000;
  Map<String, Object?> state(double starts, [Map<String, Object?> more = const {}]) => {
    'title': 'خماسي الثلاثاء',
    'place': 'ملعب الزهور',
    'startsAt': starts,
    'endsAt': starts + 5400,
    'players': 9,
    'total': 10,
    'phase': 'on',
    ...more,
  };
  final boards = switch (part) {
    'before' => {'a': state(now + 5025), 'b': state(now + 65)},
    'play' => {
      'c': state(now - 2047, {'homeScore': 2, 'awayScore': 1}),
      'd': state(now - 700),
    },
    _ => {
      'e': state(now - 5400, {'homeScore': 5, 'awayScore': 4, 'phase': 'over', 'home': 'نسور الموصل', 'away': 'شباب الزهور الرياضي'}),
      'f': state(now + 3000, {'phase': 'cancelled'}),
    },
  };
  final said = StringBuffer('$part supported=${await board.invokeMethod<bool>('supported')}');
  await board.invokeMethod<void>('end');
  for (final e in boards.entries) {
    final shown = await board.invokeMethod<bool>('show', {
      'matchId': '7c9e6679-7425-40de-944b-e07fc1f90a0${e.key}',
      'key': '0' * 48,
      'report': 'https://127.0.0.1:1/api/board',
      'state': jsonEncode(e.value),
    });
    said.write(' ${e.key}=$shown');
  }
  said.write(' up=${await board.invokeListMethod<String>('active')} starter=${(await board.invokeMethod<String>('starter'))?.length}');
  await _get('/say?${Uri.encodeQueryComponent(said.toString())}');
  await _get('/done');
}
