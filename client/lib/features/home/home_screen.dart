import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/freshness_banner.dart';
import '../../core/widgets/k_widgets.dart';
import '../../core/widgets/scale_pressable.dart';
import '../../core/widgets/skeleton.dart';
import '../../data/api/krono_api.dart';
import '../../data/models/contest.dart';
import '../contests/contest_card.dart';
import '../contests/contests_provider.dart';
import '../profile/profiles_provider.dart';
import 'home_widget_sync.dart';
import 'potd_provider.dart';
import 'streak_provider.dart';
import 'widgets/activity_hub.dart';
import 'widgets/coach_spotlight_card.dart';
import 'widgets/daily_goal_card.dart';
import 'widgets/potd_card.dart';
import 'widgets/profile_carousel.dart';
import 'widgets/reorder_profiles_sheet.dart';

/// Dashboard tab (app/(tabs)/index.tsx).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String? _selectedProfileId;

  @override
  void initState() {
    super.initState();
    Future.microtask(_init);
  }

  Future<void> _init() async {
    // Wake a sleeping free-tier backend while the cached UI is already on screen.
    ref.read(apiProvider).warmUp();
    ref.read(profilesProvider.notifier).refresh();
    ref.read(contestsProvider.notifier).sync();
    ref.read(potdProvider.notifier).refresh();
    // Cached profiles never trigger the listener below, so sync the streak once here.
    final cached = ref.read(profilesProvider).profiles;
    if (cached.isNotEmpty) ref.read(streakProvider.notifier).sync(cached);
    await _syncHomeWidget();
  }

  Future<void> _syncHomeWidget() async {
    try {
      await ref.read(homeWidgetSyncProvider).push(
            contests: ref.read(contestsProvider).contests,
            streak: ref.read(streakProvider),
          );
    } catch (_) {}
  }

  Future<void> _handleSync() async {
    await Future.wait([
      ref.read(profilesProvider.notifier).refresh(force: true),
      ref.read(potdProvider.notifier).refresh(),
      ref.read(contestsProvider.notifier).sync(force: true),
    ]);
    await ref
        .read(streakProvider.notifier)
        .sync(ref.read(profilesProvider).profiles);
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;

    // Keep the streak in step with the connected profiles.
    ref.listen(profilesProvider.select((s) => s.profiles), (prev, next) {
      if (next.isNotEmpty) ref.read(streakProvider.notifier).sync(next);
    });
    ref.listen(contestsProvider.select((s) => s.contests), (_, __) {
      _syncHomeWidget();
    });
    ref.listen(streakProvider, (_, __) {
      _syncHomeWidget();
    });

    final profilesState = ref.watch(profilesProvider);
    final contestsState = ref.watch(contestsProvider);
    final potdState = ref.watch(potdProvider);
    final profiles = profilesState.profiles;
    final selectedIndex =
        math.max(0, profiles.indexWhere((p) => p.id == _selectedProfileId));

    final isLoading = profilesState.isLoading ||
        contestsState.isLoading ||
        potdState.isLoading;
    final now = DateTime.now();

    final ongoing =
        contestsState.contests.where((c) => c.isLiveAt(now)).toList();
    final upcoming = contestsState.contests
        .where((c) => !c.isLiveAt(now) && c.endTime.isAfter(now))
        .toList();
    final combinedDegraded = <String>{
      ...profilesState.degradedProviders,
      ...contestsState.degradedProviders,
      for (final p in profiles)
        if (p.isStale) p.platformId.name,
    }.toList();
    final syncedAt =
        profilesState.lastRefreshedAt ?? contestsState.lastSyncTime;
    final anyStale = profilesState.isStale || contestsState.isStale;

    final headerTop = math.max(MediaQuery.paddingOf(context).top, 20.0) + 12;

    final settingsButton = CircleIconButton(
      icon: Icons.settings_outlined,
      onTap: () => context.push('/settings'),
    );

    if (isLoading && profiles.isEmpty && contestsState.contests.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(20, headerTop, 20, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'OVERVIEW',
                      style: AppText.ui(
                        size: 10,
                        weight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: pal.onSurfaceVariant,
                      ),
                    ),
                    const _Logo(),
                  ],
                ),
                settingsButton,
              ],
            ),
          ),
          const DashboardSkeleton(),
        ],
      );
    }

    return Column(
      children: [
        // Header
        Padding(
          padding: EdgeInsets.fromLTRB(20, headerTop, 20, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        PillTag(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF10B981),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                formatHeaderDate(now),
                                style: AppText.ui(
                                  size: 10,
                                  weight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                  color: pal.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (syncedAt != null || profiles.isNotEmpty)
                          SyncedChip(syncedAt: syncedAt, isStale: anyStale),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const _Logo(),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              settingsButton,
            ],
          ),
        ),

        Expanded(
          child: RefreshIndicator(
            color: pal.primary,
            backgroundColor: pal.cardBg,
            onRefresh: _handleSync,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 4, bottom: 24),
              children: [
                if (combinedDegraded.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                    child: DegradedProvidersPill(providers: combinedDegraded),
                  ),
                if (ongoing.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    child: _LiveBanner(contests: ongoing),
                  ),

                // Profiles
                if (profiles.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const SectionHeading('Profiles'),
                              ScalePressable(
                                scale: 0.94,
                                onTap: () => showReorderProfilesSheet(context),
                                child: PillTag(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 5),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.swap_vert_rounded,
                                          size: 14,
                                          color: pal.onSurfaceVariant),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Reorder',
                                        style: AppText.ui(
                                          size: 11,
                                          weight: FontWeight.w700,
                                          color: pal.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        ProfileCarousel(
                          key: ValueKey(profiles.map((p) => p.id).join('|')),
                          profiles: profiles,
                          initialIndex: selectedIndex,
                          onChanged: (index) => setState(
                              () => _selectedProfileId = profiles[index].id),
                        ),
                      ],
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
                    child: ScalePressable(
                      onTap: () => context.push('/settings'),
                      child: KCard(
                        radius: 24,
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: pal.subtleFill,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(Icons.person_add_alt_outlined,
                                  size: 22, color: pal.onSurface),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Connect a Profile',
                                    style: AppText.ui(
                                      size: 16,
                                      weight: FontWeight.w700,
                                      color: pal.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Codeforces, LeetCode, AtCoder, CodeChef...',
                                    style: AppText.ui(
                                      size: 12,
                                      weight: FontWeight.w600,
                                      color: pal.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded,
                                size: 20, color: pal.onSurfaceVariant),
                          ],
                        ),
                      ),
                    ),
                  ),

                const CoachSpotlightCard(),
                const DailyGoalCard(),
                const SizedBox(height: 26),

                if (profiles.isNotEmpty)
                  ActivityHub(profile: profiles[selectedIndex]),

                const PotdCard(),

                // Upcoming schedule
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const SectionHeading('Upcoming Schedule'),
                      if (upcoming.length > 3)
                        ScalePressable(
                          scale: 0.94,
                          onTap: () => context.go('/contests'),
                          child: PillTag(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Full Calendar',
                                  style: AppText.ui(
                                    size: 11,
                                    weight: FontWeight.w700,
                                    color: pal.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(width: 3),
                                Icon(Icons.arrow_forward_rounded,
                                    size: 12, color: pal.onSurfaceVariant),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _UpcomingList(
                  contests: upcoming.take(5).toList(),
                  loading: contestsState.isLoading,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) {
    return Text(
      'Codly',
      style: AppText.ui(
        size: 34,
        weight: FontWeight.w700,
        letterSpacing: -1,
        color: context.pal.onSurface,
      ),
    );
  }
}

class _LiveBanner extends StatelessWidget {
  const _LiveBanner({required this.contests});

  final List<Contest> contests;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    const red = Color(0xFFEF4444);
    final count = contests.length;
    return ScalePressable(
      scale: 0.98,
      onTap: () => context.go('/contests'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: pal.isDark ? const Color(0x1FEF4444) : const Color(0x14EF4444),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0x59EF4444)),
        ),
        child: Row(
          children: [
            const LiveDot(size: 8),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$count ${count == 1 ? "CONTEST" : "CONTESTS"} ACTIVE NOW',
                    style: AppText.ui(
                      size: 11,
                      weight: FontWeight.w700,
                      letterSpacing: 0.5,
                      color: red,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    contests.first.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.ui(
                      size: 13,
                      weight: FontWeight.w700,
                      color: red,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: red,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Join',
                    style: AppText.ui(
                      size: 11,
                      weight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 3),
                  const Icon(Icons.arrow_forward_rounded,
                      size: 12, color: Colors.white),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UpcomingList extends StatelessWidget {
  const _UpcomingList({required this.contests, required this.loading});

  final List<Contest> contests;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;

    if (loading && contests.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: ContestsSkeleton(),
      );
    }
    if (contests.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: Column(
          children: [
            Icon(
              Icons.calendar_today_outlined,
              size: 40,
              color: pal.onSurfaceVariant.withAlpha(89),
            ),
            const SizedBox(height: 10),
            Text(
              'No upcoming contests scheduled. Pull down to refresh.',
              textAlign: TextAlign.center,
              style: AppText.ui(
                size: 14,
                weight: FontWeight.w700,
                color: pal.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          for (final c in contests) ...[
            ContestCard(key: ValueKey(c.id), contest: c),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}
