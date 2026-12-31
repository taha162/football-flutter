import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/match_detail.dart';
import 'package:al_malab/data/venues.dart';
import 'package:al_malab/features/match/match_screen.dart';
import 'package:al_malab/features/venues/venue_screen.dart';
import 'package:al_malab/ui/bits.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _now = DateTime.utc(2026, 12, 4, 12);

MatchDetail _match({
  String status = 'open',
  int total = 10,
  int confirmed = 4,
  String policy = 'open',
  Duration until = const Duration(days: 1),
  Map<String, dynamic> extra = const {},
}) => MatchDetail({
  'id': 'm1',
  'title': 'مباراة',
  'status': status,
  'starts_at': _now.add(until).toIso8601String(),
  'ends_at': _now.add(until + const Duration(minutes: 90)).toIso8601String(),
  'total_players': total,
  'reserved_spots': 1,
  'confirmed_count': confirmed,
  'join_policy': policy,
  'match_type': 'pickup',
  'organizer_id': 'org',
  'leave_deadline_hours': 3,
  ...extra,
});

MatchPage _page(
  MatchDetail m, {
  bool organizer = false,
  ({String id, String status, String? position})? mine,
  int? waitlist,
  String? invitation,
  String? chat,
  List<RosterRow> roster = const [],
}) => MatchPage(
  match: m,
  isOrganizer: organizer,
  mySide: null,
  roster: roster,
  waitlist: const [],
  invitations: const [],
  events: const [],
  myParticipant: mine,
  waitlistPosition: waitlist,
  invitationId: invitation,
  conversationId: chat,
);

String? _kind(MainAction? a) => switch (a) {
  ActionButton(:final kind) => kind,
  ActionNote() => 'note',
  null => null,
};

