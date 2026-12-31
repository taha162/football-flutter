import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/format.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/match_detail.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/features/match/match_form.dart';
import 'package:al_malab/features/match/my_matches.dart';
import 'package:al_malab/features/venues/booking.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

MatchCard _card(String id, String status, DateTime start) => MatchCard.fromJson({
  'id': id,
  'title': id,
  'status': status,
  'starts_at': start.toIso8601String(),
  'ends_at': start.add(const Duration(hours: 1)).toIso8601String(),
  'format': '5v5',
  'total_players': 10,
});

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    // Never reached: no session is set, and the form's lists fail quietly.
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  group('the match form', () {
    test('values become create_match/update_match arguments', () {
      final v = MatchValues(cityId: 'c', day: '2026-12-10')
        ..title = '  مباراة الجمعة '
        ..description = '   '
        ..time = '21:30'
        ..duration = 90
        ..positionsNeeded = {'goalkeeper': 1, 'forward': 0}
        ..totalCost = '36,000'
        ..payingPlayers = ''
        ..matchType = 'private'
        ..visibility = 'public'
        ..externalBooking = true;
      final a = matchArgs(v);
      expect(a['p_title'], 'مباراة الجمعة');
      expect(a.containsKey('p_description'), isFalse);
      expect(a['p_start_local'], '2026-12-10 21:30');
      expect(a['p_duration_minutes'], 90);
      expect(a['p_positions_needed'], {'goalkeeper': 1});
      expect(a['p_total_cost'], 36000);
      expect(a.containsKey('p_paying_players'), isFalse);
      // A private match is never public; a booking outside the app only without a venue.
      expect(a['p_visibility'], 'private');
      expect(a['p_external_booking'], isTrue);
      v.venueId = 'v';
      expect(matchArgs(v)['p_external_booking'], isFalse);
    });

    test('valid: a title, a city, two players, a team when a team needs players', () {
      final v = MatchValues(cityId: 'c', day: '2026-12-10')..title = 'ab';
      expect(v.valid, isFalse);
      v.title = 'abc';
      expect(v.valid, isTrue);
      v.matchType = 'team_needs_players';
      expect(v.valid, isFalse);
      v.teamId = 't';
      expect(v.valid, isTrue);
      v.totalPlayers = 1;
      expect(v.valid, isFalse);
    });

    test('the share each player pays, as typed', () {
      final v = MatchValues(cityId: 'c', day: '2026-12-10');
      expect(costPreview(v), st('matchForm.sharePreviewNone'));
      v.totalCost = '25000';
      expect(costPreview(v), st('matchForm.sharePreview', {'players': 10, 'amount': formatPrice(2500)}));
      v.payingPlayers = '3';
      expect(costPreview(v), st('matchForm.sharePreview', {'players': 3, 'amount': formatPrice(8334)}));
      v.pricePerPlayer = '4000';
      expect(costPreview(v), st('matchForm.sharePreviewOverride', {'amount': formatPrice(4000)}));
    });

    test('a match being changed opens with its own values, in Baghdad time', () {
      final m = MatchDetail({
        'id': 'm',
        'title': 'الخميس',
        'status': 'open',
        'starts_at': '2026-12-10T17:30:00Z',
        'ends_at': '2026-12-10T19:00:00Z',
        'format': '6v6',
        'match_type': 'open',
        'total_players': 12,
        'reserved_spots': 2,
        'join_policy': 'approval',
        'leave_deadline_hours': 12,
        'visibility': 'private',
        'total_cost': 30000,
        'price_per_player': 2500,
        'cost_is_estimate': false,
        'payment_collector': 'venue',
        'city': {'id': 'c1'},
        'field': {'id': 'f1'},
        'venue_id': 'v1',
      });
      final v = MatchValues.of(m);
      expect((v.day, v.time, v.duration), ('2026-12-10', '20:30', 90));
      expect((v.cityId, v.venueId, v.fieldId), ('c1', 'v1', 'f1'));
      expect((v.totalPlayers, v.reservedSpots, v.joinPolicy, v.visibility, v.leaveDeadline), (12, 2, 'approval', 'private', 12));
      // With a total cost the per-player price is worked out, not typed.
      expect((v.totalCost, v.pricePerPlayer, v.collector, v.costIsEstimate), ('30000', '', 'venue', false));
    });

    test('days and times as the form shows them', () {
      final days = comingDays(3, now: DateTime.utc(2026, 12, 5, 22));
      // 22:00 UTC is already the 6th in Baghdad.
      expect(days.first.date, '2026-12-06');
      expect(days.first.label, startsWith('اليوم'));
      expect(days[1].label, startsWith('غداً'));
      expect(clock('06:00'), '6:00\u00A0ص');
      expect(clock('23:30'), '11:30\u00A0م');
      expect(baghdadParts('2026-12-31T21:15:00Z'), (day: '2027-01-01', time: '00:15'));
    });
  });

  test('my matches: past ones are over, finished or called off; upcoming soonest first', () {
    final now = DateTime.utc(2026, 12, 5, 12);
    final all = [
      (match: _card('later', 'open', now.add(const Duration(days: 3))), role: 'participant'),
      (match: _card('soon', 'open', now.add(const Duration(hours: 2))), role: 'organizer'),
      (match: _card('done', 'completed', now.add(const Duration(days: 1))), role: 'participant'),
      (match: _card('over', 'open', now.subtract(const Duration(days: 2))), role: 'waitlisted'),
      (match: _card('off', 'cancelled', now.subtract(const Duration(days: 1))), role: 'organizer'),
    ];
    expect(sortMine(all, past: false, now: now).map((x) => x.match.id), ['soon', 'later']);
    expect(sortMine(all, past: true, now: now).map((x) => x.match.id), ['done', 'off', 'over']);
  });

  test('booking: why a time is taken, how long', () {
    expect(Quote({'available': false, 'conflict': 'gap', 'gap_minutes': 30}).conflictText, st('booking.conflict.gap', {'minutes': 30}));
    expect(Quote({'available': false, 'conflict': 'held'}).conflictText, st('booking.conflict.heldReported'));
    expect(Quote({'available': false}).conflictText, st('booking.conflict.booked'));
    expect(durationLabel(60), 'ساعة');
    expect(durationLabel(90), '90 دقيقة');
  });

  testWidgets('the new-match form, every part open, fits a small phone and an iPad', (tester) async {
    addTearDown(tester.view.reset);
    for (final size in const [Size(360, 740), Size(1024, 1366)]) {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildTheme(Palette.light).copyWith(platform: platform),
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: const Readable(child: NewMatchScreen()),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        for (final part in [st('matchForm.players'), st('matchForm.cost'), st('matchForm.rules')]) {
          for (var i = 0; i < 40 && find.text(part).hitTestable().evaluate().isEmpty; i++) {
            await tester.drag(find.byType(ListView).first, const Offset(0, -300), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 200));
          }
          await tester.tap(find.text(part));
          await tester.pump(const Duration(milliseconds: 400));
        }
        for (var i = 0; i < 40 && find.text(st('matchForm.publish')).evaluate().isEmpty; i++) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -600), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 200));
        }
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: '$size $platform');
        expect(find.text(st('matchForm.publish')), findsOneWidget);
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
