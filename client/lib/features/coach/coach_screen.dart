import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/widgets/k_widgets.dart';
import '../../data/api/api_exception.dart';
import '../../data/models/coach_report.dart';
import '../../data/models/history.dart';
import '../../data/models/platform.dart';
import '../profile/history_providers.dart';
import '../profile/profiles_provider.dart';
import 'coach_copy.dart';
import 'coach_provider.dart';
import 'widgets/coach_sections.dart';

/// Post-contest human mentor analysis, strengths breakdown, upsolve quests & 7-day plan.
class ContestCoachScreen extends ConsumerStatefulWidget {
  const ContestCoachScreen({
    super.key,
    this.platform = PlatformId.codeforces,
    this.handle = '',
    this.contestId = '',
    this.contestName,
  });

  final PlatformId platform;
  final String handle;
  final String contestId;
  final String? contestName;

  @override
  ConsumerState<ContestCoachScreen> createState() => _ContestCoachScreenState();
}

class _ContestCoachScreenState extends ConsumerState<ContestCoachScreen> {
  late PlatformId _platform;
  late final TextEditingController _handleController;
  late final TextEditingController _contestIdController;
  String? _contestTitleOverride;
  bool _showManualContestInput = false;
  String? _validationHint;

  @override
  void initState() {
    super.initState();
    _handleController = TextEditingController();
    _contestIdController = TextEditingController();
    _initFromWidgetOrStore(initial: true);
  }

  void _editInput({required bool handleChanged}) {
    ref.read(coachAnalysisProvider.notifier).resetToIdle();
    setState(() {
      if (!handleChanged) _showManualContestInput = true;
      if (handleChanged && !_showManualContestInput) {
        _contestIdController.clear();
      }
      _contestTitleOverride = null;
      _validationHint = null;
    });
  }

  void _initFromWidgetOrStore({bool initial = false}) {
    final store = ref.read(localStoreProvider);
    final latest = ref.read(latestCoachSummaryProvider);

    final widgetHandle = widget.handle.trim();
    final widgetContestId = widget.contestId.trim();

    if (widgetHandle.isNotEmpty && widgetContestId.isNotEmpty) {
      _platform = coachSupportedPlatforms.contains(widget.platform)
          ? widget.platform
          : PlatformId.codeforces;
      _handleController.text = widgetHandle;
      _contestIdController.text = widgetContestId;
      _contestTitleOverride = widget.contestName;
      _validationHint = null;
      return;
    }

    if (!initial) return;

    if (widgetHandle.isEmpty &&
        latest != null &&
        coachSupportedPlatforms.contains(latest.platformId)) {
      _platform = latest.platformId;
      _handleController.text = latest.handle;
      _contestIdController.text = latest.contestId;
      _contestTitleOverride = latest.contestName;
      return;
    }

    // Pick the first connected supported profile, otherwise Codeforces.
    PlatformId initialPlatform =
        coachSupportedPlatforms.contains(widget.platform)
            ? widget.platform
            : PlatformId.codeforces;
    String initialHandle = widgetHandle;

    if (initialHandle.isEmpty) {
      final profiles = store.getProfiles();
      for (final p in profiles) {
        if (coachSupportedPlatforms.contains(p.platformId) &&
            p.username.trim().isNotEmpty) {
          initialPlatform = p.platformId;
          initialHandle = p.username.trim();
          break;
        }
      }
      if (initialHandle.isEmpty) {
        initialHandle = getSavedCoachHandle(store, initialPlatform) ?? '';
      }
    }

    _platform = initialPlatform;
    _handleController.text = initialHandle;
    _contestIdController.text = widgetContestId;
    _contestTitleOverride = widget.contestName;
  }

  @override
  void didUpdateWidget(covariant ContestCoachScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.platform != widget.platform ||
        oldWidget.handle != widget.handle ||
        oldWidget.contestId != widget.contestId ||
        oldWidget.contestName != widget.contestName;
    if (changed &&
        widget.handle.trim().isNotEmpty &&
        widget.contestId.trim().isNotEmpty) {
      _showManualContestInput = false;
      _initFromWidgetOrStore();
      final nextKey = (
        platform: _platform,
        handle: widget.handle.trim(),
        contestId: widget.contestId.trim(),
      );
      if (ref.read(coachAnalysisProvider).activeKey != nextKey) {
        ref.read(coachAnalysisProvider.notifier).resetToIdle();
      }
      setState(() {});
    }
  }

  @override
  void dispose() {
    _handleController.dispose();
    _contestIdController.dispose();
    super.dispose();
  }

