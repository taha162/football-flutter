import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/session.dart';
import 'core/theme.dart';
import 'features/auth/sign_in_screen.dart';
import 'features/home/home_screen.dart';
import 'features/match/match_screen.dart';
import 'features/matches/matches_screen.dart';
import 'features/messages/chat_screen.dart';
import 'features/messages/messages_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/venues/venue_screen.dart';
import 'features/venues/venues_screen.dart';
import 'ui/glass_tab_bar.dart';
import 'ui/icons.dart';
import 'ui/layout.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.read(authProvider);
  return GoRouter(
    initialLocation: '/',
    refreshListenable: auth,
    // Where the member may be: signed out → sign-in; second step owed → that step.
    redirect: (context, state) {
      final at = state.matchedLocation;
      if (!auth.signedIn) return at == '/sign-in' ? null : '/sign-in';
      if (auth.needsSecondStep) return at == '/second-step' ? null : '/second-step';
      if (at == '/sign-in' || at == '/second-step') return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInScreen()),
      GoRoute(path: '/second-step', builder: (_, _) => const SecondStepScreen()),
      GoRoute(
        path: '/chat/:id',
        builder: (_, s) => Readable(
          child: ChatScreen(conversationId: s.pathParameters['id']!, title: s.extra as String?),
        ),
      ),
      GoRoute(
        path: '/match/:id',
        builder: (_, s) => Readable(child: MatchScreen(id: s.pathParameters['id']!)),
      ),
      GoRoute(
        path: '/venue/:id',
        builder: (_, s) => Readable(child: VenueScreen(id: s.pathParameters['id']!)),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _Tabs(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/', builder: (_, _) => const HomeScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/matches', builder: (_, _) => const MatchesScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/venues', builder: (_, _) => const VenuesScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/messages', builder: (_, _) => const MessagesScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen())],
          ),
        ],
      ),
    ],
  );
});

class _Tabs extends StatelessWidget {
  const _Tabs({required this.shell});

  final StatefulNavigationShell shell;

  static const _items = [
    TabItem(label: 'الرئيسية', icon: PhRegular.house, activeIcon: PhFill.house),
    TabItem(label: 'المباريات', icon: PhRegular.soccerBall, activeIcon: PhFill.soccerBall),
    TabItem(label: 'الملاعب', icon: PhRegular.mapPinArea, activeIcon: PhFill.mapPinArea),
    TabItem(label: 'الرسائل', icon: PhRegular.chatsCircle, activeIcon: PhFill.chatsCircle),
    TabItem(label: 'حسابي', icon: PhRegular.userCircle, activeIcon: PhFill.userCircle),
  ];

  @override
  Widget build(BuildContext context) {
    // One shared glass pass for the bar and whatever glass the page shows.
    return BackdropGroup(
      child: Scaffold(
        extendBody: true,
        body: Readable(child: shell),
        bottomNavigationBar: GlassTabBar(
          items: _items,
          index: shell.currentIndex,
          onSelect: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
        ),
      ),
    );
  }
}

/// The app: Arabic, right to left, light or dark with the phone.
class MalaabApp extends ConsumerWidget {
  const MalaabApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'الملعب',
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),
      theme: buildTheme(Palette.light),
      darkTheme: buildTheme(Palette.darkPalette),
      themeMode: ThemeMode.system,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Large system text is honoured, up to the point where pages would break.
      builder: (context, child) => MediaQuery.withClampedTextScaling(maxScaleFactor: 1.35, child: child!),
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
