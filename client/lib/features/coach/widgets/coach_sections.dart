import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/links.dart';
import '../../../core/widgets/k_widgets.dart';
import '../../../core/widgets/scale_pressable.dart';
import '../../../data/models/coach_report.dart';
import '../../../data/models/history.dart';
import '../../../data/models/platform.dart';
import '../../profile/history_providers.dart';
import '../coach_copy.dart';
import '../coach_provider.dart';

const List<PlatformId> coachSupportedPlatforms = [
  PlatformId.codeforces,
  PlatformId.atcoder,
  PlatformId.leetcode,
];

class CoachSelectorHeader extends ConsumerWidget {
  const CoachSelectorHeader({
    super.key,
    required this.selectedPlatform,
    required this.handleController,
    required this.contestIdController,
    required this.activeHandle,
    required this.activeContestId,
    required this.showManualContestInput,
    required this.onSelectPlatform,
    required this.onSelectRecentContest,
    required this.onToggleManualInput,
    required this.onAnalyze,
    required this.isLoading,
  });

  final PlatformId selectedPlatform;
  final TextEditingController handleController;
  final TextEditingController contestIdController;
  final String activeHandle;
  final String activeContestId;
  final bool showManualContestInput;
  final ValueChanged<PlatformId> onSelectPlatform;
  final ValueChanged<ContestResult> onSelectRecentContest;
  final VoidCallback onToggleManualInput;
  final VoidCallback onAnalyze;
  final bool isLoading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final trimmedHandle = activeHandle.trim();
    final historyAsync = trimmedHandle.isNotEmpty
        ? ref.watch(
            contestHistoryProvider((
              platform: selectedPlatform,
              handle: trimmedHandle,
            )),
          )
        : null;

    final recentRated = historyAsync?.maybeWhen(
          data: (list) => list
              .where((e) => (e.contestId ?? '').trim().isNotEmpty)
              .take(6)
              .toList(),
          orElse: () => const <ContestResult>[],
        ) ??
        const <ContestResult>[];