  void _selectPlatform(PlatformId next) {
    final store = ref.read(localStoreProvider);
    final profiles = ref.read(profilesProvider).profiles;
    String nextHandle = '';
    for (final p in profiles) {
      if (p.platformId == next && p.username.trim().isNotEmpty) {
        nextHandle = p.username.trim();
        break;
      }
    }
    nextHandle = nextHandle.isNotEmpty
        ? nextHandle
        : (getSavedCoachHandle(store, next) ?? '');

    ref.read(coachAnalysisProvider.notifier).resetToIdle();
    setState(() {
      _platform = next;
      _handleController.text = nextHandle;
      _showManualContestInput = false;
      _contestIdController.clear();
      _contestTitleOverride = null;
      _validationHint = null;
    });
  }

  void _selectRecentContest(ContestResult contest) {
    final cid = contest.selectionKey(_platform);
    final nextKey = (
      platform: _platform,
      handle: _handleController.text.trim(),
      contestId: cid,
    );
    if (ref.read(coachAnalysisProvider).activeKey != nextKey) {
      ref.read(coachAnalysisProvider.notifier).resetToIdle();
    }
    setState(() {
      _contestIdController.text = cid;
      _showManualContestInput = false;
      _contestTitleOverride = contest.event;
      _validationHint = null;
    });
  }

