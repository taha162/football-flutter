import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/search_text.dart';
import 'package:al_malab/core/session.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/booking_rules.dart';
import 'package:al_malab/data/venue_manage.dart';
import 'package:al_malab/features/admin/admin_screen.dart';
import 'package:al_malab/features/manage/venue_dashboard.dart';
import 'package:al_malab/features/messages/chat_screen.dart';
import 'package:al_malab/features/messages/messages_screen.dart';
import 'package:al_malab/features/notifications/notifications_screen.dart';
import 'package:al_malab/ui/bits.dart';
import 'package:al_malab/ui/icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

const _me = '11111111-1111-4111-8111-111111111111', _friend = '22222222-2222-4222-8222-222222222222', _other = '33333333-3333-4333-8333-333333333333';
const _chat = '7c9e6679-7425-40de-944b-e07fc1f90ae7';

class _SignedIn extends AuthState {
  @override
  String? get userId => _me;
}

/// What was asked of the database, and what it says no to.
final _asked = <String, List<Map<String, dynamic>>>{};
final _refused = <String>{};
List<Map<String, Object?>> _news = [];

Future<http.Response> _answer(http.Request r) async {
  http.Response json(Object? v, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(v)), status, headers: {'content-type': 'application/json; charset=utf-8'}, request: r);
  final path = r.url.path.split('/').last;
  if (r.url.path.contains('/rpc/')) {
    _asked.putIfAbsent(path, () => []).add((r.body.isEmpty ? null : jsonDecode(r.body) as Map<String, dynamic>?) ?? {});
    if (_refused.contains(path)) return json({'code': 'P0001', 'message': 'something_wrong'}, 400);
  }
  switch (path) {
    case 'my_conversations':
      return json([
        {
          'conversation_id': _chat,
          'kind': 'group',
          'title': 'خماسي الجمعة',
          'last_message': 'هلا',
          'last_message_at': '2026-12-25T17:30:00Z',
          'unread_count': 0,
        },
      ]);
    case 'my_friends':
      return json([
        {'user_id': _friend, 'display_name': 'أحمد الجبوري', 'username': 'ahmed', 'avatar_path': null, 'relation': 'friend'},
        {'user_id': '44444444-4444-4444-8444-444444444444', 'display_name': 'احمد كريم', 'username': null, 'avatar_path': null, 'relation': 'incoming'},
      ]);
    case 'profiles':
      final asked = r.url.queryParameters['username'] ?? '';
      return json([
        if (asked == 'ilike.zaid%') {'id': _other, 'display_name': 'زيد حسن', 'username': 'zaid_9', 'avatar_path': null, 'city': null},
      ]);
    case 'notifications':
      return json(_news);
    case 'conversations':
      return json([
        {'kind': 'direct', 'is_locked': false, 'photo_path': null},
      ]);
    case 'messages':
      return json([
        if (!(r.url.queryParameters['id'] ?? '').startsWith('gt.')) {'id': 1, 'sender_id': _me, 'body': 'نلعب الساعة ٨', 'created_at': '2026-12-25T17:30:00Z'},
      ]);
  }
  return json(const []);
}

Widget _app(Widget page) => ProviderScope(
  overrides: [authProvider.overrideWith((ref) => _SignedIn())],
  child: MaterialApp(
    theme: buildTheme(Palette.light).copyWith(platform: TargetPlatform.android),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: page,
  ),
);