    return KCard(
      radius: 24,
      elevated: true,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Segmented platform pills
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: pal.subtleFill,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                for (final pid in coachSupportedPlatforms)
                  Expanded(
                    child: _SegmentedPlatformPill(
                      platform: pid,
                      selected: pid == selectedPlatform,
                      onTap: () {
                        if (pid != selectedPlatform) {
                          HapticFeedback.lightImpact();
                          onSelectPlatform(pid);
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Auto-filled handle + optional manual Contest ID row
          Row(
            children: [
              Expanded(
                flex: 3,
                child: _CompactInput(
                  controller: handleController,
                  hintText: 'Your handle',
                  prefixText: '@',
                ),
              ),
              if (showManualContestInput || recentRated.isEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _CompactInput(
                    controller: contestIdController,
                    hintText: selectedPlatform == PlatformId.codeforces
                        ? 'Round ID'
                        : 'Contest ID',
                    mono: true,
                  ),
                ),
              ],
            ],
          ),

          if (recentRated.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'RECENT RATED CONTESTS',
                  style: AppText.ui(
                    size: 10,
                    weight: FontWeight.w700,
                    letterSpacing: 0.9,
                    color: pal.onSurfaceVariant,
                  ),
                ),
                GestureDetector(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onToggleManualInput();
                  },
                  child: Text(
                    showManualContestInput ? 'Hide custom ID' : 'Custom ID',
                    style: AppText.ui(
                      size: 11,
                      weight: FontWeight.w700,
                      color: pal.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: recentRated.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final item = recentRated[index];
                  final cid = item.contestId!.trim();
                  final selected = cid == activeContestId.trim();
                  final delta = item.ratingChange;
                  return ScalePressable(
                    scale: 0.95,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      onSelectRecentContest(item);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: selected ? pal.primaryContainer : pal.subtleFill,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: selected
                              ? pal.primary.withAlpha(150)
                              : pal.outlineVariant,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 140),
                            child: Text(
                              item.event,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.ui(
                                size: 12,
                                weight:
                                    selected ? FontWeight.w700 : FontWeight.w600,
                                color: selected ? pal.primary : pal.onSurface,
                              ),
                            ),
                          ),
                          if (delta != null) ...[
                            const SizedBox(width: 6),
                            Text(
                              delta >= 0 ? '+$delta' : '$delta',
                              style: AppText.monoStyle(
                                size: 11,
                                color: delta >= 0 ? pal.success : pal.error,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Glowing Primary CTA button
          ScalePressable(
            scale: 0.98,
            onTap: isLoading
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    onAnalyze();
                  },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 13),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    pal.primary,
                    Color.lerp(pal.primary, pal.info, 0.25) ?? pal.primary,
                  ],
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: pal.primary.withAlpha(pal.isDark ? 70 : 56),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: 18,
                    color: pal.onAccent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isLoading ? 'Analyzing Contest...' : 'Analyze Contest',
                    style: AppText.ui(
                      size: 14,
                      weight: FontWeight.w700,
                      color: pal.onAccent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentedPlatformPill extends StatelessWidget {
  const _SegmentedPlatformPill({
    required this.platform,
    required this.selected,
    required this.onTap,
  });

  final PlatformId platform;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final info = Platforms.of(platform);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? pal.cardBg : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Color.fromRGBO(0, 0, 0, pal.isDark ? 0.28 : 0.06),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Text(
          info.name,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.ui(
            size: 12,
            weight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? pal.onSurface : pal.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _CompactInput extends StatelessWidget {
  const _CompactInput({
    required this.controller,
    required this.hintText,
    this.prefixText,
    this.mono = false,
  });

  final TextEditingController controller;
  final String hintText;
  final String? prefixText;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return TextField(
      controller: controller,
      style: mono
          ? AppText.monoStyle(size: 13, color: pal.onSurface)
          : AppText.ui(
              size: 13,
              weight: FontWeight.w600,
              color: pal.onSurface,
            ),
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        hintText: hintText,
        hintStyle: AppText.ui(size: 13, color: pal.textMuted),
        prefixText: prefixText,
        prefixStyle: AppText.monoStyle(size: 13, color: pal.onSurfaceVariant),
        filled: true,
        fillColor: pal.subtleFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: pal.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: pal.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: pal.primary, width: 1.5),
        ),
      ),
    );
  }
}

class HeroInsightCard extends StatelessWidget {
  const HeroInsightCard({
    super.key,
    required this.report,
    this.onRefresh,
  });

  final ContestCoachReport report;
  final VoidCallback? onRefresh;

  String _formatSyncAge(DateTime createdAt) {
    final diff = DateTime.now().toUtc().difference(createdAt.toUtc());
    if (diff.inMinutes < 1) return 'Synced just now';
    if (diff.inMinutes < 60) return 'Synced ${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Synced ${diff.inHours}h ago';
    return 'Synced ${diff.inDays}d ago';
  }

  ({String label, Color fg, Color bg}) _trendStyle(
    AppPalette pal,
    String tier,
  ) {
    return switch (tier) {
      'Exceptional' => (
          label: '★ Exceptional',
          fg: pal.success,
          bg: pal.success.withAlpha(pal.isDark ? 40 : 28),
        ),
      'Better than last round' => (
          label: '↗ Better than last round',
          fg: pal.success,
          bg: pal.success.withAlpha(pal.isDark ? 34 : 22),
        ),
      'Slightly lagged' => (
          label: '↘ Slightly lagged',
          fg: pal.warning,
          bg: pal.warning.withAlpha(pal.isDark ? 40 : 28),
        ),
      'First round' => (
          label: '★ First round',
          fg: pal.info,
          bg: pal.info.withAlpha(pal.isDark ? 36 : 24),
        ),
      _ => (
          label: '• On par',
          fg: pal.primary,
          bg: pal.primaryContainer,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final m = report.metrics;
    final trend = m.performanceTrend;
    final timeHighlight = humanTimeLossHighlight(m);

    final stats = <({String label, String value, Color accent})>[];
    if (m.totalProblems > 0) {
      stats.add((
        label: 'Solved',
        value: '${m.solvedCount} / ${m.totalProblems}',
        accent: m.solvedCount > 0 ? pal.success : pal.warning,
      ));
    }
    if (m.attemptedCount > 0 && m.solveAccuracyPct != null) {
      stats.add((
        label: 'Accuracy',
        value:
            '${m.solvedCount} / ${m.attemptedCount} attempted (${m.solveAccuracyPct!.round()}%)',
        accent: m.solveAccuracyPct! >= 65 ? pal.success : pal.info,
      ));
    }
    if (m.wrongSubmissions > 0 ||
        m.totalPenaltyMinutesLost > 0 ||
        m.problemBreakdown.isNotEmpty) {
      final waNoun = m.wrongSubmissions == 1 ? 'WA' : 'WAs';
      stats.add((
        label: 'Wrong & Penalty',
        value: '${m.wrongSubmissions} $waNoun • ${m.totalPenaltyMinutesLost}m',
        accent: m.totalPenaltyMinutesLost > 0 ? pal.warning : pal.success,
      ));
    }
    if (m.timeToFirstAcMinutes != null) {
      final firstStr = '${m.timeToFirstAcMinutes!.round()}m';
      final lastStr = m.lastAcMinutes != null
          ? (m.contestDurationMinutes != null
              ? ' • Last AC ${m.lastAcMinutes!.round()}m / ${m.contestDurationMinutes}m'
              : (m.lastAcMinutes != m.timeToFirstAcMinutes
                  ? ' • Last AC ${m.lastAcMinutes!.round()}m'
                  : ''))
          : '';
      stats.add((
        label: 'Contest Clock',
        value: 'First AC $firstStr$lastStr',
        accent: pal.info,
      ));
    } else if (m.contestDurationMinutes != null ||
        (m.totalProblems > 0 && m.solvedCount == 0)) {
      stats.add((
        label: 'Contest Clock',
        value: m.contestDurationMinutes != null
            ? 'No AC yet / ${m.contestDurationMinutes}m'
            : 'No AC yet',
        accent: pal.warning,
      ));
    }

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            pal.primary.withAlpha(pal.isDark ? 95 : 70),
            pal.primaryContainer.withAlpha(pal.isDark ? 120 : 160),
            pal.outline,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: pal.primary.withAlpha(pal.isDark ? 36 : 24),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.all(1.5),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26.5),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(pal.cardBg, pal.primaryContainer, pal.isDark ? 0.36 : 0.42)!,
              pal.cardBg,
            ],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (report.provider != 'deterministic') ...[
                  _MetaPill(
                    label: report.provider.toUpperCase(),
                    icon: Icons.auto_awesome_rounded,
                    fg: pal.primary,
                    bg: pal.primaryContainer,
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  '@${report.handle}',
                  style: AppText.monoStyle(
                    size: 11,
                    color: pal.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                _MetaPill(
                  label: report.cached
                      ? 'Saved offline'
                      : _formatSyncAge(report.createdAt),
                  icon: report.cached
                      ? Icons.offline_pin_rounded
                      : Icons.cloud_done_outlined,
                  fg: report.cached ? pal.success : pal.onSurfaceVariant,
                  bg: report.cached
                      ? pal.success.withAlpha(pal.isDark ? 32 : 20)
                      : pal.subtleFill,
                ),
                if (onRefresh != null) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Refresh analysis',
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      onRefresh!();
                    },
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    icon: Icon(
                      Icons.refresh_rounded,
                      size: 16,
                      color: pal.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Text(
              report.headline,
              style: AppText.ui(
                size: 20,
                weight: FontWeight.w700,
                height: 26 / 20,
                letterSpacing: -0.4,
                color: pal.onSurface,
              ),
            ),
            if (trend != null) ...[
              const SizedBox(height: 10),
              Builder(
                builder: (context) {
                  final style = _trendStyle(pal, trend.tier);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: style.bg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          style.label,
                          style: AppText.ui(
                            size: 11,
                            weight: FontWeight.w700,
                            color: style.fg,
                          ),
                        ),
                      ),
                      if (trend.summary.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          trend.summary,
                          style: AppText.ui(
                            size: 12,
                            weight: FontWeight.w600,
                            color: pal.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
            if (stats.isNotEmpty) ...[
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final itemWidth = (constraints.maxWidth - 8) / 2;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final stat in stats)
                        SizedBox(
                          width: itemWidth,
                          child: _GlassStatChip(
                            label: stat.label,
                            value: stat.value,
                            accent: stat.accent,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: pal.isDark
                    ? const Color(0x14FFFFFF)
                    : const Color(0x88FFFFFF),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: pal.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    report.rankCostAnalysis,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.ui(
                      size: 13,
                      weight: FontWeight.w500,
                      height: 19 / 13,
                      color: pal.onSurface,
                    ),
                  ),
                  if (timeHighlight != null &&
                      !report.rankCostAnalysis.contains(timeHighlight)) ...[
                    const SizedBox(height: 6),
                    Text(
                      timeHighlight,
                      style: AppText.ui(
                        size: 12,
                        weight: FontWeight.w700,
                        color: pal.warning,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GlassStatChip extends StatelessWidget {
  const _GlassStatChip({
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(
        color: pal.isDark ? const Color(0x1AFFFFFF) : const Color(0xA6FFFFFF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: pal.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.ui(
                    size: 10,
                    weight: FontWeight.w700,
                    color: pal.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppText.monoStyle(
              size: 14,
              color: pal.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({
    required this.label,
    required this.icon,
    required this.fg,
    required this.bg,
  });

  final String label;
  final IconData icon;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: AppText.ui(
              size: 10,
              weight: FontWeight.w700,
              letterSpacing: 0.2,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class StrengthsAndFocusSection extends StatelessWidget {
  const StrengthsAndFocusSection({super.key, required this.metrics});

  final ContestAutopsyMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final insights = buildContestBreakdownInsights(metrics);
    if (insights.isEmpty) {
      return const SizedBox.shrink();
    }

    const emerald = Color(0xFF10B981);
    const amberCoral = Color(0xFFF97316);
    final showClicking =
        insights.acceptedChips.isNotEmpty || insights.strengths.isNotEmpty;
    final showLevelUp = insights.failedAttempted.isNotEmpty ||
        insights.missedUnsolved.isNotEmpty ||
        insights.focusAreas.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: 10),
          child: SectionHeading('Your Strengths & Focus Areas'),
        ),
        if (showClicking) ...[
          _TopicCalloutCard(
            title: "What's Clicking",
            subtitle: 'Accepted problems in this round & strongest topics',
            accent: pal.isDark ? pal.success : emerald,
            icon: Icons.bolt_rounded,
            acceptedChips: insights.acceptedChips,
            items: insights.strengths,
          ),
          if (showLevelUp) const SizedBox(height: 12),
        ],
        if (showLevelUp)
          _TopicCalloutCard(
            title: 'Where to Level Up',
            subtitle: 'Attempted fails & missed problems holding back rank',
            accent: pal.isDark ? pal.warning : amberCoral,
            icon: Icons.track_changes_rounded,
            failedAttempted: insights.failedAttempted,
            missedUnsolved: insights.missedUnsolved,
            items: insights.focusAreas,
          ),
      ],
    );
  }
}

class _TopicCalloutCard extends StatelessWidget {
  const _TopicCalloutCard({
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.icon,
    required this.items,
    this.acceptedChips = const [],
    this.failedAttempted = const [],
    this.missedUnsolved = const [],
  });

  final String title;
  final String subtitle;
  final Color accent;
  final IconData icon;
  final List<TopicInsight> items;
  final List<AcceptedContestChipData> acceptedChips;
  final List<ContestGapCalloutData> failedAttempted;
  final List<ContestGapCalloutData> missedUnsolved;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return KCard(
      radius: 22,
      elevated: true,
      borderColor: accent.withAlpha(pal.isDark ? 90 : 75),
      color: Color.lerp(pal.cardBg, accent, pal.isDark ? 0.08 : 0.04),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accent.withAlpha(pal.isDark ? 42 : 28),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppText.ui(
                        size: 15,
                        weight: FontWeight.w700,
                        color: pal.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: AppText.ui(
                        size: 11,
                        weight: FontWeight.w500,
                        color: pal.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (acceptedChips.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final chip in acceptedChips)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withAlpha(pal.isDark ? 34 : 22),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: accent.withAlpha(pal.isDark ? 80 : 60),
                      ),
                    ),
                    child: Text(
                      chip.summary,
                      style: AppText.monoStyle(
                        size: 11,
                        color: accent,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (failedAttempted.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'ATTEMPTED BUT FAILED',
              style: AppText.ui(
                size: 10,
                weight: FontWeight.w700,
                letterSpacing: 0.8,
                color: pal.error,
              ),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < failedAttempted.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              _ContestGapRow(item: failedAttempted[i], accent: pal.error),
            ],
          ],
          if (missedUnsolved.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'MISSED / NEXT UNSOLVED',
              style: AppText.ui(
                size: 10,
                weight: FontWeight.w700,
                letterSpacing: 0.8,
                color: pal.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < missedUnsolved.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              _ContestGapRow(item: missedUnsolved[i], accent: accent),
            ],
          ],
          if (items.isNotEmpty) ...[
            const SizedBox(height: 14),
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: 14),
              _TopicMasteryBarRow(item: items[i], accent: accent),
            ],
          ],
        ],
      ),
    );
  }
}

class _ContestGapRow extends StatelessWidget {
  const _ContestGapRow({required this.item, required this.accent});

  final ContestGapCalloutData item;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: pal.subtleFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withAlpha(65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: accent.withAlpha(pal.isDark ? 36 : 22),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              item.badgeLabel,
              style: AppText.monoStyle(size: 10, color: accent),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            item.detail,
            style: AppText.ui(
              size: 12,
              weight: FontWeight.w600,
              color: pal.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _TopicMasteryBarRow extends StatelessWidget {
  const _TopicMasteryBarRow({required this.item, required this.accent});

  final TopicInsight item;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                item.displayName,
                style: AppText.ui(
                  size: 13,
                  weight: FontWeight.w700,
                  color: pal.onSurface,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: accent.withAlpha(pal.isDark ? 36 : 24),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                item.tierLabel,
                style: AppText.ui(
                  size: 10,
                  weight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${item.accuracyPct.round()}%',
              style: AppText.monoStyle(size: 12, color: pal.onSurface),
            ),
          ],
        ),
        const SizedBox(height: 7),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: Container(
            height: 7,
            width: double.infinity,
            color: pal.track,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: item.fraction),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: value.clamp(0.04, 1.0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          item.insight,
          style: AppText.ui(
            size: 12,
            weight: FontWeight.w500,
            color: pal.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class UpsolveQuestsSection extends ConsumerWidget {
  const UpsolveQuestsSection({super.key, required this.report});

  final ContestCoachReport report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final masteredSet = ref.watch(upsolveQuestsProvider);

    final quests = <({RecommendedProblem problem, bool isPriority})>[];
    final seenIds = <String>{};

    if (report.immediateUpsolve != null) {
      quests.add((problem: report.immediateUpsolve!, isPriority: true));
      seenIds.add(report.immediateUpsolve!.problemId.trim().toUpperCase());
    }
    for (final rec in report.recommendedProblems) {
      final norm = rec.problemId.trim().toUpperCase();
      if (seenIds.add(norm)) {
        quests.add((problem: rec, isPriority: false));
      }
    }

    if (quests.isEmpty) return const SizedBox.shrink();

    final completedCount = quests
        .where(
          (q) => masteredSet.contains(
            upsolveQuestKey(report.platformId, q.problem.problemId),
          ),
        )
        .length;
    final progress = completedCount / quests.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SectionHeading('Upsolve Quests'),
              Text(
                '$completedCount of ${quests.length} mastered',
                style: AppText.ui(
                  size: 12,
                  weight: FontWeight.w700,
                  color: completedCount == quests.length
                      ? pal.success
                      : pal.primary,
                ),
              ),
            ],
          ),
        ),
        KCard(
          radius: 22,
          elevated: true,
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  height: 7,
                  width: double.infinity,
                  color: pal.track,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: progress),
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, _) => FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: value.clamp(0.0, 1.0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: completedCount == quests.length
                              ? pal.success
                              : pal.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < quests.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _QuestCard(
                  platform: report.platformId,
                  problem: quests[i].problem,
                  isPriority: quests[i].isPriority,
                  mastered: masteredSet.contains(
                    upsolveQuestKey(
                      report.platformId,
                      quests[i].problem.problemId,
                    ),
                  ),
                  onToggleMastered: () {
                    HapticFeedback.lightImpact();
                    ref
                        .read(upsolveQuestsProvider.notifier)
                        .toggle(report.platformId, quests[i].problem.problemId);
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _QuestCard extends StatelessWidget {
  const _QuestCard({
    required this.platform,
    required this.problem,
    required this.isPriority,
    required this.mastered,
    required this.onToggleMastered,
  });

  final PlatformId platform;
  final RecommendedProblem problem;
  final bool isPriority;
  final bool mastered;
  final VoidCallback onToggleMastered;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final badgeColors = ratingBadgeColors(problem.rating, pal.isDark);

    return ScalePressable(
      scale: 0.985,
      onTap: () {
        HapticFeedback.lightImpact();
        openUrl(problem.url);
      },
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 220),
        opacity: mastered ? 0.65 : 1.0,
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: isPriority && !mastered
                ? pal.primaryContainer.withAlpha(pal.isDark ? 95 : 130)
                : pal.subtleFill,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isPriority && !mastered
                  ? pal.primary.withAlpha(90)
                  : pal.outlineVariant,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onToggleMastered,
                child: Padding(
                  padding: const EdgeInsets.only(top: 2, right: 12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: mastered ? pal.success : Colors.transparent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: mastered ? pal.success : pal.outline,
                        width: 1.8,
                      ),
                    ),
                    child: mastered
                        ? Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: pal.onAccent,
                          )
                        : null,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          problem.problemId,
                          style: AppText.monoStyle(
                            size: 12,
                            color: pal.primary,
                          ),
                        ),
                        if (problem.rating != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: badgeColors.bg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${problem.rating}',
                              style: AppText.monoStyle(
                                size: 10,
                                color: badgeColors.fg,
                              ),
                            ),
                          ),
                        if (isPriority)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: pal.primary,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Finish the One That Got Away',
                              style: AppText.ui(
                                size: 10,
                                weight: FontWeight.w700,
                                color: pal.onAccent,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 200),
                      style: AppText.ui(
                        size: 14,
                        weight: FontWeight.w700,
                        color: pal.onSurface,
                      ).copyWith(
                        decoration:
                            mastered ? TextDecoration.lineThrough : null,
                      ),
                      child: Text(problem.name),
                    ),
                    if (problem.reason.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        problem.reason,
                        style: AppText.ui(
                          size: 12,
                          weight: FontWeight.w500,
                          color: pal.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (problem.tags.isNotEmpty) ...[
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final tag in problem.tags.take(3))
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: pal.cardBg,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: pal.outlineVariant),
                              ),
                              child: Text(
                                formatCoachTopicName(tag),
                                style: AppText.ui(
                                  size: 10,
                                  weight: FontWeight.w600,
                                  color: pal.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.open_in_new_rounded,
                  size: 17,
                  color: pal.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SevenDayRoadmapSection extends StatelessWidget {
  const SevenDayRoadmapSection({super.key, required this.items});

  final List<String> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final steps = [
      for (var i = 0; i < items.length; i++) parseRoadmapStep(i, items[i]),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: 10),
          child: SectionHeading('7-Day Roadmap'),
        ),
        KCard(
          radius: 22,
          elevated: true,
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
          child: Column(
            children: [
              for (var i = 0; i < steps.length; i++)
                _RoadmapTimelineRow(
                  step: steps[i],
                  isFirst: i == 0,
                  isLast: i == steps.length - 1,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RoadmapTimelineRow extends StatelessWidget {
  const _RoadmapTimelineRow({
    required this.step,
    required this.isFirst,
    required this.isLast,
  });

  final RoadmapStep step;
  final bool isFirst;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 34,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isFirst ? pal.primary : pal.primaryContainer,
                    shape: BoxShape.circle,
                    boxShadow: isFirst
                        ? [
                            BoxShadow(
                              color: pal.primary.withAlpha(80),
                              blurRadius: 10,
                              spreadRadius: 1,
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    '${step.dayNumber}',
                    style: AppText.monoStyle(
                      size: 12,
                      color: isFirst ? pal.onAccent : pal.primary,
                    ),
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            pal.primary.withAlpha(110),
                            pal.outline,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 16, top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'DAY ${step.dayNumber}',
                        style: AppText.monoStyle(
                          size: 10,
                          color: pal.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          step.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.ui(
                            size: 14,
                            weight: FontWeight.w700,
                            color: pal.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    step.detail,
                    style: AppText.ui(
                      size: 13,
                      weight: FontWeight.w500,
                      height: 19 / 13,
                      color: pal.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SteppedLoadingCard extends StatefulWidget {
  const SteppedLoadingCard({super.key});

  @override
  State<SteppedLoadingCard> createState() => _SteppedLoadingCardState();
}

class _SteppedLoadingCardState extends State<SteppedLoadingCard>
    with TickerProviderStateMixin {
  static const _steps = [
    (
      title: 'Fetching contest submissions...',
      subtitle: 'Reading verdicts, timestamps, and rating history',
      icon: Icons.cloud_download_outlined,
    ),
    (
      title: 'Analyzing penalty & weak topics...',
      subtitle: 'Checking wrong attempts and missed problems',
      icon: Icons.insights_rounded,
    ),
    (
      title: 'Building your 7-day roadmap...',
      subtitle: 'Picking rating-matched quests and timed drills',
      icon: Icons.auto_awesome_rounded,
    ),
  ];

  late final AnimationController _stepController;
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _stepController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..forward();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _stepController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return AnimatedBuilder(
      animation: Listenable.merge([_stepController, _pulseController]),
      builder: (context, _) {
        final rawStep = (_stepController.value * _steps.length).floor();
        final activeIndex = rawStep.clamp(0, _steps.length - 1);
        final current = _steps[activeIndex];
        final pulse = _pulseController.value;

        return KCard(
          radius: 24,
          elevated: true,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: Color.lerp(
                        pal.primaryContainer,
                        pal.primary.withAlpha(70),
                        pulse,
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(current.icon, size: 22, color: pal.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          current.title,
                          style: AppText.ui(
                            size: 15,
                            weight: FontWeight.w700,
                            color: pal.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          current.subtitle,
                          style: AppText.ui(
                            size: 12,
                            weight: FontWeight.w500,
                            color: pal.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  minHeight: 5,
                  value: (0.18 + _stepController.value * 0.72 + pulse * 0.08)
                      .clamp(0.15, 0.98),
                  backgroundColor: pal.track,
                  valueColor: AlwaysStoppedAnimation<Color>(pal.primary),
                ),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < _steps.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      i < activeIndex
                          ? Icons.check_circle_rounded
                          : i == activeIndex
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_unchecked_rounded,
                      size: 16,
                      color: i <= activeIndex ? pal.primary : pal.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _steps[i].title,
                      style: AppText.ui(
                        size: 12,
                        weight: i == activeIndex
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: i <= activeIndex
                            ? pal.onSurface
                            : pal.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class CoachErrorCard extends StatelessWidget {
  const CoachErrorCard({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return KCard(
      radius: 24,
      elevated: true,
      padding: const EdgeInsets.all(22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: pal.error.withAlpha(24),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.cloud_off_rounded, size: 24, color: pal.error),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: AppText.ui(
              size: 14,
              weight: FontWeight.w700,
              color: pal.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'If our analysis engine is waking up, give it one more tap.',
            textAlign: TextAlign.center,
            style: AppText.ui(
              size: 12,
              weight: FontWeight.w500,
              color: pal.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          AccentPillButton(
            label: 'Retry',
            icon: Icons.refresh_rounded,
            onTap: onRetry,
          ),
        ],
      ),
    );
  }
}
