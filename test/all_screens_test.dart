import 'dart:convert';
import 'dart:io';

import 'package:al_malab/core/texts.dart';
import 'package:al_malab/core/theme.dart';
import 'package:al_malab/ui/keyboard.dart';
import 'package:al_malab/features/account/account_screens.dart';
import 'package:al_malab/features/admin/admin_screen.dart';
import 'package:al_malab/features/auth/account_flow.dart';
import 'package:al_malab/features/auth/sign_in_screen.dart';
import 'package:al_malab/features/groups/groups.dart';
import 'package:al_malab/features/home/home_screen.dart';
import 'package:al_malab/features/manage/manage_venues.dart';
import 'package:al_malab/features/manage/venue_dashboard.dart';
import 'package:al_malab/features/match/match_form.dart';
import 'package:al_malab/features/match/match_screen.dart';
import 'package:al_malab/features/match/my_matches.dart';
import 'package:al_malab/features/matches/matches_screen.dart';
import 'package:al_malab/features/messages/chat_screen.dart';
import 'package:al_malab/features/messages/messages_screen.dart';
import 'package:al_malab/features/notifications/notifications_screen.dart';
import 'package:al_malab/features/people/people.dart';
import 'package:al_malab/features/profile/profile_screen.dart';
import 'package:al_malab/features/teams/opponents.dart';
import 'package:al_malab/features/teams/recruitment.dart';
import 'package:al_malab/features/teams/teams.dart';
import 'package:al_malab/features/tournaments/tournament_manage.dart';
import 'package:al_malab/features/tournaments/tournaments.dart';
import 'package:al_malab/features/venues/booking.dart';
import 'package:al_malab/features/venues/venue_screen.dart';
import 'package:al_malab/features/venues/venues_screen.dart';
import 'package:al_malab/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

