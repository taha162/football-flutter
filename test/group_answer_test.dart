import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/calls.dart';
import 'package:al_malab/core/texts.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _me = '11111111-1111-4111-8111-111111111111', _friend = '22222222-2222-4222-8222-222222222222';
const _call = '7c9e6679-7425-40de-944b-e07fc1f90ae7';

/// A group's call that rings here, as the database answers about it.
final _joins = <Map<String, dynamic>>[];
int _checks = 0;
bool _over = false;

Map<String, Object?> _state() => {
  'id': _call,
  'conversation_id': 'g1',
  'status': _over ? 'ended' : 'open',
  'title': 'خماسي الجمعة',
  'photo_path': null,
  'started_by': _friend,
  'mine': _joins.isEmpty ? 'ringing' : 'joined',
  'session': _joins.isEmpty ? null : 'session-${_joins.length}',
  'talked_at': null,
  'members': [
    {'user_id': _friend, 'name': 'علي', 'avatar_path': null, 'status': 'joined', 'session': 'theirs', 'muted': false},
    {'user_id': _me, 'name': 'أحمد', 'avatar_path': null, 'status': _joins.isEmpty ? 'ringing' : 'joined', 'session': null, 'muted': false},
  ],
};

Future<http.Response> _answer(http.Request r) async {
  http.Response json(Object? v, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(v)), status, headers: {'content-type': 'application/json; charset=utf-8'}, request: r);
  switch (r.url.path.split('/').last) {
    case 'group_call_members':
      return json([
        {'call_id': _call},
      ]);
    case 'group_call_state':
      _checks++;
      return json(_state());
    case 'join_group_call':
      if (_over) return json({'code': 'P0001', 'message': 'call_ended'}, 400);
      _joins.add(jsonDecode(r.body) as Map<String, dynamic>);
      return json(_state());
  }
  return json(const []);
}

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test', httpClient: MockClient(_answer));
  });

  setUp(() {
    _joins.clear();
    _checks = 0;
    _over = false;
  });

  /// The microphone takes this long (the phone asks whether to allow it).
  void microphone(WidgetTester tester, Duration after) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      if (call.method != 'getUserMedia') return null;
      await Future<void>.delayed(after);
      return {'streamId': 's', 'audioTracks': <Object>[], 'videoTracks': <Object>[]};
    });
  }

  Future<CallEngine> rung(WidgetTester tester) async {
    final engine = CallEngine()..watch(_me);
    engine.pushedCall(_call);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(engine.phase, CallPhase.incoming);
    expect(engine.group?.title, 'خماسي الجمعة');
    return engine;
  }

  Future<void> over(WidgetTester tester, CallEngine engine) async {
    engine.dispose();
    // Out of the app, the database's client stops its own timers.
    for (final state in const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 90));
  }

  testWidgets("a group's call is joined once, however long the microphone takes", (tester) async {
    microphone(tester, const Duration(seconds: 10));
    final engine = await rung(tester);
    final before = _checks;
    engine.accept();
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(_joins, isEmpty, reason: 'not before the microphone is ready');
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(_joins, [
      {'p_conversation_id': 'g1', 'p_call_id': _call},
    ]);
    expect(engine.phase, CallPhase.connecting);
    expect(_checks, before, reason: 'no check-in while joining');
    await over(tester, engine);
  });

  testWidgets('a call that ended while it was being answered ends here too, and starts no other', (tester) async {
    microphone(tester, const Duration(seconds: 1));
    final engine = await rung(tester);
    _over = true;
    engine.accept();
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(_joins, isEmpty);
    expect(engine.phase, CallPhase.ended);
    expect(engine.note, CallNote.ended);
    await over(tester, engine);
  });
}
