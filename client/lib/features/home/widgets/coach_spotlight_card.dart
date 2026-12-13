import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/widgets/scale_pressable.dart';
import '../../../data/models/platform.dart';
import '../../coach/coach_provider.dart';

/// Home spotlight entry point opening `/coach` with the latest analysis or CTA.
class CoachSpotlightCard extends ConsumerWidget {
  const CoachSpotlightCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final latest = ref.watch(latestCoachSummaryProvider);

    void openCoach() {
      HapticFeedback.lightImpact();
      if (latest != null) {
        context.go(
          Uri(
            path: '/coach',
            queryParameters: {
              'platform': latest.platformId.name,
              'handle': latest.handle,
              'contestId': latest.contestId,
              'contestName': latest.contestName,
            },
          ).toString(),
        );
      } else {
        context.go('/coach');
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      child: ScalePressable(
        scale: 0.985,
        onTap: openCoach,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                pal.primary.withAlpha(pal.isDark ? 90 : 65),
                pal.primaryContainer.withAlpha(pal.isDark ? 115 : 155),
                pal.outline,
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: pal.primary.withAlpha(pal.isDark ? 32 : 20),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          padding: const EdgeInsets.all(1.3),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22.7),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(
                    pal.cardBg,
                    pal.primaryContainer,
                    pal.isDark ? 0.34 : 0.42,
                  )!,
                  pal.cardBg,
                ],
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: pal.primary.withAlpha(pal.isDark ? 38 : 26),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(
                    Icons.insights_rounded,
                    size: 24,
                    color: pal.primary,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Contest Analysis',
                            style: AppText.ui(
                              size: 11,
                              weight: FontWeight.w700,
                              letterSpacing: 0.6,
                              color: pal.primary,
                            ),
                          ),
                          if (latest != null && latest.platformId != PlatformId.leetcode && latest.totalProblems > 0) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: pal.subtleFill,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${latest.solvedCount}/${latest.totalProblems} solved',
                                style: AppText.monoStyle(
                                  size: 10,
                                  color: pal.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        latest != null
                            ? latest.headline
                            : 'Analyze your latest contest',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.ui(
                          size: 15,
                          weight: FontWeight.w700,
                          height: 20 / 15,
                          color: pal.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        latest != null
                            ? '${latest.contestName} · Tap for your 7-day plan'
                            : 'Spot where minutes slipped and get your 7-day plan',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.ui(
                          size: 12,
                          weight: FontWeight.w500,
                          color: pal.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: pal.primary,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.arrow_forward_rounded,
                    size: 17,
                    color: pal.onAccent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