/// The timers of the database's client run out before the test ends.
Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 90));
}

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test', httpClient: MockClient(_answer));
  });
  setUp(() {
    _asked.clear();
    _refused.clear();
  });

  test('a booking can be deleted once it is over and owes nobody anything', () {
    final now = DateTime.utc(2026, 12, 31, 12);
    bool can(String status, {String ends = '2026-12-30T10:00:00Z', String? expires, String? deposit}) =>
        bookingRemovable(status: status, endsAt: ends, expiresAt: expires, depositStatus: deposit, now: now);
    const later = '2027-01-02T10:00:00Z';
    expect(can('completed'), isTrue);
    expect(can('confirmed'), isTrue, reason: 'played, and nobody marked it');
    expect(can('confirmed', ends: later), isFalse, reason: 'still to come');
    expect(can('cancelled', ends: later), isTrue);
    expect(can('rejected', ends: later), isTrue);
    expect(can('requested', ends: later, expires: '2027-01-01T10:00:00Z'), isFalse);
    expect(
      can('requested', ends: later, expires: '2026-12-31T11:00:00Z'),
      isTrue,
      reason: 'its time to pay ran out',
    );
    // A deposit to give back, or one sent that nobody answered.
    expect(can('cancelled', deposit: 'refund_due'), isFalse);
    expect(can('requested', deposit: 'reported'), isFalse);
    expect(can('cancelled', deposit: 'refunded'), isTrue);
  });

  test('a name is found however it is written; a username only where it can be one', () {
    expect(foldName('أحمد'), foldName('احمد'));
    expect(foldName('فاطِمة'), foldName('فاطمه'));
    expect(foldName('مصطفى  Ali'), foldName('مصطفي ali'));
    expect(usernameStart('@Zaid_9'), 'zaid_9');
    expect(usernameStart('زيد'), isNull);
    expect(usernameStart('a'), isNull);
    expect(usernameStart('ali%'), isNull);
  });

  testWidgets('a past booking is deleted from the venue after a yes; one to come, or for staff, has no such button', (tester) async {
    final now = DateTime.utc(2026, 12, 31, 12);
    var deleted = 0;
    StaffBooking booking(Map<String, dynamic> over) => StaffBooking({
      'id': 'b1',
      'status': 'completed',
      'starts_at': '2026-12-30T09:00:00Z',
      'ends_at': '2026-12-30T10:00:00Z',
      'price_total': 30000,
      'requester': {'display_name': 'علي'},
      'venue_removed_at': null,
      ...over,
    });
    Future<void> show(StaffBooking b, {bool manager = true}) => tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            child: StaffRow(booking: b, act: (_, _) async => true, now: now, onDelete: manager ? () => deleted++ : null),
          ),
        ),
      ),
    );
    final button = find.text(st('bookings.delete'));
    await show(booking({'status': 'confirmed', 'starts_at': '2027-01-02T09:00:00Z', 'ends_at': '2027-01-02T10:00:00Z'}));
    expect(button, findsNothing);
    await show(booking({'deposit_status': 'refund_due', 'deposit_amount': 5000}));
    expect(button, findsNothing);
    await show(booking({}), manager: false);
    expect(button, findsNothing);
    // A database without the migration doesn't send the column.
    await show(StaffBooking({'id': 'b1', 'status': 'completed', 'starts_at': '2026-12-30T09:00:00Z', 'ends_at': '2026-12-30T10:00:00Z', 'price_total': 0}));
    expect(button, findsNothing);

    await show(booking({}));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text(st('bookings.deleteVenueNote')), findsOneWidget);
    expect(deleted, 0);
    await tester.tap(button.last);
    await tester.pumpAndSettle();
    expect(deleted, 1);
    await _leave(tester);
  });

  testWidgets('deleting for good says what goes, and waits for the word', (tester) async {
    final sent = <String>[];
    Widget card(DeletionInfo? info) => _app(
      Scaffold(
        body: SingleChildScrollView(
          child: DeleteForever(
            key: ValueKey(info),
            preview: () => Future.value(info),
            delete: (word, reason) async {
              sent.add('$word $reason');
              return false;
            },
          ),
        ),
      ),
    );
    await tester.pumpWidget(card(null));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(st('admin.deleteNotReady')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.pumpWidget(card((intro: 'ملعب', goesTitle: 'يُحذف', goes: ['12 حجزاً'], stays: [], blocked: 'له حجوزات قادمة')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('له حجوزات قادمة'), findsOneWidget);
    expect(find.text(st('admin.deleteSubmit')), findsNothing);

    await tester.pumpWidget(card((intro: 'ملعب', goesTitle: 'يُحذف', goes: ['12 حجزاً'], stays: ['التقييمات'], blocked: null)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('• 12 حجزاً'), findsOneWidget);
    await tester.tap(find.text(st('admin.deleteSubmit')), warnIfMissed: false);
    await tester.pump();
    expect(sent, isEmpty);
    await tester.enterText(find.byType(TextField).first, 'تجربة');
    await tester.enterText(find.byType(TextField).last, 'حذف');
    await tester.pump();
    await tester.tap(find.text(st('admin.deleteSubmit')));
    await tester.pump();
    expect(sent, ['حذف تجربة']);
    await _leave(tester);
  });

  testWidgets('the keyboard coming up keeps the sheet as it is, and the word can be typed', (tester) async {
    addTearDown(tester.view.reset);
    var asked = 0;
    final sent = <String>[];
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showSheet<void>(
                context,
                title: 'حذف المباراة',
                builder: (_) => DeleteForever(
                  preview: () async {
                    asked++;
                    await Future<void>.delayed(const Duration(milliseconds: 50));
                    return (intro: 'تُحذف', goesTitle: 'يُحذف معها', goes: ['قائمة اللاعبين'], stays: const <String>[], blocked: null);
                  },
                  delete: (word, reason) async {
                    sent.add(word);
                    return true;
                  },
                ),
              ),
              child: const Text('افتح'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).last);
    // As the phone raises it: a little more with every frame.
    for (final h in [90.0, 300.0, 600.0, 840.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: h);
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byType(TextField), findsNWidgets(2), reason: 'keyboard at $h');
    }
    expect(asked, 1);
    expect(tester.widget<EditableText>(find.byType(EditableText).last).focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField).last, 'حذف');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(st('admin.deleteSubmit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(st('admin.deleteSubmit')));
    await tester.pumpAndSettle();
    expect(sent, ['حذف']);
    expect(find.byType(DeleteForever), findsNothing);
    await _leave(tester);
  });

  testWidgets('old matches: nothing to delete, no card; else the age, the word, then they go', (tester) async {
    final runs = <(String, Map<String, dynamic>)>[];
    Widget card(Map<int, int> counts) => _app(
      Scaffold(
        body: SingleChildScrollView(
          child: OldMatchesCard(
            key: ValueKey(counts),
            counts: counts,
            onDone: () async {},
            run: (op, input) async {
              runs.add((op, input));
              return false;
            },
          ),
        ),
      ),
    );
    await tester.pumpWidget(card(const {0: 0, 7: 0, 30: 0, 90: 0, 180: 0, 365: 0}));
    expect(find.text(st('admin.oldMatchesTitle')), findsNothing);
    await tester.pumpWidget(card(const {0: 12, 7: 10, 30: 9, 90: 7, 180: 3, 365: 0}));
    await tester.tap(find.text(st('admin.oldMatchesSubmit')), warnIfMissed: false);
    await tester.pump();
    expect(runs, isEmpty);
    await tester.enterText(find.byType(TextField).last, 'حذف');
    await tester.pump();
    await tester.tap(find.text(st('admin.oldMatchesSubmit')));
    await tester.pump();
    expect(runs.single.$1, 'delete_old_matches');
    expect(runs.single.$2, {'days': 180, 'confirm': 'حذف'});
    await _leave(tester);
  });

  testWidgets('a notification is swiped away or deleted with the button behind it, and all of them after a yes; back if it could not be', (tester) async {
    _news = [
      for (var i = 1; i <= 3; i++)
        {
          'id': 'n$i',
          'type': 'broadcast',
          'payload': {'title': 'خبر $i', 'body': 'نص'},
          'read_at': '2026-12-30T10:00:00Z',
          'created_at': '2026-12-30T10:0$i:00Z',
        },
    ];
    await tester.pumpWidget(_app(const NotificationsScreen()));
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('خبر'), findsNWidgets(3));

    // No crosses: a short pull holds the button open, and a tap on it deletes.
    expect(find.byIcon(PhBold.x), findsNothing);
    await tester.drag(find.text('خبر 1'), const Offset(-90, 0));
    await tester.pumpAndSettle();
    expect(find.text('خبر 1'), findsOneWidget);
    await tester.tap(find.byIcon(PhFill.trash));
    await tester.pumpAndSettle();
    expect(find.text('خبر 1'), findsNothing);
    expect(_asked['delete_notifications']!.single, {
      'p_ids': ['n1'],
    });
    await tester.drag(find.text('خبر 2'), const Offset(700, 0));
    await tester.pumpAndSettle();
    expect(find.text('خبر 2'), findsNothing);
    expect(_asked['delete_notifications']!.last, {
      'p_ids': ['n2'],
    });

    _refused.add('delete_notifications');
    await tester.drag(find.text('خبر 3'), const Offset(-700, 0));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('خبر 3'), findsOneWidget, reason: 'it could not be deleted');
    _refused.clear();
    await tester.pump(const Duration(seconds: 6));

    await tester.tap(find.text(st('notificationsPage.clear')));
    await tester.pumpAndSettle();
    expect(find.text(st('notificationsPage.clearNote')), findsOneWidget);
    await tester.tap(find.text(st('notificationsPage.clear')).last);
    await tester.pumpAndSettle();
    expect(_asked['delete_notifications']!.last, {'p_ids': null});
    expect(find.text(st('notificationsPage.empty')), findsOneWidget);
    await _leave(tester);
  });

  testWidgets('a message is edited in the box it was written in, and what was being written comes back', (tester) async {
    await tester.pumpWidget(_app(const ChatScreen(conversationId: _chat, title: 'رانيا')));
    await tester.pump(const Duration(seconds: 1));
    final box = find.byType(TextField);
    String written() => tester.widget<TextField>(box).controller!.text;
    await tester.enterText(box, 'مسودة');
    await tester.pump();

    Future<void> edit() async {
      await tester.longPress(find.text('نلعب الساعة ٨'));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text(st('messages.edit')).last);
      // The menu goes, then the bar is ready.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
    }

    await edit();
    expect(find.text('تعديل الرسالة'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(written(), 'نلعب الساعة ٨');
    await tester.tap(find.byTooltip('إلغاء التعديل'));
    await tester.pump(const Duration(seconds: 1));
    expect(written(), 'مسودة');

    await edit();
    await tester.enterText(box, 'نلعب الساعة ٩');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.bySemanticsLabel(st('messages.save')));
    await tester.pump(const Duration(seconds: 1));
    expect(_asked['edit_message']!.single, {'p_message_id': 1, 'p_body': 'نلعب الساعة ٩'});
    expect(find.text('نلعب الساعة ٩'), findsOneWidget);
    expect(find.text('تعديل الرسالة'), findsNothing);
    expect(written(), 'مسودة');
    await _leave(tester);
  });

  testWidgets('the messages search finds the conversation, a friend by name and anyone by username', (tester) async {
    await tester.pumpWidget(_app(const MessagesScreen()));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('خماسي الجمعة'), findsOneWidget);
    expect(find.text('أحمد الجبوري'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^إضافة صديق')), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'احمد');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('أحمد الجبوري'), findsOneWidget);
    expect(find.text('احمد كريم'), findsNothing, reason: 'not a friend yet');
    expect(find.text('خماسي الجمعة'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zaid');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('زيد حسن'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'خماسي');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('خماسي الجمعة'), findsOneWidget);
    expect(find.text('زيد حسن'), findsNothing);
    await _leave(tester);
  });

  testWidgets('tabs in a row reach both edges of the screen, never cut inside its margin, and the chosen one shows', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: PillTabs<int>(tabs: [for (var i = 0; i < 9; i++) (i, 'تبويب رقم $i')], value: 6, onChanged: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final row = tester.getRect(find.byType(SingleChildScrollView));
    expect((row.left, row.right), (0.0, 390.0));
    final chosen = tester.getRect(find.text('تبويب رقم 6'));
    expect(chosen.left, greaterThanOrEqualTo(0));
    expect(chosen.right, lessThanOrEqualTo(390));
    await _leave(tester);
  });
}
