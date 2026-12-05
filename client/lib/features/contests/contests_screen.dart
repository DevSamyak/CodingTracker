import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/freshness_banner.dart';
import '../../core/widgets/k_widgets.dart';
import '../../core/widgets/skeleton.dart';
import '../../data/models/contest.dart';
import '../../data/models/platform.dart';
import 'contest_card.dart';
import 'contests_provider.dart';
import 'platform_selector.dart';

const List<PlatformId> _filterPlatforms = [
  PlatformId.codeforces,
  PlatformId.leetcode,
  PlatformId.codechef,
  PlatformId.atcoder,
  PlatformId.geeksforgeeks,
  PlatformId.hackerrank,
];

class _Section {
  const _Section(this.title, this.contests, {this.isLive = false});

  final String title;
  final List<Contest> contests;
  final bool isLive;
}

/// Groups contests into Live Now / Today / Tomorrow / This Week / Later.
List<_Section> _buildSections(List<Contest> all, PlatformId? platform) {
  final now = DateTime.now();
  final ongoing = <Contest>[];
  final today = <Contest>[];
  final tomorrow = <Contest>[];
  final thisWeek = <Contest>[];
  final later = <Contest>[];

  for (final c in all) {
    if (platform != null && c.platformId != platform) continue;
    if (c.endTime.isBefore(now)) continue;

    if (c.isLiveAt(now)) {
      ongoing.add(c);
    } else if (isSameDay(c.startTime, now)) {
      today.add(c);
    } else if (isTomorrow(c.startTime)) {
      tomorrow.add(c);
    } else if (c.startTime.difference(now).inHours / 24 <= 7) {
      thisWeek.add(c);
    } else {
      later.add(c);
    }
  }

  return [
    if (ongoing.isNotEmpty) _Section('Live Now', ongoing, isLive: true),
    if (today.isNotEmpty) _Section('Today', today),
    if (tomorrow.isNotEmpty) _Section('Tomorrow', tomorrow),
    if (thisWeek.isNotEmpty) _Section('This Week', thisWeek),
    if (later.isNotEmpty) _Section('Later', later),
  ];
}

class ContestsScreen extends ConsumerStatefulWidget {
  const ContestsScreen({super.key});

  @override
  ConsumerState<ContestsScreen> createState() => _ContestsScreenState();
}

class _ContestsScreenState extends ConsumerState<ContestsScreen> {
  PlatformId? _platform; // null = All

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(contestsProvider.notifier).load());
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final state = ref.watch(contestsProvider);
    final topInset = MediaQuery.paddingOf(context).top;
    final headerTop = math.max(topInset, 20.0) + 12;

    if (state.isLoading && state.contests.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(20, headerTop, 20, 4),
            child: const _Title('Contests'),
          ),
          const ContestsSkeleton(),
        ],
      );
    }

    final sections = _buildSections(state.contests, _platform);

    // Flatten into header / card rows for a lazy ListView.
    final rows = <Object>[];
    for (final s in sections) {
      rows.add(s);
      rows.addAll(s.contests);
    }

    final degradedProviders = <String>{
      ...state.degradedProviders,
      for (final w in state.warnings)
        if (w.platformId != null) w.platformId!.name,
    }.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(20, headerTop, 20, 4),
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
                        Icon(Icons.calendar_month_outlined,
                            size: 11, color: pal.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Text(
                          (state.contests.isNotEmpty
                                  ? '${state.contests.length} rounds scheduled'
                                  : 'Timeline')
                              .toUpperCase(),
                          style: AppText.ui(
                            size: 10,
                            weight: FontWeight.w900,
                            letterSpacing: 0.5,
                            color: pal.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (state.lastSyncTime != null || state.contests.isNotEmpty)
                    SyncedChip(
                      syncedAt: state.lastSyncTime,
                      isStale: state.isStale,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              const _Title('Contests'),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: PlatformSelector(
            platforms: _filterPlatforms,
            selected: _platform,
            onSelect: (p) => setState(() => _platform = p),
          ),
        ),
        if (degradedProviders.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: DegradedProvidersPill(providers: degradedProviders),
          ),
        Expanded(
          child: RefreshIndicator(
            color: pal.primary,
            backgroundColor: pal.cardBg,
            onRefresh: () => ref.read(contestsProvider.notifier).sync(force: true),
            child: rows.isEmpty
                ? _EmptyState(platform: _platform, error: state.error)
                : ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final row = rows[i];
                      if (row is _Section) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 16, bottom: 10),
                          child: row.isLive
                              ? Align(
                                  alignment: Alignment.centerLeft,
                                  child: PillTag(
                                    color: const Color(0x1FEF4444),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 5),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const LiveDot(size: 7),
                                        const SizedBox(width: 6),
                                        Text(
                                          'LIVE NOW',
                                          style: AppText.ui(
                                            size: 11,
                                            weight: FontWeight.w900,
                                            letterSpacing: 0.6,
                                            color: const Color(0xFFEF4444),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : SectionHeading(row.title),
                        );
                      }
                      final contest = row as Contest;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: ContestCard(
                          key: ValueKey(contest.id),
                          contest: contest,
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppText.ui(
        size: 34,
        weight: FontWeight.w900,
        letterSpacing: -1,
        color: context.pal.onSurface,
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.platform, this.error});

  final PlatformId? platform;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final message = error ??
        (platform == null
            ? 'Pull down to refresh and fetch the latest schedule'
            : 'No upcoming contests for ${Platforms.of(platform!).name}');
    // ListView so pull-to-refresh still works on the empty state.
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const SizedBox(height: 60),
        Icon(
          Icons.calendar_today_outlined,
          size: 54,
          color: pal.onSurfaceVariant.withAlpha(77),
        ),
        const SizedBox(height: 12),
        Text(
          error != null ? "Couldn't load contests" : 'No contests found',
          textAlign: TextAlign.center,
          style: AppText.ui(
            size: 16,
            weight: FontWeight.w800,
            color: pal.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: AppText.ui(size: 13, color: pal.onSurfaceVariant),
            ),
          ),
        ),
      ],
    );
  }
}
