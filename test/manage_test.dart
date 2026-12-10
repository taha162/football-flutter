import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/links.dart';
import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/data/venue_manage.dart';
import 'package:al_malab/features/manage/manage_venues.dart';
import 'package:al_malab/features/manage/venue_dashboard.dart';
import 'package:al_malab/ui/form.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _booking(Map<String, dynamic> over) => {
  'id': 'b1',
  'field_id': 'f1',
  'kind': 'customer',
  'status': 'requested',
  'starts_at': '2026-12-10T17:00:00Z',
  'ends_at': '2026-12-10T18:00:00Z',
  'expires_at': '2026-12-10T12:00:00Z',
  'price_total': 30000,
  'currency': 'IQD',
  'deposit_amount': 5000,
  'deposit_status': null,
  'field': {'name': 'ساحة 1'},
  'requester': {'display_name': 'علي حسين'},
  ...over,
};

Widget _app(Widget child, {TargetPlatform platform = TargetPlatform.android, bool dark = false}) => ProviderScope(
  child: MaterialApp(
    theme: buildTheme(dark ? Palette.darkPalette : Palette.light).copyWith(platform: platform),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: child,
  ),
);

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  test('the venue screens open from the profile and from notifications', () {
    const id = '7c9e6679-7425-40de-944b-e07fc1f90ae7';
    expect(screenBuilt('/manage'), isTrue);
    expect(screenBuilt('/manage/venue-new'), isTrue);
    expect(screenBuilt('/manage/venue/$id'), isTrue);
    expect(screenFor(notificationHref('booking_requested', {'venue_id': id})), '/manage/venue/$id');
  });

  test('staff see the bookings only; owners and managers everything; others nothing', () {
    expect(tabsFor('owner'), dashboardTabs);
    expect(tabsFor('manager'), dashboardTabs);
    expect(tabsFor('staff'), ['bookings']);
    expect(tabsFor(null), isEmpty);
    expect(tabsFor(null, moderating: true), ['bookings']);
  });

  test("a day's bookings are counted on Baghdad's clock", () {
    expect(onBaghdadDay('2026-12-10T20:59:00Z', '2026-12-10'), isTrue);
    expect(onBaghdadDay('2026-12-10T21:00:00Z', '2026-12-10'), isFalse);
    expect(onBaghdadDay('2026-12-10T21:00:00Z', '2026-12-11'), isTrue);
  });

  test('the 30-day report, as the site counts it', () {
    final r = summarizeBookings([
      {'status': 'confirmed', 'kind': 'customer', 'price_total': 30000, 'starts_at': '2026-11-01T17:00:00Z', 'ends_at': '2026-11-01T18:30:00Z'},
      {'status': 'completed', 'kind': 'manual', 'price_total': 20000, 'starts_at': '2026-11-02T17:00:00Z', 'ends_at': '2026-11-02T18:00:00Z'},
      {'status': 'no_show', 'kind': 'customer', 'price_total': 25000, 'starts_at': '2026-11-03T17:00:00Z', 'ends_at': '2026-11-03T18:00:00Z'},
      {'status': 'confirmed', 'kind': 'block', 'price_total': 0, 'starts_at': '2026-11-04T17:00:00Z', 'ends_at': '2026-11-04T20:00:00Z'},
      {'status': 'rejected', 'kind': 'customer', 'price_total': 30000, 'starts_at': '2026-11-05T17:00:00Z', 'ends_at': '2026-11-05T18:00:00Z'},
      {'status': 'expired', 'kind': 'customer', 'price_total': 30000, 'starts_at': '2026-11-06T17:00:00Z', 'ends_at': '2026-11-06T18:00:00Z'},
      {'status': 'cancelled', 'kind': 'customer', 'price_total': 30000, 'starts_at': '2026-11-07T17:00:00Z', 'ends_at': '2026-11-07T18:00:00Z'},
    ]);
    expect(r.requests, 5);
    expect(r.confirmed, 3);
    expect(r.rejected, 2);
    expect(r.cancelled, 1);
    expect(r.hours, 3.5);
    expect(r.noShowRate, 33);
    expect(r.value, 50000);
  });

  testWidgets('a request is answered, a deposit hold is confirmed or released', (tester) async {
    final calls = <String>[];
    Future<bool> act(Future<void> Function() run, String success) async {
      calls.add(success);
      return true;
    }

    final now = DateTime.utc(2026, 12, 10, 9);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ListView(
            children: [
              StaffRow(booking: StaffBooking(_booking({})), act: act, now: now),
              StaffRow(booking: StaffBooking(_booking({'id': 'b2', 'deposit_status': 'reported', 'deposit_reference': 'ZC-77'})), act: act, now: now),
              StaffRow(
                booking: StaffBooking(_booking({'id': 'b3', 'status': 'confirmed', 'starts_at': '2026-12-10T07:00:00Z', 'ends_at': '2026-12-10T08:00:00Z'})),
                act: act,
                now: now,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text(st('bookings.approve')), findsOneWidget);
    expect(find.textContaining('ZC-77'), findsOneWidget);
    await tester.tap(find.text(st('bookings.approve')));
    await tester.pump();
    expect(calls, ['booking_approved']);
    // A booking that has started: its outcome, no answer and no cancelling.
    expect(find.text(st('bookings.markCompleted')), findsOneWidget);
    expect(find.text('لم يحضر'), findsWidgets);
  });

  testWidgets('a new venue and the dashboard fit a small phone and an iPad', (tester) async {
    addTearDown(tester.view.reset);
    for (final page in <Widget Function()>[
      () => const NewVenueScreen(),
      () => const ManageVenuesScreen(),
      () => const ManageVenueScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7'),
    ]) {
      for (final size in const [Size(360, 740), Size(1024, 1366)]) {
        tester.view.physicalSize = size * 3;
        tester.view.devicePixelRatio = 3;
        for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
          await tester.pumpWidget(_app(Readable(child: page()), platform: platform));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull, reason: '$size $platform');
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every tab of the dashboard fits a small phone and an iPad, light and dark', (tester) async {
    addTearDown(tester.view.reset);
    final venue = ManagedVenue({
      'id': '7c9e6679-7425-40de-944b-e07fc1f90ae7',
      'name': 'ملعب الشعب الدولي للكرة الخماسية',
      'city_id': 'c1',
      'verification_status': 'unverified',
      'booking_mode': 'platform',
      'facilities': ['parking', 'showers'],
      'buffer_minutes': 10,
      'min_notice_minutes': 60,
      'max_advance_days': 14,
      'cancellation_deadline_hours': 6,
      'city': {'name_ar': 'بغداد', 'currency': 'IQD'},
      'fields': [
        {
          'id': 'f1',
          'name': 'ساحة 1',
          'surface': 'artificial_turf',
          'formats': ['5v5', '6v6'],
          'price_per_hour': 30000,
          'is_active': true,
          'rules': [
            {
              'weekdays': [4, 5],
              'start_time': '18:00:00',
              'end_time': '00:00:00',
              'price_per_hour': 40000,
            },
          ],
        },
        {
          'id': 'f2',
          'name': 'ساحة 2',
          'surface': 'indoor',
          'formats': ['5v5'],
          'price_per_hour': 25000,
          'is_active': false,
          'rules': [],
        },
      ],
      'hours': [],
      'images': [],
    });
    for (final size in const [Size(360, 740), Size(1024, 1366)]) {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      for (final (platform, dark) in const [(TargetPlatform.iOS, false), (TargetPlatform.android, true)]) {
        for (final tab in dashboardTabs) {
          await tester.pumpWidget(
            _app(
              Readable(
                child: ManageVenueScreen(
                  key: ValueKey('$size$platform$dark$tab'),
                  id: venue.id,
                  tab: tab,
                  preview: (venue: venue, role: 'owner', deposit: 5000),
                ),
              ),
              platform: platform,
              dark: dark,
            ),
          );
          await tester.pump(const Duration(milliseconds: 600));
          if (tab == 'fields') {
            final rules = find.text(st('venueDashboard.pricingRules', {'count': 1}));
            final page = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
            await tester.scrollUntilVisible(rules, 200, scrollable: page);
            // In the middle of the screen, clear of the glass bar at the top.
            await Scrollable.ensureVisible(tester.element(rules), alignment: 0.5);
            await tester.pump();
            await tester.tap(rules);
            await tester.pump(const Duration(milliseconds: 300));
            expect(find.text(st('venueDashboard.savePricing')), findsOneWidget);
            await tester.pump(const Duration(milliseconds: 300));
          }
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull, reason: '$size $platform $tab');
        }
      }
    }
    // Staff: the bookings only.
    await tester.pumpWidget(_app(ManageVenueScreen(id: venue.id, tab: 'hours', preview: (venue: venue, role: 'staff', deposit: 5000))));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text(st('venueDashboard.tabs.hours')), findsNothing);
    expect(find.text(st('venueDashboard.tabs.bookings')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new venue needs a name, a city and, with one court, its price', (tester) async {
    VenueInput? sent;
    VenueFormExtra? extra;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            child: VenueForm(
              creating: true,
              initial: const VenueInput(name: '', cityId: 'c1'),
              busy: false,
              onSubmit: (v, x) => (sent, extra) = (v, x),
            ),
          ),
        ),
      ),
    );
    final create = find.text(st('venueForm.create'));
    expect(create, findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'ملعب الشعب');
    await tester.pump();
    await tester.ensureVisible(create);
    await tester.tap(create);
    expect(sent, isNull, reason: 'no price yet');
    final price = find.ancestor(of: find.text(st('venueDashboard.pricePerHour')), matching: find.byType(Column)).first;
    await tester.enterText(find.descendant(of: price, matching: find.byType(TextField)), '30000');
    await tester.pump();
    await tester.ensureVisible(create);
    await tester.tap(create);
    expect(sent?.name, 'ملعب الشعب');
    expect(sent?.cityId, 'c1');
    expect(extra?.several, isFalse);
    expect(extra?.court.price, 30000);
    expect(extra?.court.formats, ['5v5']);
    expect(find.byType(Segmented<bool>), findsOneWidget);
  });
}