/// Every screen of the app, as its route builds it. Without a database they
/// show their loading, empty or error state: the frame, fields and buttons
/// every member sees first.
final _screens = <(String, Widget Function())>[
  ('sign-in', () => const SignInScreen()),
  ('second-step', () => const SecondStepScreen()),
  ('sign-up', () => const SignUpScreen()),
  ('forgot', () => const ForgotScreen()),
  ('verify-email', () => const VerifyEmailScreen(target: (email: 'ali@example.com', purpose: 'signup'))),
  ('verify-whatsapp', () => const VerifyWhatsappScreen(target: (ticket: 't', code: '123456', link: 'https://wa.me/1', purpose: 'signup', phone: null))),
  ('new-password', () => const NewPasswordScreen(session: (accessToken: 'a', refreshToken: 'r', secondStep: true))),
  ('verify-email-reset', () => const VerifyEmailScreen(target: (email: 'ali@example.com', purpose: 'change'))),
  (
    'verify-whatsapp-reset',
    () => const VerifyWhatsappScreen(target: (ticket: 't', code: '123456', link: 'https://wa.me/1', purpose: 'reset', phone: '07701234567')),
  ),
  ('change-password', () => const ChangePasswordScreen()),
  ('sign-in-new-password', () => const SignInScreen(passwordChanged: true)),
  ('legal', () => const LegalScreen(page: 'privacy')),
  ('onboarding', () => const OnboardingScreen()),
  ('settings', () => const SettingsScreen()),
  ('security', () => const SecurityScreen()),
  ('contact', () => const AccountContactScreen(kind: 'email')),
  ('delete-account', () => const DeleteAccountScreen()),
  ('notifications', () => const NotificationsScreen()),
  ('new-match', () => const NewMatchScreen()),
  ('edit-match', () => const EditMatchScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('my-matches', () => const MyMatchesScreen()),
  ('book', () => const BookScreen(venueId: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('bookings', () => const BookingsScreen()),
  ('friends', () => const FriendsScreen()),
  ('player', () => const PlayerScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('teams', () => const TeamsScreen()),
  ('recruitment', () => const RecruitmentScreen()),
  ('tournaments', () => const TournamentsScreen()),
  ('tournament-new', () => const NewTournamentScreen()),
  ('tournament', () => const TournamentScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('tournament-manage', () => const ManageTournamentScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('opponents', () => const OpponentsScreen()),
  ('group-new', () => const NewGroupScreen()),
  ('group', () => const GroupInfoScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('team-new', () => const NewTeamScreen()),
  ('team', () => const TeamScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('team-manage', () => const ManageTeamScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('admin', () => const AdminScreen()),
  ('manage', () => const ManageVenuesScreen()),
  ('venue-new', () => const NewVenueScreen()),
  ('venue-dashboard', () => const ManageVenueScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('venue-review', () => const VenueReviewScreen(venueId: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('chat', () => const ChatScreen(conversationId: '7c9e6679-7425-40de-944b-e07fc1f90ae7', title: 'محادثة')),
  ('match', () => const MatchScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('venue', () => const VenueScreen(id: '7c9e6679-7425-40de-944b-e07fc1f90ae7')),
  ('home', () => const HomeScreen()),
  ('matches', () => const MatchesScreen()),
  ('venues', () => const VenuesScreen()),
  ('messages', () => const MessagesScreen()),
  ('profile', () => const ProfileScreen()),
];

Widget _app(Widget page, {required TargetPlatform platform, required bool dark, required double keyboard, required double text}) => ProviderScope(
  child: MaterialApp(
    theme: buildTheme(dark ? Palette.darkPalette : Palette.light).copyWith(platform: platform),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        viewInsets: EdgeInsets.only(bottom: keyboard),
        padding: const EdgeInsets.only(top: 20, bottom: 20),
        textScaler: TextScaler.linear(text),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(fontFamily: Fonts.text),
        child: KeyboardHelper(child: child!),
      ),
    ),
    home: Readable(child: page),
  ),
);

void main() {
  setUpAll(() async {
    Texts.useForTests(jsonDecode(File('assets/texts/ar.json').readAsStringSync()) as Map<String, dynamic>);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:1', publishableKey: 'test');
  });

  // The narrowest phones (a folded one is 280 across), the usual ones, one on
  // its side and a large tablet; both systems, light and dark; the keyboard up
  // or down; and the largest text the app follows (app.dart).
  for (final (name, size, platform, dark, keyboard, text) in const [
    ('a small iPhone', Size(320, 568), TargetPlatform.iOS, false, 0.0, 1.0),
    ('a small iPhone with large text', Size(320, 568), TargetPlatform.iOS, true, 0.0, 1.35),
    ('a small Android with its keyboard up', Size(320, 568), TargetPlatform.android, true, 260.0, 1.0),
    ('a folded phone with large text', Size(280, 653), TargetPlatform.android, false, 0.0, 1.35),
    ('an iPhone with its keyboard up', Size(390, 844), TargetPlatform.iOS, false, 336.0, 1.0),
    ('a phone on its side', Size(844, 390), TargetPlatform.iOS, false, 0.0, 1.0),
    ('a phone on its side, writing', Size(740, 360), TargetPlatform.android, true, 200.0, 1.35),
    ('a large iPad', Size(1366, 1024), TargetPlatform.iOS, true, 0.0, 1.0),
  ]) {
    testWidgets('every screen opens without a layout error on $name', (tester) async {
      addTearDown(tester.view.reset);
      final problems = <String>[];
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      for (final (screen, make) in _screens) {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_app(make(), platform: platform, dark: dark, keyboard: keyboard, text: text));
        await tester.pump(const Duration(milliseconds: 500));
        final scrollables = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
        if (scrollables.evaluate().isNotEmpty) {
          await tester.drag(scrollables.first, const Offset(0, -1500), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 500));
        }
        final error = tester.takeException();
        if (error != null) problems.add('$screen: $error');
      }
      await tester.pumpWidget(const SizedBox());
      // Supabase's live connection closes itself 50 seconds after its last channel.
      await tester.pump(const Duration(seconds: 60));
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  }
}
