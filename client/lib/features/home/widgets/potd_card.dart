import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/links.dart';
import '../../../core/widgets/k_widgets.dart';
import '../../../core/widgets/scale_pressable.dart';
import '../../../core/widgets/skeleton.dart';
import '../potd_provider.dart';

/// Difficulty chip colours (index.tsx `getDifficultyTheme`).
({Color bg, Color text}) difficultyColors(String? difficulty, bool dark) {
  final d = (difficulty ?? '').toLowerCase();
  if (d.contains('easy') || d.contains('basic') || d.contains('school')) {
    return (
      bg: dark ? const Color(0x2634D399) : const Color(0xFFD1FAE5),
      text: dark ? const Color(0xFF34D399) : const Color(0xFF065F46),
    );
  }
  if (d.contains('medium') || d.contains('intermediate')) {
    return (
      bg: dark ? const Color(0x26FBBF24) : const Color(0xFFFEF3C7),
      text: dark ? const Color(0xFFFBBF24) : const Color(0xFF92400E),
    );
  }
  if (d.contains('hard') || d.contains('advanced')) {
    return (
      bg: dark ? const Color(0x26F87171) : const Color(0xFFFEE2E2),
      text: dark ? const Color(0xFFF87171) : const Color(0xFF991B1B),
    );
  }
  return (
    bg: dark ? const Color(0x2694A3B8) : const Color(0xFFF1F5F9),
    text: dark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
  );
}

/// "DAILY CHALLENGE" LeetCode problem-of-the-day card.
class PotdCard extends ConsumerWidget {
  const PotdCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final potd = ref.watch(potdProvider);
    final lc = potd.leetcode;
    final diff = difficultyColors(lc?.difficulty, pal.isDark);
    const lcColor = Color(0xFFFFA116);

    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: SectionHeading('Daily Challenge'),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
            child: ScalePressable(
              onTap: lc == null ? null : () => openUrl(lc.url),
              child: KCard(
                radius: 28,
                clip: true,
                child: potd.isLoading && lc == null
                    ? const Padding(
                        padding: EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Skeleton(width: 240, height: 18),
                            SizedBox(height: 8),
                            Skeleton(width: 110, height: 14),
                          ],
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: const BoxDecoration(
                                color: Color(0x20FFA116),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.data_object_rounded,
                                  size: 22, color: lcColor),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        'LEETCODE DAILY',
                                        style: AppText.ui(
                                          size: 10,
                                          weight: FontWeight.w700,
                                          letterSpacing: 0.5,
                                          color: pal.onSurfaceVariant,
                                        ),
                                      ),
                                      if (lc != null &&
                                          lc.difficulty.isNotEmpty) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: diff.bg,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            lc.difficulty,
                                            style: AppText.ui(
                                              size: 9,
                                              weight: FontWeight.w700,
                                              letterSpacing: 0.4,
                                              color: diff.text,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    lc?.title ?? 'Problem of the Day',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.ui(
                                      size: 15,
                                      weight: FontWeight.w700,
                                      height: 20 / 15,
                                      color: pal.onSurface,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            AccentPillButton(
                              label: 'Solve',
                              icon: Icons.arrow_forward_rounded,
                              onTap: lc == null ? null : () => openUrl(lc.url),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
