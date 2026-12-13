import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/skeleton.dart';
import '../../data/models/history.dart';
import '../../data/models/platform.dart';
import '../../data/models/unified_profile.dart';
import '../coach/coach_screen.dart';
import 'history_providers.dart';
import 'rating_chart.dart' show HistoryNotice;

/// "PAST CONTESTS" list (ContestHistory.tsx) fed by `/contest-history`.
class ContestHistory extends ConsumerWidget {
  const ContestHistory({super.key, required this.profile});

  final UnifiedProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final key = (platform: profile.platformId, handle: profile.username);
    final async = ref.watch(contestHistoryProvider(key));

    return async.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 18),
        child: Skeleton(height: 200, radius: 16),
      ),
      error: (e, _) => HistoryNotice(
        text: "Couldn't load contest history",
        actionLabel: 'Retry',
        onAction: () => ref.invalidate(contestHistoryProvider(key)),
      ),
      data: (entries) {
        if (entries.isEmpty) {
          return const HistoryNotice(text: 'No contests played yet');
        }
        final supportsCoach = profile.platformId == PlatformId.codeforces ||
            profile.platformId == PlatformId.atcoder ||
            profile.platformId == PlatformId.leetcode;
        void openAnalysis(ContestResult entry) {
          final cid = entry.contestId?.trim() ?? '';
          if (!supportsCoach || cid.isEmpty) return;
          HapticFeedback.lightImpact();
          final router = GoRouter.maybeOf(context);
          if (router != null) {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
            router.go(
              Uri(
                path: '/coach',
                queryParameters: {
                  'platform': profile.platformId.name,
                  'handle': profile.username,
                  'contestId': cid,
                  'contestName': entry.event,
                },
              ).toString(),
            );
          } else {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ContestCoachScreen(
                  platform: profile.platformId,
                  handle: profile.username,
                  contestId: cid,
                  contestName: entry.event,
                ),
              ),
            );
          }
        }

        return Column(
          children: [
            for (var i = 0; i < entries.length; i++)
              InkWell(
                onTap: supportsCoach && (entries[i].contestId ?? '').isNotEmpty
                    ? () => openAnalysis(entries[i])
                    : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                  decoration: BoxDecoration(
                    border: i < entries.length - 1
                        ? Border(
                            bottom: BorderSide(
                              color: pal.isDark
                                  ? const Color(0x0FFFFFFF)
                                  : const Color(0x0D000000),
                              width: 0.5,
                            ),
                          )
                        : null,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: pal.subtleFill,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          entries[i].place > 0 ? '#${entries[i].place}' : '—',
                          style: AppText.ui(
                            size: 11,
                            weight: FontWeight.w700,
                            color: pal.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entries[i].event,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.ui(
                                size: 12,
                                weight: FontWeight.w600,
                                color: pal.onSurface,
                              ),
                            ),
                            if (entries[i].date != null) ...[
                              const SizedBox(height: 1),
                              Text(
                                formatFullDate(entries[i].date!),
                                style: AppText.ui(
                                  size: 10,
                                  color: pal.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (supportsCoach &&
                          (entries[i].contestId ?? '').isNotEmpty) ...[
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => openAnalysis(entries[i]),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: pal.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.auto_awesome_rounded,
                                    size: 11, color: pal.primary),
                                const SizedBox(width: 4),
                                Text(
                                  'Analyze',
                                  style: AppText.ui(
                                    size: 10,
                                    weight: FontWeight.w700,
                                    color: pal.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 10),
                      _Delta(change: entries[i].ratingChange),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Delta extends StatelessWidget {
  const _Delta({required this.change});

  final int? change;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final c = change;
    if (c == null) {
      return Text(
        '—',
        style: AppText.ui(size: 11, weight: FontWeight.w500, color: pal.outline),
      );
    }
    final up = c >= 0;
    final color = up ? const Color(0xFF22C55E) : const Color(0xFFEF4444);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
          size: 12,
          color: color,
        ),
        const SizedBox(width: 2),
        Text(
          c > 0 ? '+$c' : '$c',
          style: AppText.ui(size: 12, weight: FontWeight.w700, color: color),
        ),
      ],
    );
  }
}
