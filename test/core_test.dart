import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/format.dart';
import 'package:al_malab/core/home_widget_sync.dart';
import 'package:al_malab/core/links.dart' show screenFor;
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/data/models.dart';
import 'package:al_malab/features/auth/sign_in_screen.dart' show detectMethod;
import 'package:al_malab/features/home/home_screen.dart' show greeting;
import 'package:al_malab/features/messages/messages_screen.dart' show conversationPreview, conversationTitle;
import 'package:al_malab/ui/scoreboard.dart' show countdownUnits;
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
  });

  group('Arabic plurals (CLDR)', () {
    test('the six forms', () {
      expect([0, 1, 2, 3, 10, 11, 99, 100, 101, 102, 103, 111, 1.5].map(arabicPlural).toList(), [
        'zero',
        'one',
        'two',
        'few',
        'few',
        'many',
        'many',
        'other',
        'other',
        'other',
        'few',
        'many',
        'other',
      ]);
    });
  });

  group('site texts (ICU)', () {
    test('plural with # and every form', () {
      expect(st('match.slotsLeft', {'count': 0}), 'لا أماكن');
      expect(st('match.slotsLeft', {'count': 1}), 'مكان واحد متبقٍ');
      expect(st('match.slotsLeft', {'count': 2}), 'مكانان متبقيان');
      expect(st('match.slotsLeft', {'count': 5}), '5 أماكن متبقية');
      expect(st('match.slotsLeft', {'count': 12}), '12 مكاناً متبقياً');
      expect(st('match.slotsLeft', {'count': 100}), '100 مكان متبقٍ');
    });

    test('arguments, select, exact cases, tags', () {
      expect(formatMessage('مرحباً {name}', {'name': 'علي'}), 'مرحباً علي');
      expect(formatMessage('{x, select, a {ألف} other {غير}}', {'x': 'a'}), 'ألف');
      expect(formatMessage('{x, select, a {ألف} other {غير}}', {'x': 'z'}), 'غير');
      expect(formatMessage('{n, plural, =0 {لا شيء} other {# شيء}}', {'n': 0}), 'لا شيء');
      expect(formatMessage('<b>{n}</b> لاعب', {'n': 3}), '3 لاعب');
    });

    test('a missing text shows its path, not a blank', () {
      expect(st('no.such.text'), 'no.such.text');
      expect(hasText('messages.title'), isTrue);
    });
  });

  group('Baghdad time', () {
    test('time of day, with ص and م', () {
      expect(formatTime('2026-12-04T06:05:00Z'), '9:05\u00A0ص');
      expect(formatTime('2026-12-04T09:00:00Z'), '12:00\u00A0م');
      expect(formatTime('2026-12-04T21:30:00Z'), '12:30\u00A0ص');
    });

    test('today, tomorrow, and named days', () {
      final now = DateTime.utc(2026, 12, 4, 10);
      expect(formatDay('2026-12-04T18:00:00Z', now: now), 'اليوم');
      expect(formatDay('2026-12-05T18:00:00Z', now: now), 'غداً');
      expect(formatDay('2026-12-03T18:00:00Z', now: now), 'أمس');
      // 7 December 2026 is a Monday.
      expect(formatDay('2026-12-07T18:00:00Z', now: now), 'الاثنين 07/12/2026');
      // 22:00 UTC is already the next day in Baghdad.
      expect(formatDay('2026-12-04T22:00:00Z', now: now), 'غداً');
    });

    test('prices', () {
      expect(formatPrice(0), 'مجاناً');
      expect(formatPrice(25000), '25,000\u00A0د.ع');
      expect(formatPrice(1500000, 'USD'), '1,500,000\u00A0USD');
      expect(formatLabel('5v5'), '5 × 5');
    });

    test('greeting by Baghdad hour', () {
      expect(greeting(DateTime.utc(2026, 12, 4, 5)), 'صباح الخير'); // 08:00
      expect(greeting(DateTime.utc(2026, 12, 4, 16)), 'مساء الخير'); // 19:00
    });
  });

  group('sign-in field', () {
    test('phone or e-mail from the text itself', () {
      expect(detectMethod(''), 'phone');
      expect(detectMethod('07701234567'), 'phone');
      expect(detectMethod('+964 770 123 4567'), 'phone');
      expect(detectMethod('٠٧٧٠١٢٣٤٥٦٧'), 'phone');
      expect(detectMethod('ali@example.com'), 'email');
      expect(detectMethod('ali'), 'email');
      expect(detectMethod('  me@x.iq '), 'email');
    });
  });

  group('scoreboard countdown', () {
    test('days, then the last day in seconds', () {
      expect(countdownUnits(const Duration(days: 3, hours: 4, minutes: 5)).map((u) => '${u.v} ${u.l}').toList(), ['3 أيام', '4 ساعة', '5 دقيقة']);
      expect(countdownUnits(const Duration(days: 2)).first.l, 'يومان');
      expect(countdownUnits(const Duration(days: 12)).first.l, 'يوماً');
      expect(countdownUnits(const Duration(hours: 1, minutes: 2, seconds: 3)).map((u) => u.v).toList(), [1, 2, 3]);
    });
  });

  group('models', () {
    test('a match card from the database row', () {
      final m = MatchCard.fromJson({
        'id': 'm1',
        'title': 'مباراة الجمعة',
        'status': 'open',
        'starts_at': '2026-12-05T15:00:00Z',
        'format': '5v5',
        'total_players': 10,
        'reserved_spots': 2,
        'confirmed_count': 5,
        'price_per_player': '5000',
        'venue': {'id': 'v1', 'name': 'ملعب الشعب'},
        'area': {'name_ar': 'الكرادة'},
      });
      expect(m.seats, 8);
      expect(m.openSpots, 3);
      expect(m.place, 'ملعب الشعب، الكرادة');
      expect(m.pricePerPlayer, 5000);
    });

    test('a venue card: the lowest active price', () {
      final v = VenueCard.fromJson({
        'id': 'v',
        'name': 'ملعب',
        'verification_status': 'verified',
        'fields': [
          {'price_per_hour': 40000, 'is_active': true},
          {'price_per_hour': 20000, 'is_active': false},
          {'price_per_hour': 30000, 'is_active': true},
        ],
      });
      expect(v.minPrice, 30000);
      expect(v.verified, isTrue);
    });

    test('conversation preview and title', () {
      Conversation row(Map<String, dynamic> extra) => Conversation.fromJson({'conversation_id': 'c', 'kind': 'direct', ...extra});
      expect(conversationPreview(row({'last_kind': 'voice'})), '🎤 رسالة صوتية');
      expect(conversationPreview(row({'last_message': ''})), '📷 صورة');
      expect(conversationPreview(row({'last_message': '[deleted]'})), 'رسالة محذوفة');
      expect(conversationPreview(row({'last_message': 'أهلاً'})), 'أهلاً');
      expect(conversationPreview(row({})), 'لا رسائل بعد.');
      expect(conversationTitle(row({'nickname': 'أبو علي', 'title': 'x'}), null), 'أبو علي');
      expect(conversationTitle(row({}), const Face(id: 'u', name: 'سارة')), 'سارة');
      expect(conversationTitle(Conversation.fromJson({'conversation_id': 'c', 'kind': 'team'}), null), 'فريق');
    });

    test('a chat picture keeps its small copy and the whole picture apart', () {
      final m = ChatMessage.fromJson({'id': 7, 'sender_id': 'u', 'body': '', 'created_at': '2026-12-04T10:00:00Z', 'image_path': 'c/1.jpg'});
      final signed = m.withUrls(thumb: 'thumb-url', full: 'full-url');
      expect(signed.imageUrl, 'thumb-url');
      expect(signed.fullUrl, 'full-url');
      expect(m.withUrls(full: 'full-url').imageUrl, 'full-url');
    });
  });

  group('home-screen widget', () {
    test('the next match as the widget shows it: a plain date in Baghdad time, never "today"', () {
      final m = MatchCard.fromJson({
        'id': '7c9e6679-7425-40de-944b-e07fc1f90ae7',
        'title': 'مباراة الخميس',
        'status': 'open',
        'starts_at': '2026-12-10T17:00:00Z',
        'ends_at': '2026-12-10T19:00:00Z',
        'format': '5v5',
        'total_players': 10,
        'reserved_spots': 2,
        'confirmed_count': 5,
        'price_per_player': 5000,
        'venue': {'name': 'ملعب الشعب'},
      });
      final e = widgetEntries(m);
      expect(e['match_id'], m.id);
      expect(e['match_title'], 'مباراة الخميس');
      expect(e['match_date'], 'الخميس 10/12/2026');
      expect(e['match_time'], '8:00 م');
      expect(e['match_place'], 'ملعب الشعب');
      expect(e['match_players'], '7/10');
      expect(e['match_starts'], '${DateTime.utc(2026, 12, 10, 17).millisecondsSinceEpoch}');
      expect(e['match_ends'], '${DateTime.utc(2026, 12, 10, 19).millisecondsSinceEpoch}');
    });

    test('no match clears every field', () {
      expect(widgetEntries(null).values, everyElement(isNull));
      expect(widgetEntries(null).keys, containsAll(['match_id', 'match_title', 'match_starts', 'match_ends']));
    });

    test('a tap opens only a match, whatever the link carries', () {
      expect(widgetRoute(Uri.parse('almalab://match?id=7c9e6679-7425-40de-944b-e07fc1f90ae7&homeWidget')), '/match/7c9e6679-7425-40de-944b-e07fc1f90ae7');
      expect(widgetRoute(Uri.parse('almalab://home?homeWidget')), '/');
      expect(widgetRoute(Uri.parse('almalab://match?id=../admin&homeWidget')), '/');
      // A link shared from the app and opened on the site: only the app's own screens.
      expect(
        widgetRoute(Uri.parse('almalab://open?to=%2Fvenues%2F7c9e6679-7425-40de-944b-e07fc1f90ae7&homeWidget')),
        '/venue/7c9e6679-7425-40de-944b-e07fc1f90ae7',
      );
      expect(
        widgetRoute(Uri.parse('almalab://open?to=%2Fmatches%2F7c9e6679-7425-40de-944b-e07fc1f90ae7&homeWidget')),
        '/match/7c9e6679-7425-40de-944b-e07fc1f90ae7',
      );
      expect(
        widgetRoute(Uri.parse('almalab://open?to=%2Ftournaments%2F7c9e6679-7425-40de-944b-e07fc1f90ae7&homeWidget')),
        '/tournament/7c9e6679-7425-40de-944b-e07fc1f90ae7',
      );
      expect(widgetRoute(Uri.parse('almalab://open?to=https%3A%2F%2Fevil.example&homeWidget')), '/');
      // A match's invite link keeps its code into the match's page; nothing else of the query.
      expect(
        screenFor('/ar/matches/7c9e6679-7425-40de-944b-e07fc1f90ae7?invite=0123456789abcdef0123456789abcdef'),
        '/match/7c9e6679-7425-40de-944b-e07fc1f90ae7?invite=0123456789abcdef0123456789abcdef',
      );
      expect(screenFor('/matches/7c9e6679-7425-40de-944b-e07fc1f90ae7?invite=bad'), '/match/7c9e6679-7425-40de-944b-e07fc1f90ae7');
      expect(screenFor('/venues/7c9e6679-7425-40de-944b-e07fc1f90ae7?invite=0123456789abcdef0123456789abcdef'), '/venue/7c9e6679-7425-40de-944b-e07fc1f90ae7');
      expect(widgetRoute(Uri.parse('almalab://admin?id=7c9e6679-7425-40de-944b-e07fc1f90ae7')), '/');
      expect(widgetRoute(null), isNull);
    });
  });
}