void main() {
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  group('match detail', () {
    test('open places leave out the reserved ones and never go below zero', () {
      expect(_match().openSlots, 5);
      expect(_match(confirmed: 12).openSlots, 0);
    });

    test('duration, leave deadline, start', () {
      final m = _match();
      expect(m.minutes, 90);
      expect(m.leaveDeadline, DateTime.parse(m.startsAt).subtract(const Duration(hours: 3)));
      expect(m.started(_now), isFalse);
      expect(_match(until: const Duration(minutes: -1)).started(_now), isTrue);
    });

    test('the result comes as a row or a list of one', () {
      final r = {'home_score': 3, 'away_score': '2', 'status': 'confirmed'};
      expect(_match(extra: {'result': r}).result?.home, 3);
      expect(
        _match(
          extra: {
            'result': [r],
          },
        ).result?.away,
        2,
      );
      expect(_match(extra: {'result': <Object>[]}).result, isNull);
    });

    test('directions need both coordinates of the venue', () {
      expect(
        _match(
          extra: {
            'venue': {'latitude': 33.3, 'longitude': '44.4'},
          },
        ).point,
        (lat: 33.3, lng: 44.4),
      );
      expect(
        _match(
          extra: {
            'venue': {'latitude': 33.3},
          },
        ).point,
        isNull,
      );
    });

    test('scorers: goals counted per player, the most first', () {
      final list = scorers(const [
        MatchEvent(userId: 'a', type: 'goal', name: 'علي'),
        MatchEvent(userId: 'b', type: 'goal', name: 'حسن'),
        MatchEvent(userId: 'b', type: 'goal', name: 'حسن'),
        MatchEvent(userId: 'a', type: 'yellow_card', name: 'علي'),
      ]);
      expect(list.map((s) => (s.name, s.goals)).toList(), [('حسن', 2), ('علي', 1)]);
    });
  });

  group('the main action at the bottom', () {
    String? of(MatchPage p, {bool onboarded = true}) => _kind(mainActionFor(p, me: 'me', onboarded: onboarded, now: _now));

    test('a stranger joins, asks, or joins the waiting list', () {
      expect(of(_page(_match())), 'join');
      expect(
        (mainActionFor(
          _page(_match(policy: 'approval')),
          me: 'me',
          onboarded: true,
          now: _now,
        ) as ActionButton).label,
        st('matchDetail.requestToJoin'),
      );
      expect((mainActionFor(_page(_match(confirmed: 9)), me: 'me', onboarded: true, now: _now) as ActionButton).label, st('matchDetail.joinWaitlist'));
    });

    test('the member’s own place comes first', () {
      expect(of(_page(_match(), mine: (id: 'p', status: 'confirmed', position: null), chat: 'c')), 'chat');
      expect(of(_page(_match(), mine: (id: 'p', status: 'confirmed', position: null))), isNull);
      expect(of(_page(_match(), mine: (id: 'p', status: 'pending', position: null))), 'withdraw');
      expect(of(_page(_match(), waitlist: 2)), 'leaveWaitlist');
      expect(of(_page(_match(policy: 'invite_only'), invitation: 'i')), 'accept');
    });

    test('closed matches, invitations only, an unfinished profile', () {
      expect(of(_page(_match(status: 'completed'))), 'note');
      expect(of(_page(_match(until: const Duration(hours: -1)))), 'note');
      expect(of(_page(_match(status: 'cancelled'))), isNull);
      expect(of(_page(_match(policy: 'invite_only'))), 'note');
      expect(of(_page(_match()), onboarded: false), 'onboarding');
    });
  });

  group('venues', () {
    Map<String, dynamic> venueRow({
      String mode = 'platform',
      String verification = 'verified',
      String? instructions = 'حوالة',
      Map<String, dynamic> extra = const {},
    }) => {
      'id': 'v1',
      'name': 'ملعب النخيل',
      'booking_mode': mode,
      'verification_status': verification,
      'deposit_instructions': instructions,
      'cover_image_path': 'v1/cover.webp',
      'address': 'شارع فلسطين',
      'area': {'name_ar': 'الكرادة'},
      'city': {'name_ar': 'بغداد', 'currency': 'IQD'},
      'fields': [
        {
          'id': 'f1',
          'name': 'أ',
          'price_per_hour': 40000,
          'is_active': true,
          'formats': ['5v5'],
          'rules': [],
        },
        {'id': 'f2', 'name': 'ب', 'price_per_hour': '30000', 'is_active': true, 'formats': [], 'rules': []},
        {'id': 'f3', 'name': 'ج', 'price_per_hour': 10000, 'is_active': false, 'formats': [], 'rules': []},
      ],
      'hours': [
        {'weekday': 5, 'opens': '16:00:00', 'closes': '23:00:00'},
        {'weekday': 0, 'opens': '08:00:00', 'closes': '00:00:00'},
      ],
      'images': [
        {'id': 'i1', 'path': 'v1/a.webp'},
      ],
      ...extra,
    };

    VenuePage page(Map<String, dynamic> row, {num deposit = 5000}) => VenuePage(
      venue: Venue(row),
      matches: const [],
      faces: const {},
      reviews: const [],
      ratingCount: 0,
      ratingAverage: null,
      staff: false,
      depositAmount: deposit,
      depositHoldMinutes: 60,
    );

    test('lowest price of the open courts, photos, place, hours in order', () {
      final v = Venue(venueRow());
      expect(v.activeFields.length, 2);
      expect(v.minPrice, 30000);
      expect(v.photos, ['v1/cover.webp', 'v1/a.webp']);
      expect(v.place, 'شارع فلسطين، الكرادة، بغداد');
      expect(v.hours.map((h) => h.weekday), [0, 5]);
    });

    test('bookable: in the app, verified, and a way to pay the deposit', () {
      expect(page(venueRow()).bookable, isTrue);
      expect(page(venueRow(mode: 'contact')).bookable, isFalse);
      expect(page(venueRow(verification: 'pending')).bookable, isFalse);
      expect(page(venueRow(instructions: '  ')).bookable, isFalse);
      expect(page(venueRow(instructions: null), deposit: 0).bookable, isTrue);
    });

    test('clock times, rules, the rating, today in Baghdad', () {
      expect(clockTime('16:30:00'), '4:30\u00A0م');
      expect(clockTime('00:00'), '12:00\u00A0ص');
      expect(clockTime('12:05'), '12:05\u00A0م');
      expect(
        ruleLine(
          PricingRule({
            'weekdays': [4, 5],
            'start_time': '18:00',
            'end_time': '23:00',
            'price_per_hour': 35000,
          }),
          'IQD',
        ),
        'خميس، جمعة 6:00\u00A0م–11:00\u00A0م: 35,000\u00A0د.ع',
      );
      expect(ratingLabel(4.25, 8), '★ 4.3 (8)');
      expect(ratingLabel(4, 3), '★ 4 (3)');
      // 22:30 UTC on a Saturday is already Sunday in Baghdad.
      expect(baghdadWeekday(DateTime.utc(2026, 12, 5, 22, 30)), 0);
      expect(baghdadWeekday(DateTime.utc(2026, 12, 5, 10)), 6);
    });
  });

  testWidgets('a section, a tag and a small button render in both themes', (tester) async {
    for (final palette in [Palette.light, Palette.darkPalette]) {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(palette),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Section(
                title: 'الساحات والأسعار',
                children: [
                  const Tag('عشب صناعي'),
                  SmallButton(icon: Icons.check, label: 'قبول', onTap: () => taps++),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('الساحات والأسعار'), findsOneWidget);
      await tester.tap(find.text('قبول'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    }
  });
}
