import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/features/messages/chat_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

const _me = '11111111-1111-4111-8111-111111111111', _friend = '22222222-2222-4222-8222-222222222222';
const _chat = '7c9e6679-7425-40de-944b-e07fc1f90ae7';

class _SignedIn extends AuthState {
  @override
  String? get userId => _me;
}

/// The conversation's messages, and how many times it was marked read.
final _rows = <Map<String, Object?>>[];
int _reads = 0;

void _arrives(String body) => _rows.add({'id': _rows.length + 1, 'sender_id': _friend, 'body': body, 'created_at': '2026-12-25T17:30:0${_rows.length}Z'});

Future<http.Response> _answer(http.Request r) async {
  http.Response json(Object? v) => http.Response(jsonEncode(v), 200, headers: {'content-type': 'application/json; charset=utf-8'}, request: r);
  final path = r.url.path;
  if (path.endsWith('/rpc/mark_conversation_read')) {
    _reads++;
    return json(null);
  }
  if (path.endsWith('/conversations')) {
    return json([
      {'kind': 'direct', 'is_locked': false, 'photo_path': null},
    ]);
  }
  if (path.endsWith('/messages')) {
    final after = int.tryParse((r.url.queryParameters['id'] ?? '').replaceFirst('gt.', '')) ?? 0;
    return json(_rows.where((m) => (m['id']! as int) > after).toList());
  }
  return json(const []);
}

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test', httpClient: MockClient(_answer));
  });

  testWidgets('a message is read only while its chat is in front: not from another app, nor under another page', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    Future<void> poll() async {
      // The chat asks for new messages every 8 seconds, on the screen or not.
      await tester.pump(const Duration(seconds: 9));
      await tester.pump(const Duration(milliseconds: 100));
    }

    void app(AppLifecycleState s) => tester.binding.handleAppLifecycleStateChanged(s);
    app(AppLifecycleState.resumed);
    _arrives('أول');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith((ref) => _SignedIn())],
        child: MaterialApp(
          navigatorKey: nav,
          theme: buildTheme(Palette.light),
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const ChatScreen(conversationId: _chat, title: 'رانيا'),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('أول'), findsOneWidget);
    expect(_reads, 1, reason: 'opened');

    _arrives('ثانية');
    await poll();
    expect(_reads, 2, reason: 'arrived in front of the member');

    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      app(s);
    }
    _arrives('ثالثة');
    await poll();
    expect(_reads, 2, reason: 'the member is in another app');
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      app(s);
    }
    await tester.pump(const Duration(seconds: 1));
    expect(_reads, 3, reason: 'came back to it');
    expect(find.text('ثالثة'), findsOneWidget);

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    _arrives('رابعة');
    await poll();
    expect(_reads, 3, reason: 'under another page');
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(_reads, 4, reason: 'back on the chat');

    await tester.pumpWidget(const SizedBox());
    // Supabase's own: the session's refresh (started on coming back) and the live connection's end.
    Supabase.instance.client.auth.stopAutoRefresh();
    await tester.pump(const Duration(seconds: 90));
  });
}
