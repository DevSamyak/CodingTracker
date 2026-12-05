import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/haptics.dart';
import '../../../core/widgets/dialog_shell.dart';
import '../../../core/widgets/k_widgets.dart';
import '../../../core/widgets/scale_pressable.dart';
import '../streak_provider.dart';

const List<int> _goalOptions = [1, 2, 3, 5];

/// Streak + daily goal card (DailyGoalCard.tsx).
class DailyGoalCard extends ConsumerWidget {
  const DailyGoalCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final streak = ref.watch(streakProvider);

    final today = streak.todaySolved;
    final goal = streak.dailyGoal;
    final ratio = (today / (goal < 1 ? 1 : goal)).clamp(0.0, 1.0);
    final met = today >= goal;
    final hasStreak = streak.currentStreak > 0;
    const amber = Color(0xFFF59E0B);
    const green = Color(0xFF10B981);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: KCard(
        radius: 16,
        padding: const EdgeInsets.all(14),
        borderColor: met ? const Color(0x66F59E0B) : pal.outline,
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: hasStreak
                            ? (pal.isDark
                                ? const Color(0x33F59E0B)
                                : const Color(0xFFFEF3C7))
                            : (pal.isDark
                                ? const Color(0x0FFFFFFF)
                                : const Color(0xFFF1F5F9)),
                      ),
                      child: Icon(
                        Icons.local_fire_department_rounded,
                        size: 22,
                        color: hasStreak ? amber : pal.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              '${streak.currentStreak}',
                              style: AppText.monoStyle(
                                size: 20,
                                color: hasStreak
                                    ? (pal.isDark
                                        ? const Color(0xFFFBBF24)
                                        : const Color(0xFFD97706))
                                    : pal.onSurface,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              streak.currentStreak == 1
                                  ? 'day streak'
                                  : 'days streak',
                              style: AppText.ui(
                                size: 13,
                                weight: FontWeight.w700,
                                color: pal.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Best: ${streak.bestStreak} ${streak.bestStreak == 1 ? "day" : "days"}',
                          style: AppText.ui(
                            size: 11,
                            weight: FontWeight.w600,
                            color: pal.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                ScalePressable(
                  scale: 0.94,
                  onTap: () => _showGoalDialog(context, ref),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: pal.subtleFill,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: pal.outline),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.track_changes_rounded, size: 14, color: pal.primary),
                        const SizedBox(width: 4),
                        Text(
                          'Goal: $goal/day',
                          style: AppText.ui(
                            size: 11,
                            weight: FontWeight.w700,
                            color: pal.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text.rich(
                  TextSpan(
                    style: AppText.ui(
                      size: 12,
                      weight: FontWeight.w600,
                      color: pal.onSurface,
                    ),
                    children: [
                      const TextSpan(text: 'Today: '),
                      TextSpan(
                        text: '$today',
                        style: AppText.monoStyle(
                          size: 12,
                          color: met ? green : pal.primary,
                        ),
                      ),
                      TextSpan(text: ' / $goal solved'),
                    ],
                  ),
                ),
                if (met)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded, size: 14, color: green),
                      const SizedBox(width: 3),
                      Text(
                        'Goal Met!',
                        style: AppText.ui(
                          size: 11,
                          weight: FontWeight.w800,
                          color: green,
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    '${goal - today} left',
                    style: AppText.ui(
                      size: 11,
                      weight: FontWeight.w600,
                      color: pal.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Container(
                height: 7,
                width: double.infinity,
                color: pal.track,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: ratio,
                  child: Container(
                    decoration: BoxDecoration(
                      color: met ? green : (hasStreak ? amber : pal.primary),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.only(top: 8),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: pal.isDark
                        ? const Color(0x0FFFFFFF)
                        : const Color(0x0D000000),
                  ),
                ),
              ),
              child: Align(
                alignment: Alignment.centerRight,
                child: ScalePressable(
                  haptic: HapticKind.medium,
                  scale: 0.97,
                  onTap: () => ref.read(streakProvider.notifier).recordManualSolve(),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: pal.faintFill,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_circle_outline_rounded,
                            size: 15, color: pal.primary),
                        const SizedBox(width: 6),
                        Text(
                          '+1 Log Practice Solve',
                          style: AppText.ui(
                            size: 11,
                            weight: FontWeight.w700,
                            color: pal.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showGoalDialog(BuildContext context, WidgetRef ref) {
    showKronoDialog<void>(
      context: context,
      radius: 20,
      maxWidth: 340,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final pal = ctx.pal;
          final goal = ref.watch(streakProvider).dailyGoal;
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Set Daily Practice Target',
                  style: AppText.ui(
                    size: 17,
                    weight: FontWeight.w800,
                    color: pal.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Choose how many problems you aim to solve each day across all platforms.',
                  style: AppText.ui(
                    size: 12,
                    height: 17 / 12,
                    color: pal.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    for (final n in _goalOptions)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: ScalePressable(
                            scale: 0.95,
                            onTap: () {
                              ref.read(streakProvider.notifier).setDailyGoal(n);
                              Navigator.of(ctx).pop();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              decoration: BoxDecoration(
                                color: goal == n ? pal.primary : pal.subtleFill,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: goal == n ? pal.primary : pal.outline,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    '$n',
                                    style: AppText.monoStyle(
                                      size: 18,
                                      color: goal == n
                                          ? pal.onAccent
                                          : pal.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    (n == 1 ? 'problem' : 'problems')
                                        .toUpperCase(),
                                    style: AppText.ui(
                                      size: 9,
                                      weight: FontWeight.w700,
                                      color: goal == n
                                          ? pal.onAccent
                                          : pal.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Align(
                  child: GestureDetector(
                    onTap: () => Navigator.of(ctx).pop(),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                      child: Text(
                        'Done',
                        style: AppText.ui(
                          size: 14,
                          weight: FontWeight.w700,
                          color: pal.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
