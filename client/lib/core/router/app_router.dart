import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/platform.dart';
import '../../features/coach/coach_screen.dart';
import '../../features/contests/contests_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/onboarding/onboarding_provider.dart';
import '../../features/onboarding/onboarding_screen.dart';
import '../../features/rivals/rivals_screen.dart';
import '../../features/settings/settings_screen.dart';
import 'app_shell.dart';

final GlobalKey<NavigatorState> _rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');

/// Route table, equivalent to expo-router's `app/` directory:
///   /onboarding           app/onboarding.tsx
///   /  /contests /rivals  app/(tabs)/index|contests|rivals.tsx
///   /settings             app/(tabs)/settings.tsx (pushed over the tabs)
final routerProvider = Provider<GoRouter>((ref) {
  // Re-evaluate redirects whenever onboarding completes.
  final onboarded = ValueNotifier<bool>(ref.read(onboardingProvider));
  ref.listen<bool>(onboardingProvider, (_, next) => onboarded.value = next);
  ref.onDispose(onboarded.dispose);

  return GoRouter(
    navigatorKey: _rootKey,
    initialLocation: '/',
    refreshListenable: onboarded,
    redirect: (context, state) {
      final done = ref.read(onboardingProvider);
      final atOnboarding = state.matchedLocation == '/onboarding';
      if (!done && !atOnboarding) return '/onboarding';
      if (done && atOnboarding) return '/';
      return null;
    },
    routes: [
      GoRoute(
        path: '/onboarding',
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const OnboardingScreen(),
          transitionsBuilder: (context, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/contests',
              builder: (context, state) => const ContestsScreen(),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/rivals',
              builder: (context, state) => const RivalsScreen(),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/coach',
              builder: (context, state) {
                final q = state.uri.queryParameters;
                final pid =
                    PlatformId.tryParse(q['platform']) ?? PlatformId.codeforces;
                return ContestCoachScreen(
                  platform: pid,
                  handle: q['handle'] ?? '',
                  contestId: q['contestId'] ?? '',
                  contestName: q['contestName'],
                );
              },
            ),
          ]),
        ],
      ),
      GoRoute(
        path: '/settings',
        parentNavigatorKey: _rootKey,
        builder: (context, state) => const SettingsScreen(),
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: Center(child: Text('Page not found: ${state.uri}')),
    ),
  );
});
