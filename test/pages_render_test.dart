import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/match_detail.dart';
import 'package:al_malab/data/venues.dart';
import 'package:al_malab/features/match/match_screen.dart';
import 'package:al_malab/features/venues/venue_screen.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:al_malab/ui/score.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The two pages built from sample rows, on a small phone, in both themes:
/// nothing may overflow or throw (the real rows come from the database).
void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    // Never reached: the pages' data is given below; no session is set.
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  /// From a folded phone to an iPad on its side, as iPhone and as Android,
  /// light and dark, with the usual text and the largest the app follows.
  Future<void> show(WidgetTester tester, Widget page, Override override) async {
    addTearDown(tester.view.reset);
    for (final (size, text) in const [
      (Size(280, 653), 1.35),
      (Size(320, 568), 1.0),
      (Size(320, 568), 1.35),
      (Size(360, 740), 1.0),
      (Size(430, 932), 1.35),
      (Size(844, 390), 1.0),
      (Size(1024, 1366), 1.0),
      (Size(1366, 1024), 1.35),
    ]) {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
        for (final palette in [Palette.light, Palette.darkPalette]) {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [override],
              child: MaterialApp(
                theme: buildTheme(palette).copyWith(platform: platform),
                locale: const Locale('ar'),
                supportedLocales: const [Locale('ar')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
                  child: child!,
                ),
                home: Readable(child: page),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull, reason: '$size $text $platform ${palette.brightness}');
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -2500));
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull, reason: '$size $text $platform ${palette.brightness} (scrolled)');
        }
      }
    }
    // Back to a phone for the checks after.
    tester.view.physicalSize = const Size(360, 740) * 3;
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('the venue page', (tester) async {
    final page = VenuePage(
      venue: Venue({
        'id': 'v1',
        'name': 'ملعب النخيل الرياضي الكبير في الكرادة الشرقية',
        'description': 'ساحات خماسية وسداسية مع إنارة ليلية.',
        'booking_mode': 'platform',
        'verification_status': 'verified',
        'deposit_instructions': 'زين كاش',
        'auto_confirm_bookings': true,
        'cancellation_deadline_hours': 6,
        'cancellation_policy': 'يُرجى الإبلاغ مبكراً.',
        'latitude': 33.3,
        'longitude': 44.4,
        'facilities': ['parking', 'showers', 'cafeteria', 'prayer_room', 'unknown_thing'],
        'address': 'شارع أبي نؤاس',
        'area': {'name_ar': 'الكرادة'},
        'city': {'name_ar': 'بغداد', 'currency': 'IQD'},
        'fields': [
          {
            'id': 'f1',
            'name': 'الساحة الكبيرة',
            'price_per_hour': 45000,
            'is_active': true,
            'surface': 'artificial_turf',
            'formats': ['5v5', '6v6'],
            'is_covered': true,
            'has_lights': true,
            'rules': [
              {
                'weekdays': [4, 5, 6],
                'start_time': '18:00',
                'end_time': '23:59',
                'price_per_hour': 55000,
              },
            ],
          },
          {'id': 'f2', 'name': 'الصغيرة', 'price_per_hour': 30000, 'is_active': true, 'surface': 'other', 'formats': [], 'rules': []},
        ],
        'hours': [
          for (var d = 0; d < 7; d++) {'weekday': d, 'opens': '08:00:00', 'closes': '01:00:00'},
        ],
        'images': [],
      }),
      matches: const [],
      faces: const {},
      reviews: [(id: 'r1', stars: 4, comment: 'ملعب ممتاز والإنارة قوية.', createdAt: '2026-11-20T18:00:00Z')],
      ratingCount: 1,
      ratingAverage: 4,
      staff: true,
      depositAmount: 5000,
      depositHoldMinutes: 60,
    );
    await show(tester, const VenueScreen(id: 'v1'), venuePageProvider('v1').overrideWith((ref) async => page));
    expect(find.text(st('venuePage.book')), findsOneWidget);
  });

  testWidgets('the match page, as the organizer with a result', (tester) async {
    final start = DateTime.now().toUtc().subtract(const Duration(days: 1));
    final m = MatchDetail({
      'id': 'm1',
      'title': 'مباراة الجمعة الكبيرة بين أصدقاء الحي القديم',
      'description': 'نلعب بروح رياضية.',
      'rules': 'لا عرقلة.',
      'status': 'completed',
      'starts_at': start.toIso8601String(),
      'ends_at': start.add(const Duration(minutes: 90)).toIso8601String(),
      'format': '6v6',
      'match_type': 'team_vs_team',
      'join_policy': 'approval',
      'total_players': 12,
      'reserved_spots': 0,
      'confirmed_count': 2,
      'price_per_player': 3000,
      'total_cost': 36000,
      'paying_players': 12,
      'positions_needed': {'goalkeeper': 1, 'forward': 2},
      'organizer_id': 'org',
      'leave_deadline_hours': 3,
      'booking_status': 'confirmed',
      'venue': {'id': 'v1', 'name': 'ملعب النخيل', 'latitude': 33.3, 'longitude': 44.4},
      'city': {'name_ar': 'بغداد'},
      'area': {'name_ar': 'الكرادة'},
      'organizer': {'id': 'org', 'display_name': 'علي حسين'},
      'home_team': {'id': 't1', 'name': 'نسور الكرادة'},
      'away_team': {'id': 't2', 'name': 'أسود المنصور'},
      'result': {'home_score': 3, 'away_score': 2, 'status': 'reported', 'reported_side': 'away'},
    });
    RosterRow row(String id, String status) => RosterRow({
      'id': 'p$id',
      'user_id': id,
      'status': status,
      'position': 'forward',
      'team_side': 'home',
      'profile': {'id': id, 'display_name': 'لاعب $id'},
    });
    final page = MatchPage(
      match: m,
      isOrganizer: true,
      mySide: 'home',
      roster: [row('a', 'confirmed'), row('b', 'confirmed'), row('c', 'pending')],
      waitlist: const [],
      invitations: const [],
      events: const [MatchEvent(userId: 'a', type: 'goal', name: 'لاعب a')],
      myParticipant: null,
      waitlistPosition: null,
      invitationId: null,
      conversationId: 'conv',
    );
    await show(tester, const MatchScreen(id: 'm1'), matchPageProvider('m1').overrideWith((ref) async => page));
    // Over: its result comes before everything else on the page.
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await tester.pump(const Duration(seconds: 1));
    final board = find.byType(ScoreFigure, skipOffstage: false);
    expect(board, findsNWidgets(2));
    // The first team's goals (3) on the right, as its name is.
    expect(tester.widget<ScoreFigure>(board.first).goals, 3);
    expect(tester.getCenter(board.first).dx, greaterThan(tester.getCenter(board.last).dx));
    expect(tester.getTopLeft(board.first).dy, lessThan(tester.getTopLeft(find.textContaining('نلعب بروح رياضية', skipOffstage: false)).dy));
  });

  testWidgets('the match page, as a stranger who can join: the bar stays at the bottom', (tester) async {
    final start = DateTime.now().toUtc().add(const Duration(days: 2));
    final m = MatchDetail({
      'id': 'm2',
      'title': 'مباراة السبت',
      'status': 'open',
      'starts_at': start.toIso8601String(),
      'ends_at': start.add(const Duration(minutes: 60)).toIso8601String(),
      'format': '5v5',
      'match_type': 'open',
      'join_policy': 'open',
      'total_players': 10,
      'reserved_spots': 0,
      'confirmed_count': 3,
      'price_per_player': 2500,
      'organizer_id': 'org',
      'leave_deadline_hours': 3,
    });
    final page = MatchPage(
      match: m,
      isOrganizer: false,
      mySide: null,
      roster: const [],
      waitlist: const [],
      invitations: const [],
      events: const [],
      myParticipant: null,
      waitlistPosition: null,
      invitationId: null,
      conversationId: null,
    );
    await show(tester, const MatchScreen(id: 'm2'), matchPageProvider('m2').overrideWith((ref) async => page));
    final bar = tester.getRect(find.text(st('matchDetail.join')));
    expect(bar.top, greaterThan(500)); // The old bug put it mid-screen (the bar filled the page).
  });
}
