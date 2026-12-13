import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/toast_overlay.dart';
import 'features/contests/contests_provider.dart';
import 'features/home/streak_provider.dart';
import 'features/notifications/fcm_bridge.dart';
import 'features/profile/profiles_provider.dart';
import 'features/rivals/rivals_provider.dart';
import 'features/settings/settings_provider.dart';
import 'features/settings/theme_provider.dart';

class KronoApp extends ConsumerWidget {
  const KronoApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeState = ref.watch(themeProvider);
    final router = ref.watch(routerProvider);
    final theme = buildTheme(isDark: themeState.isDark, accent: themeState.accent);

    return MaterialApp.router(
      title: 'Codly',
      debugShowCheckedModeBanner: false,
      theme: theme,
      routerConfig: router,
      builder: (context, child) {
        final overlay = themeState.isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: theme.scaffoldBackgroundColor,
            systemNavigationBarIconBrightness:
                themeState.isDark ? Brightness.light : Brightness.dark,
          ),
          child: _ResumeSync(
            child: Stack(
              children: [
                if (child != null) Positioned.fill(child: child),
                const ToastOverlay(),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// "Background sync": re-syncs contests (and reschedules reminders) when the app
/// returns to the foreground, at most every [AppConfig.resumeSyncInterval].
/// True OS-level background fetch (Krono's expo-background-fetch task) would need
/// the `workmanager` plugin; see the README.
class _ResumeSync extends ConsumerStatefulWidget {
  const _ResumeSync({required this.child});

  final Widget child;

  @override
  ConsumerState<_ResumeSync> createState() => _ResumeSyncState();
}

class _ResumeSyncState extends ConsumerState<_ResumeSync>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(_initPush);
  }

  Future<void> _initPush() async {
    try {
      await ref.read(fcmBridgeProvider).start(
        onNavigate: (route) => ref.read(routerProvider).go(route),
        syncDevice: _syncDevice,
      );
    } catch (_) {}
  }

  Future<void> _syncDevice() async {
    if (!mounted) return;
    final settings = ref.read(settingsProvider);
    final profiles = ref.read(profilesProvider).profiles;
    final rivals = ref.read(rivalsProvider).rivals;
    final streak = ref.read(streakProvider);
    await ref.read(fcmBridgeProvider).syncRegistration(
          platforms: settings.alertPlatforms,
          notificationsEnabled: settings.notificationsEnabled,
          tone: settings.alertTone.name,
          quietStart: settings.quietHoursEnabled ? settings.quietStart : null,
          quietEnd: settings.quietHoursEnabled ? settings.quietEnd : null,
          handles: [
            for (final p in profiles)
              (platform: p.platformId, handle: p.username),
          ],
          rivals: [
            for (final r in rivals)
              (
                platform: r.platformId,
                handle: r.username,
                lastRating: r.rating > 0 ? r.rating : null,
              ),
          ],
          streakActiveToday: streak.todaySolved > 0,
        );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!ref.read(settingsProvider).backgroundSyncEnabled) return;
    final last = ref.read(contestsProvider).lastSyncTime;
    if (last == null ||
        DateTime.now().difference(last) > AppConfig.resumeSyncInterval) {
      ref.read(contestsProvider.notifier).sync();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
