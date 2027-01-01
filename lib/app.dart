import 'dart:async';

import 'package:boosthis_flutter/boosthis_flutter.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/calls.dart';
import 'core/home_widget_sync.dart';
import 'core/match_board.dart';
import 'core/live_hub.dart';
import 'core/push.dart';
import 'core/session.dart';
import 'core/unread.dart';
import 'core/theme.dart';
import 'features/search/search_screen.dart';
import 'features/account/account_screens.dart';
import 'features/admin/admin_screen.dart';
import 'features/auth/account_flow.dart';
import 'features/calls/call_overlay.dart';
import 'features/auth/sign_in_screen.dart';
import 'features/groups/groups.dart';
import 'features/home/home_screen.dart';
import 'features/manage/manage_venues.dart';
import 'features/manage/venue_dashboard.dart';
import 'features/match/match_form.dart';
import 'features/match/match_screen.dart';
import 'features/match/my_matches.dart';
import 'features/match/rate_prompt.dart';
import 'features/matches/matches_screen.dart';
import 'features/messages/chat_screen.dart';
import 'features/messages/messages_screen.dart';
import 'features/notifications/notifications_screen.dart';
import 'features/people/people.dart';
import 'features/people/people_search.dart';
import 'features/profile/player_card_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/teams/opponents.dart';
import 'features/tournaments/tournament_manage.dart';
import 'features/tournaments/tournaments.dart';
import 'features/teams/recruitment.dart';
import 'features/teams/teams.dart';
import 'features/venues/booking.dart';
import 'features/venues/venue_screen.dart';
import 'features/opening/opening_look.dart';
import 'features/opening/opening_screen.dart';
import 'features/season/season.dart';
import 'features/season/season_layer.dart';
import 'features/season/season_turn.dart';
import 'features/welcome/welcome_screen.dart';
import 'features/venues/venues_screen.dart';
import 'ui/glass_tab_bar.dart';
import 'ui/link_text.dart' show openLink;
import 'core/app_update.dart';
import 'ui/keyboard.dart';
import 'ui/icons.dart';
import 'ui/layout.dart';
import 'ui/phone_bars.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.read(authProvider);
  return GoRouter(
    initialLocation: '/',
    // Boosthis times each screen (once the dashboard turns on more than issues).
    observers: [BoosthisNavigatorObserver(), SeasonPages()],
    refreshListenable: auth,
    // Where the member may be: signed out → sign-in; second step owed → that step.
    redirect: (context, state) {
      final at = state.matchedLocation;
      // Open to everyone: signing in or up, a forgotten password, the codes, the policies.
      final open =
          const {'/welcome', '/sign-in', '/sign-up', '/forgot', '/verify-email', '/verify-whatsapp', '/new-password'}.contains(at) || at.startsWith('/legal/');
      // The first time the app opens: the welcome, once, before signing in.
      if (!auth.signedIn && !Welcome.seen) return at == '/welcome' ? null : '/welcome';
      if (!auth.signedIn) return open ? null : '/sign-in';
      if (at == '/welcome') return '/';
      if (auth.needsSecondStep) return at == '/second-step' ? null : '/second-step';
      if (at == '/sign-in' || at == '/sign-up' || at == '/second-step') return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
      GoRoute(
        path: '/sign-in',
        builder: (_, s) => SignInScreen(passwordChanged: s.extra == 'password'),
      ),
      GoRoute(path: '/second-step', builder: (_, _) => const SecondStepScreen()),
      GoRoute(
        path: '/sign-up',
        builder: (_, _) => const Readable(child: SignUpScreen()),
      ),
      GoRoute(
        path: '/forgot',
        builder: (_, _) => const Readable(child: ForgotScreen()),
      ),
      GoRoute(
        path: '/verify-email',
        builder: (_, s) => Readable(child: VerifyEmailScreen(target: s.extra! as EmailCode)),
      ),
      GoRoute(
        path: '/verify-whatsapp',
        builder: (_, s) => Readable(child: VerifyWhatsappScreen(target: s.extra! as WhatsappCode)),
      ),
      GoRoute(
        path: '/new-password',
        // Only with what a code just opened; without it, back to signing in.
        redirect: (_, s) => s.extra is ResetSession ? null : '/sign-in',
        builder: (_, s) => Readable(child: NewPasswordScreen(session: s.extra! as ResetSession)),
      ),
      GoRoute(
        path: '/change-password',
        builder: (_, _) => const Readable(child: ChangePasswordScreen()),
      ),
      GoRoute(
        path: '/legal/:page',
        builder: (_, s) => Readable(child: LegalScreen(page: s.pathParameters['page']!)),
      ),
      GoRoute(
        path: '/onboarding',
        builder: (_, _) => const Readable(child: OnboardingScreen()),
      ),
      GoRoute(
        path: '/settings',
        builder: (_, s) => Readable(child: SettingsScreen(changed: s.extra as String?)),
      ),
      GoRoute(
        path: '/security',
        builder: (_, _) => const Readable(child: SecurityScreen()),
      ),
      GoRoute(
        path: '/account-contact/:kind',
        builder: (_, s) => Readable(child: AccountContactScreen(kind: s.pathParameters['kind']!)),
      ),
      GoRoute(
        path: '/delete-account',
        builder: (_, _) => const Readable(child: DeleteAccountScreen()),
      ),
      GoRoute(
        path: '/search',
        pageBuilder: (_, state) => CustomTransitionPage(
          key: state.pageKey,
          name: state.path,
          child: const Readable(child: SearchScreen()),
          transitionDuration: const Duration(milliseconds: 220),
          transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
        ),
      ),
      GoRoute(
        path: '/notifications',
        builder: (_, _) => const Readable(child: NotificationsScreen()),
      ),
      GoRoute(
        path: '/new-match',
        builder: (_, s) => Readable(child: NewMatchScreen(teamId: s.extra as String?)),
      ),
      GoRoute(
        path: '/match-edit/:id',
        builder: (_, s) => Readable(child: EditMatchScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        // Rating is on the match's own page now.
        path: '/match-review/:id',
        redirect: (_, s) => '/match/${s.pathParameters['id']}',
      ),
      GoRoute(
        path: '/my-matches',
        builder: (_, _) => const Readable(child: MyMatchesScreen()),
      ),
      GoRoute(
        path: '/book/:venue',
        builder: (_, s) => Readable(
          child: BookScreen(venueId: s.pathParameters['venue']!, matchId: s.extra as String?),
        ),
      ),
      GoRoute(
        path: '/bookings',
        builder: (_, s) => Readable(child: BookingsScreen(justBooked: s.extra == true)),
      ),
      GoRoute(
        path: '/people',
        builder: (_, _) => const Readable(child: PeopleSearchScreen()),
      ),
      GoRoute(
        path: '/friends',
        builder: (_, s) => Readable(child: FriendsScreen(adding: s.extra == 'add')),
      ),
      GoRoute(
        path: '/player/:id',
        builder: (_, s) => Readable(child: PlayerScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/card/:id',
        builder: (_, s) => PlayerCardScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/teams',
        builder: (_, _) => const Readable(child: TeamsScreen()),
      ),
      GoRoute(
        path: '/recruitment',
        builder: (_, _) => const Readable(child: RecruitmentScreen()),
      ),
      GoRoute(
        path: '/tournaments',
        builder: (_, s) => Readable(child: TournamentsScreen(mine: s.extra == 'mine')),
      ),
      GoRoute(
        path: '/tournament-new',
        builder: (_, _) => const Readable(child: NewTournamentScreen()),
      ),
      GoRoute(
        path: '/tournament/:id',
        builder: (_, s) => Readable(child: TournamentScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/tournament-manage/:id',
        builder: (_, s) => Readable(child: ManageTournamentScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/opponents',
        builder: (_, s) {
          final x = s.extra is Map ? s.extra! as Map : const {};
          return Readable(
            child: OpponentsScreen(teamId: x['team'] as String?, targetId: x['target'] as String?),
          );
        },
      ),
      GoRoute(
        path: '/group-new',
        builder: (_, _) => const Readable(child: NewGroupScreen()),
      ),
      GoRoute(
        path: '/group/:id',
        builder: (_, s) => Readable(child: GroupInfoScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/team-new',
        builder: (_, _) => const Readable(child: NewTeamScreen()),
      ),
      GoRoute(
        path: '/team/:id',
        builder: (_, s) => Readable(child: TeamScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/team-manage/:id',
        builder: (_, s) => Readable(child: ManageTeamScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/admin',
        builder: (_, _) => const Readable(child: AdminScreen()),
      ),
      GoRoute(
        path: '/admin/:section',
        builder: (_, s) => Readable(child: AdminScreen(section: s.pathParameters['section'])),
      ),
      GoRoute(
        path: '/manage',
        builder: (_, _) => const Readable(child: ManageVenuesScreen()),
      ),
      GoRoute(
        path: '/manage/venue-new',
        builder: (_, _) => const Readable(child: NewVenueScreen()),
      ),
      GoRoute(
        path: '/manage/venue/:id',
        builder: (_, s) => Readable(
          child: ManageVenueScreen(id: s.pathParameters['id']!, tab: s.extra as String?),
        ),
      ),
      GoRoute(
        path: '/venue-review/:id',
        builder: (_, s) => Readable(
          child: VenueReviewScreen(venueId: s.pathParameters['id']!, bookingId: s.extra as String?),
        ),
      ),
      GoRoute(
        path: '/chat/:id',
        builder: (_, s) => Readable(
          child: ChatScreen(conversationId: s.pathParameters['id']!, title: s.extra as String?),
        ),
      ),
      GoRoute(
        path: '/match/:id',
        // ?invite=: a match's invite link, opened (…0058).
        builder: (_, s) => Readable(
          child: MatchScreen(id: s.pathParameters['id']!, invite: s.uri.queryParameters['invite']),
        ),
      ),
      GoRoute(
        path: '/venue/:id',
        builder: (_, s) => Readable(child: VenueScreen(id: s.pathParameters['id']!)),
      ),
      StatefulShellRoute(
        builder: (context, state, shell) => _Tabs(shell: shell),
        navigatorContainerBuilder: (context, shell, pages) => SeasonTabs(index: shell.currentIndex, children: pages),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const SeasonTop(child: HomeScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/matches',
                builder: (_, _) => const SeasonTop(child: MatchesScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/venues',
                builder: (_, _) => const SeasonTop(child: VenuesScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/messages',
                builder: (_, _) => const SeasonTop(child: MessagesScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (_, _) => const SeasonTop(child: ProfileScreen()),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

class _Tabs extends ConsumerWidget {
  const _Tabs({required this.shell});

  final StatefulNavigationShell shell;

  static const _items = [
    TabItem(label: 'الرئيسية', icon: PhRegular.house, activeIcon: PhFill.house),
    TabItem(label: 'المباريات', icon: PhRegular.soccerBall, activeIcon: PhFill.soccerBall),
    TabItem(label: 'الملاعب', icon: PhRegular.court, activeIcon: PhFill.court),
    TabItem(label: 'الرسائل', icon: PhRegular.chatsCircle, activeIcon: PhFill.chatsCircle),
    TabItem(label: 'حسابي', icon: PhRegular.userCircle, activeIcon: PhFill.userCircle),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = ref.watch(unreadProvider.select((u) => u.messages));
    final items = [for (final (i, t) in _items.indexed) i == 3 ? TabItem(label: t.label, icon: t.icon, activeIcon: t.activeIcon, badge: messages) : t];
    // One shared glass pass for the bar and whatever glass the page shows.
    return BackdropGroup(
      child: Scaffold(
        extendBody: true,
        body: SeasonReach(child: Readable(child: shell)),
        bottomNavigationBar: SeasonShelf(
          child: GlassTabBar(
            items: items,
            index: shell.currentIndex,
            onSelect: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
          ),
        ),
      ),
    );
  }
}

/// The app: Arabic, right to left, light or dark with the phone.
class MalaabApp extends ConsumerStatefulWidget {
  const MalaabApp({super.key});

  @override
  ConsumerState<MalaabApp> createState() => _MalaabAppState();
}

class _MalaabAppState extends ConsumerState<MalaabApp> {
  StreamSubscription<Uri?>? _widgetTaps;
  ProviderSubscription<LiveHub?>? _hubSub;
  AppLifecycleListener? _life;
  LiveHub? _hub;

  /// The member's live topics follow whoever is signed in.
  void _follow(LiveHub? hub) {
    if (identical(hub, _hub)) return;
    try {
      _hub?.setting.removeListener(_settingChanged);
      _hub?.openings.removeListener(_openingsChanged);
    } catch (_) {}
    _hub = hub
      ?..setting.addListener(_settingChanged)
      ..openings.addListener(_openingsChanged);
  }

  /// Where a window may come by itself: over one of the app's first pages,
  /// with nothing open on it.
  BuildContext? _quiet() {
    if (!mounted) return null;
    final router = ref.read(routerProvider);
    final nav = router.routerDelegate.navigatorKey.currentState;
    const first = {'/', '/matches', '/venues', '/messages', '/profile'};
    if (nav == null || nav.canPop() || !first.contains(router.routerDelegate.currentConfiguration.uri.path)) return null;
    return nav.context;
  }

  /// After a match: rating it.
  void _askToRate() {
    final me = mounted ? ref.read(authProvider).userId : null;
    if (me != null) unawaited(askToRate(me, _quiet));
  }

  /// The admins changed the opening: brought onto the phone now, for the next one.
  void _openingsChanged() => unawaited(Opening.refresh(now: true));

  /// The admins published a new version, or changed an occasion's look: asked
  /// now, not at the next opening.
  void _settingChanged() {
    if (!mounted) return;
    if (_hub?.setting.value == 'app.season') unawaited(Seasons.refresh(atOnce: true));
    if (_hub?.setting.value != 'app.update') return;
    final key = ref.read(routerProvider).routerDelegate.navigatorKey;
    if (key.currentContext == null) return;
    unawaited(checkAppUpdate(() => key.currentContext!));
  }

  @override
  void initState() {
    super.initState();
    // A tap on the home-screen widget opens the match it shows (the sign-in
    // redirect still applies to a member who has signed out).
    _widgetTaps = listenToWidgetTaps((route) => ref.read(routerProvider).push(route));
    // A tapped notification opens its page.
    listenToPushTaps(
      (route) => ref.read(routerProvider).push(route),
      openWeb: (link) {
        final context = ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
        if (context != null) unawaited(openLink(context, link));
      },
    );
    // Back in front: the phone registered again for notifications now and then
    // (a token it changed, a permission given in its settings meanwhile).
    _life = AppLifecycleListener(
      onResume: () {
        unawaited(Opening.refresh());
        unawaited(Seasons.refresh());
        if (ref.read(authProvider).userId != null) unawaited(refreshPushRegistration());
        ref.read(callProvider).resumed();
        _askToRate();
      },
    );
    // The member's live topics (account, roles, banners, settings…) for as long as they are signed in.
    _hubSub = ref.listenManual<LiveHub?>(liveHubProvider, (_, hub) => _follow(hub), fireImmediately: true);
    // Signed in (now, or already when the app opens): this phone gets the
    // member's notifications.
    if (ref.read(authProvider).userId != null) {
      registerForPush();
      MatchBoards.register();
    }
    // What the next opening shows, the occasion's look, and a new version from
    // the admins: asked once this opening is over and the first page is up.
    unawaited(Opening.over.then((_) => Future.wait([Opening.refresh(), Seasons.refresh()])));
    Opening.over.then((_) => Future<void>.delayed(const Duration(milliseconds: 1500))).then((_) async {
      if (!mounted) return;
      final key = ref.read(routerProvider).routerDelegate.navigatorKey;
      if (key.currentContext == null) return;
      await checkAppUpdate(() => key.currentContext!);
      _askToRate();
    });
  }

  @override
  void dispose() {
    _widgetTaps?.cancel();
    _hubSub?.close();
    _life?.dispose();
    _follow(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authProvider.select((a) => a.userId), (before, now) {
      if (now != null && now != before) {
        registerForPush();
        MatchBoards.register();
        Future<void>.delayed(const Duration(seconds: 2), _askToRate);
      }
    });
    return MaterialApp.router(
      title: 'الملعب',
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),
      theme: buildTheme(Palette.light),
      darkTheme: buildTheme(Palette.darkPalette),
      themeMode: ref.watch(themeModeProvider).mode,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Large system text is honoured, up to the point where pages would break.
      builder: (context, child) {
        // Liquid Glass follows the app's own light or dark (the setting in
        // «الإعدادات»), not only the phone's; and every text, sheets and
        // alerts included, is in the app's font.
        final dark = Theme.of(context).brightness == Brightness.dark;
        return MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.35,
          // One shared read of the screen for every piece of glass.
          child: BackdropGroup(
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                platformBrightness: dark ? Brightness.dark : Brightness.light,
                // The iPhone's Reduce Motion comes by a name of its own; the
                // app's animations all ask for Android's.
                disableAnimations: seasonStill(context),
              ),
              // A see-through Material under everything drawn above the pages (the
              // keyboard's «تم», the call pill, the in-app notices): text outside one
              // gets Flutter's yellow double underline.
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: phoneBars(context),
                child: Material(
                  type: MaterialType.transparency,
                  child: DefaultTextStyle.merge(
                    style: const TextStyle(fontFamily: Fonts.text),
                    // The call screen over every page (a call carries on as the member moves).
                    child: KeyboardHelper(
                      // The opening is over the pages, then an occasion's snow
                      // or fireworks, all under a call.
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          OpeningHost(child: child!),
                          const SeasonLayer(),
                          const CallOverlay(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// When the database can't be reached on the very first opening (no
/// connection, nothing kept from before).
class OfflineApp extends StatelessWidget {
  const OfflineApp({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Palette.light),
      darkTheme: buildTheme(Palette.darkPalette),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Builder(
        builder: (context) {
          final c = context.colors;
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(PhFill.wifiSlash, size: 56, color: c.muted),
                    const SizedBox(height: 12),
                    Text(
                      'لا يوجد اتصال بالإنترنت',
                      style: TextStyle(fontFamily: Fonts.text, fontSize: 20, fontWeight: FontWeight.w700, color: c.ink),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'تحقّق من الشبكة ثم أعد المحاولة.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: Fonts.text, color: c.muted),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: onRetry,
                      child: const Text(
                        'أعد المحاولة',
                        style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
