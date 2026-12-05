import 'package:flutter/material.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/freshness_banner.dart';
import '../../core/widgets/k_widgets.dart';
import '../../data/models/platform.dart';
import '../../data/models/unified_profile.dart';
import 'contest_history.dart';
import 'rating_chart.dart';

Future<void> showProfileDetailSheet(BuildContext context, UnifiedProfile profile) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.pal.background,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.94,
    ),
    builder: (_) => ProfileDetailSheet(profile: profile),
  );
}

/// Full-screen "page sheet" with the hero, stat cards, rating graph and past
/// contests (ProfileDetailModal.tsx).
class ProfileDetailSheet extends StatelessWidget {
  const ProfileDetailSheet({super.key, required this.profile});

  final UnifiedProfile profile;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final platform = Platforms.of(profile.platformId);
    final accent = Platforms.visibleColor(profile.platformId, pal.isDark);
    final solvedOnly = profile.platformId.isSolvedOnly;
    final bottom = MediaQuery.paddingOf(context).bottom;

    Widget sectionCard(String title, Widget child) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 10),
                child: SectionHeading(title),
              ),
              KCard(
                radius: 24,
                elevated: true,
                clip: true,
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: child,
              ),
            ],
          ),
        );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              SyncedChip(
                syncedAt: profile.syncedAt ?? profile.lastUpdated,
                isStale: profile.isStale,
              ),
              CircleIconButton(
                icon: Icons.close_rounded,
                size: 38,
                iconSize: 20,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.only(bottom: bottom + 40),
            child: Column(
              children: [
                // Hero
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                  child: Column(
                    children: [
                      Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          color: accent.withAlpha(24),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(platform.icon, size: 42, color: accent),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        platform.name.toUpperCase(),
                        style: AppText.ui(
                          size: 13,
                          weight: FontWeight.w800,
                          letterSpacing: 2,
                          color: accent,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        profile.shownName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppText.ui(
                          size: 32,
                          weight: FontWeight.w900,
                          height: 38 / 32,
                          letterSpacing: -0.5,
                          color: pal.onSurface,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if ((profile.rank ?? '').isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 5),
                              decoration: BoxDecoration(
                                color: accent.withAlpha(26),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                profile.rank!,
                                style: AppText.ui(
                                  size: 12,
                                  weight: FontWeight.w700,
                                  color: accent,
                                ),
                              ),
                            ),
                          if (profile.globalRank != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 5),
                              decoration: BoxDecoration(
                                color: pal.cardBg,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: pal.outline),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.public_rounded,
                                      size: 14, color: pal.onSurfaceVariant),
                                  const SizedBox(width: 4),
                                  Text(
                                    '#${formatInt(profile.globalRank!)}',
                                    style: AppText.monoStyle(
                                      size: 12,
                                      color: pal.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Stats
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    children: [
                      KCard(
                        radius: 24,
                        elevated: true,
                        padding: const EdgeInsets.symmetric(
                            vertical: 24, horizontal: 18),
                        child: SizedBox(
                          width: double.infinity,
                          child: Column(
                            children: [
                              Text(
                                (solvedOnly ? 'Problems Solved' : 'Current Rating')
                                    .toUpperCase(),
                                style: AppText.ui(
                                  size: 12,
                                  weight: FontWeight.w800,
                                  letterSpacing: 1,
                                  color: pal.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                solvedOnly
                                    ? formatInt(profile.problemsSolved)
                                    : (profile.hasRating
                                        ? '${profile.rating}'
                                        : '—'),
                                style: AppText.monoStyle(
                                  size: 52,
                                  height: 60 / 52,
                                  letterSpacing: -1,
                                  color: accent,
                                ),
                              ),
                              if (!solvedOnly && profile.maxRating > 0)
                                Container(
                                  margin: const EdgeInsets.only(top: 8),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: accent.withAlpha(20),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    'Peak ${profile.maxRating}',
                                    style: AppText.monoStyle(
                                        size: 11, color: accent),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (!solvedOnly) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            if (profile.platformId != PlatformId.topcoder) ...[
                              Expanded(
                                child: _MiniStat(
                                  label: 'Solved',
                                  value: formatInt(profile.problemsSolved),
                                ),
                              ),
                              const SizedBox(width: 12),
                            ],
                            Expanded(
                              child: _MiniStat(
                                label: 'Contests',
                                value: formatInt(profile.totalContests),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                if (!solvedOnly) ...[
                  sectionCard('Rating History', RatingChart(profile: profile)),
                  sectionCard(
                    'Past Contests',
                    ContestHistory(profile: profile),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return KCard(
      radius: 24,
      elevated: true,
      padding: const EdgeInsets.all(18),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          children: [
            Text(
              label.toUpperCase(),
              style: AppText.ui(
                size: 11,
                weight: FontWeight.w700,
                letterSpacing: 0.5,
                color: pal.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: AppText.monoStyle(
                size: 26,
                height: 32 / 26,
                color: pal.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