  void _triggerAnalyze({bool forceRegenerate = false}) {
    final handle = _handleController.text.trim();
    var contestId = _contestIdController.text.trim();
    if (_showManualContestInput) {
      if (_platform == PlatformId.atcoder) {
        contestId = contestId.toLowerCase().replaceAll(' ', '');
      } else if (_platform == PlatformId.leetcode) {
        contestId = contestId.toLowerCase().replaceAll(' ', '-');
        if (int.tryParse(contestId) != null) {
          contestId = 'weekly-contest-$contestId';
        }
      }
      _contestIdController.text = contestId;
    }

    if (handle.isEmpty) {
      setState(() {
        _validationHint = 'Enter your handle first so we can pull your rounds.';
      });
      return;
    }
    if (contestId.isEmpty) {
      setState(() {
        _validationHint = _showManualContestInput
            ? 'Enter the contest you want to analyze.'
            : 'Select a past contest or choose Custom ID.';
      });
      return;
    }

    final nextKey = (
      platform: _platform,
      handle: handle,
      contestId: contestId,
    );
    setState(() {
      _validationHint = null;
    });
    ref
        .read(coachAnalysisProvider.notifier)
        .analyze(nextKey, forceRegenerate: forceRegenerate);
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final analysisState = ref.watch(coachAnalysisProvider);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final headerTop = math.max(MediaQuery.paddingOf(context).top, 20.0) + 10;
    final canPop = Navigator.of(context).canPop();

    final failure = analysisState.error;
    final missingRoute = failure is ApiException &&
        failure.isNotFound &&
        failure.code != 'not_found';
    final loadedTitle = analysisState.valueOrNull?.metrics.contestName;
    final currentCid = _contestIdController.text.trim();
    final handle = _handleController.text.trim();
    final selectedRound = currentCid.isEmpty || handle.isEmpty
        ? null
        : ref
            .watch(
                contestHistoryProvider((platform: _platform, handle: handle)))
            .valueOrNull
            ?.where((round) => round.selectionKey(_platform) == currentCid)
            .firstOrNull;
    final headerSubtitle = loadedTitle ??
        selectedRound?.event ??
        _contestTitleOverride ??
        (currentCid.isNotEmpty
            ? '${Platforms.of(_platform).name} #$currentCid'
            : 'Turn any rated contest into a clear plan');

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(20, headerTop, 20, 12),
            child: Row(
              children: [
                if (canPop) ...[
                  CircleIconButton(
                    icon: Icons.arrow_back_rounded,
                    size: 38,
                    iconSize: 20,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CONTEST ANALYSIS',
                        style: AppText.ui(
                          size: 10,
                          weight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: pal.primary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        headerSubtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.ui(
                          size: 20,
                          weight: FontWeight.w700,
                          letterSpacing: -0.4,
                          color: pal.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                if (analysisState.hasValue)
                  CircleIconButton(
                    icon: Icons.refresh_rounded,
                    size: 38,
                    iconSize: 20,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      _triggerAnalyze(forceRegenerate: true);
                    },
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(20, 4, 20, bottom + 36),
              children: [
                CoachSelectorHeader(
                  selectedPlatform: _platform,
                  handleController: _handleController,
                  contestIdController: _contestIdController,
                  activeHandle: _handleController.text,
                  activeContestId: _contestIdController.text,
                  showManualContestInput: _showManualContestInput,
                  onHandleChanged: () => _editInput(handleChanged: true),
                  onIdChanged: () => _editInput(handleChanged: false),
                  onSelectPlatform: _selectPlatform,
                  onSelectRecentContest: _selectRecentContest,
                  onToggleManualInput: () => setState(() {
                    ref.read(coachAnalysisProvider.notifier).resetToIdle();
                    _contestIdController.clear();
                    _contestTitleOverride = null;
                    _validationHint = null;
                    _showManualContestInput = !_showManualContestInput;
                  }),
                  onAnalyze: () => _triggerAnalyze(),
                  isLoading: analysisState.isLoading,
                ),
                if (_validationHint != null) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      _validationHint!,
                      style: AppText.ui(
                        size: 12,
                        weight: FontWeight.w700,
                        color: pal.warning,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                switch (analysisState.phase) {
                  CoachAnalysisPhase.idle => _EmptyCoachPrompt(
                      selectedContestLabel: currentCid.isNotEmpty
                          ? (_contestTitleOverride ??
                              '${Platforms.of(_platform).name} #$currentCid')
                          : null,
                    ),
                  CoachAnalysisPhase.loading ||
                  CoachAnalysisPhase.saving =>
                    AnalysisLoadingCard(
                        saving:
                            analysisState.phase == CoachAnalysisPhase.saving),
                  CoachAnalysisPhase.error
                      when selectedRound != null && missingRoute =>
                    _HistoryReview(
                        round: selectedRound, onRetry: () => _triggerAnalyze()),
                  CoachAnalysisPhase.error => CoachErrorCard(
                      message: missingRoute
                          ? 'Detailed analysis is unavailable on this server. Select a past contest to view your recorded result.'
                          : failure is ApiException
                              ? failure.message
                              : "Couldn't load this contest analysis yet.",
                      onRetry: () => _triggerAnalyze(),
                    ),
                  CoachAnalysisPhase.loaded => _CoachReportView(
                      report: analysisState.report!,
                      round: selectedRound,
                      onRefresh: () => _triggerAnalyze(forceRegenerate: true),
                    ),
                },
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryReview extends StatelessWidget {
  const _HistoryReview(
      {required this.round, required this.onRetry, this.historyOnly = true});

  final bool historyOnly;

  final ContestResult round;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final delta = round.ratingChange;
    return KCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeading('Contest result'),
          const SizedBox(height: 10),
          Text(round.event,
              style: AppText.ui(size: 17, weight: FontWeight.bold)),
          if (round.solvedCount != null && round.totalProblems != null)
            Text(
                'Solved ${round.solvedCount} of ${round.totalProblems} problems'),
          if (round.place > 0) Text('Rank #${round.place}'),
          if (round.newRating != null)
            Text('Rating after contest: ${round.newRating}'),
          if (delta != null)
            Text(delta == 0
                ? 'Rating unchanged'
                : 'Rating ${delta > 0 ? 'increased' : 'decreased'} by ${delta.abs()} points'),
          const SizedBox(height: 10),
          if (historyOnly)
            const Text(
                'Showing contest history. Detailed analysis is unavailable on this server.'),
          TextButton(
              onPressed: onRetry,
              child: Text(historyOnly ? 'Retry analysis' : 'Refresh analysis')),
        ],
      ),
    );
  }
}

class _CoachReportView extends StatelessWidget {
  const _CoachReportView({
    required this.report,
    required this.round,
    required this.onRefresh,
  });

  final ContestCoachReport report;
  final ContestResult? round;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    if (report.platformId == PlatformId.leetcode) {
      final result = report.metrics.contestResult ?? round;
      if (result == null) {
        return const KCard(
            child: Text('No matching LeetCode result for this round.'));
      }
      return _HistoryReview(
          round: result, onRetry: onRefresh, historyOnly: false);
    }
    final hasBreakdown = !buildContestBreakdownInsights(report.metrics).isEmpty;
    final hasQuests = report.immediateUpsolve != null ||
        report.recommendedProblems.isNotEmpty;
    final hasRoadmap = report.sevenDayMicroPlan.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HeroInsightCard(report: report, onRefresh: onRefresh),
        if (hasBreakdown) ...[
          const SizedBox(height: 22),
          StrengthsAndFocusSection(metrics: report.metrics),
        ],
        if (hasQuests) ...[
          const SizedBox(height: 22),
          UpsolveQuestsSection(report: report),
        ],
        if (hasRoadmap) ...[
          const SizedBox(height: 22),
          SevenDayRoadmapSection(items: report.sevenDayMicroPlan),
        ],
      ],
    );
  }
}

class _EmptyCoachPrompt extends StatelessWidget {
  const _EmptyCoachPrompt({this.selectedContestLabel});

  final String? selectedContestLabel;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return KCard(
      radius: 24,
      elevated: true,
      padding: const EdgeInsets.all(22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: pal.primaryContainer,
              borderRadius: BorderRadius.circular(16),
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
                Text(
                  'Ready when you are',
                  style: AppText.ui(
                    size: 16,
                    weight: FontWeight.w700,
                    color: pal.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose a contest above and tap Analyze Contest to generate your performance breakdown and 7-day roadmap.',
                  style: AppText.ui(
                    size: 13,
                    weight: FontWeight.w500,
                    height: 19 / 13,
                    color: pal.onSurfaceVariant,
                  ),
                ),
                if (selectedContestLabel != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: pal.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Selected: $selectedContestLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.ui(
                        size: 11,
                        weight: FontWeight.w700,
                        color: pal.primary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
