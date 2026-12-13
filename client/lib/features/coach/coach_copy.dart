import 'dart:ui';

import '../../data/models/coach_report.dart';

/// Human-friendly topic display names replacing raw tag slugs.
String formatCoachTopicName(String raw) {
  const overrides = <String, String>{
    'dp': 'Dynamic Programming',
    'dfs and similar': 'DFS & Graph Traversal',
    'dsu': 'Disjoint Set Union',
    'fft': 'Fast Fourier Transform',
    'binary search': 'Binary Search',
    'two pointers': 'Two Pointers',
    'data structures': 'Data Structures',
    'number theory': 'Number Theory',
    'shortest paths': 'Shortest Paths',
    'bitmasks': 'Bitmasks',
    'brute force': 'Brute Force',
    'math': 'Math',
    'greedy': 'Greedy',
    'graphs': 'Graphs',
    'trees': 'Trees',
    'strings': 'Strings',
    'combinatorics': 'Combinatorics',
    'geometry': 'Geometry',
    'implementation': 'Implementation',
    'constructive algorithms': 'Constructive Thinking',
    'sortings': 'Sorting',
  };
  final cleaned = raw.trim().toLowerCase();
  if (cleaned.isEmpty) return 'Problem Solving';
  if (overrides.containsKey(cleaned)) return overrides[cleaned]!;
  return cleaned
      .replaceAll('_', ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}

enum MasteryTier { strong, medium, building }

class TopicInsight {
  const TopicInsight({
    required this.displayName,
    required this.ratingBand,
    required this.solved,
    required this.attempted,
    required this.wrongAttempts,
    required this.accuracyPct,
    required this.tier,
    required this.insight,
  });

  final String displayName;
  final String ratingBand;
  final int solved;
  final int attempted;
  final int wrongAttempts;
  final double accuracyPct;
  final MasteryTier tier;
  final String insight;

  String get tierLabel => switch (tier) {
        MasteryTier.strong => 'Strong',
        MasteryTier.medium => 'Medium',
        MasteryTier.building => 'Building',
      };

  double get fraction => (accuracyPct / 100.0).clamp(0.0, 1.0);
}

class AcceptedContestChipData {
  const AcceptedContestChipData({
    required this.problemLabel,
    required this.summary,
  });

  final String problemLabel;
  final String summary;
}

class ContestGapCalloutData {
  const ContestGapCalloutData({
    required this.problemLabel,
    required this.isAttemptedFailed,
    required this.badgeLabel,
    required this.detail,
    this.url,
  });

  final String? url;
  final String problemLabel;
  final bool isAttemptedFailed;
  final String badgeLabel;
  final String detail;
}

class ContestBreakdownInsights {
  const ContestBreakdownInsights({
    required this.acceptedChips,
    required this.failedAttempted,
    required this.missedUnsolved,
    required this.strengths,
    required this.focusAreas,
  });

  final List<AcceptedContestChipData> acceptedChips;
  final List<ContestGapCalloutData> failedAttempted;
  final List<ContestGapCalloutData> missedUnsolved;
  final List<TopicInsight> strengths;
  final List<TopicInsight> focusAreas;

  bool get isEmpty =>
      acceptedChips.isEmpty &&
      failedAttempted.isEmpty &&
      missedUnsolved.isEmpty &&
      strengths.isEmpty &&
      focusAreas.isEmpty;
}

String _problemCode(ProblemAttemptBreakdown p) =>
    p.index.trim().isNotEmpty ? p.index.trim() : p.problemId.trim();

ContestBreakdownInsights buildContestBreakdownInsights(
  ContestAutopsyMetrics metrics,
) {
  // Older cached reports contain only individual rating bands.
  final legacy = metrics.topicSummary.isEmpty;
  final rows = legacy ? metrics.topicAccuracyMatrix : metrics.topicSummary;

  final acceptedByTopic = <String, List<ProblemAttemptBreakdown>>{};
  final failedByTopic = <String, List<ProblemAttemptBreakdown>>{};
  final missedByTopic = <String, List<ProblemAttemptBreakdown>>{};

  final acceptedChips = <AcceptedContestChipData>[];
  final failedAttempted = <ContestGapCalloutData>[];
  final missedUnsolved = <ContestGapCalloutData>[];

  for (final p in metrics.problemBreakdown) {
    final code = _problemCode(p);
    if (p.solved) {
      final timePart =
          p.timeToAcMinutes != null ? '${p.timeToAcMinutes!.round()}m' : null;
      final attemptNote = p.wrongSubmissions == 0
          ? 'clean'
          : '${p.wrongSubmissions} ${p.wrongSubmissions == 1 ? 'failed attempt' : 'failed attempts'}';
      final summary = timePart != null
          ? '$code ($timePart, $attemptNote)'
          : '$code ($attemptNote)';
      acceptedChips.add(
        AcceptedContestChipData(problemLabel: code, summary: summary),
      );
      for (final t in p.tags) {
        acceptedByTopic.putIfAbsent(formatCoachTopicName(t), () => []).add(p);
      }
    } else if (p.wrongSubmissions > 0 || p.attempts > 0) {
      final failedCount =
          p.wrongSubmissions > 0 ? p.wrongSubmissions : p.attempts;
      final failedText =
          '$failedCount ${failedCount == 1 ? 'failed attempt' : 'failed attempts'}';
      final firstTag =
          p.tags.isNotEmpty ? formatCoachTopicName(p.tags.first) : null;
      final detail = [
        p.name,
        if (firstTag != null) firstTag,
        if (p.rating != null) 'Rating ${p.rating}',
      ].join(' · ');
      failedAttempted.add(
        ContestGapCalloutData(
          problemLabel: 'Problem $code',
          isAttemptedFailed: true,
          badgeLabel: 'Attempted • $failedText',
          detail: detail,
          url: problemLink(p.url),
        ),
      );
      for (final t in p.tags) {
        failedByTopic.putIfAbsent(formatCoachTopicName(t), () => []).add(p);
      }
    } else {
      final firstTag =
          p.tags.isNotEmpty ? formatCoachTopicName(p.tags.first) : null;
      final detail = [
        p.name,
        if (firstTag != null) firstTag,
        if (p.rating != null) 'Rating ${p.rating}',
      ].join(' · ');
      missedUnsolved.add(
        ContestGapCalloutData(
          problemLabel: 'Problem $code',
          isAttemptedFailed: false,
          badgeLabel: 'Missed',
          detail: detail,
          url: problemLink(p.url),
        ),
      );
      for (final t in p.tags) {
        missedByTopic.putIfAbsent(formatCoachTopicName(t), () => []).add(p);
      }
    }
  }

  final strengths = <TopicInsight>[];
  final focusAreas = <TopicInsight>[];

  for (final v in rows) {
    if (metrics.lowDataMode ||
        v.attempted <= 0 ||
        v.solved < 0 ||
        v.solved > v.attempted ||
        v.tag == 'general') {
      continue;
    }
    final topic = formatCoachTopicName(v.tag);
    final acc = v.accuracyPct;
    final tier = switch (v.mastery) {
      'strong' => MasteryTier.strong,
      'medium' => MasteryTier.medium,
      'building' => MasteryTier.building,
      _ when acc >= 70 => MasteryTier.strong,
      _ when acc >= 45 => MasteryTier.medium,
      _ => MasteryTier.building,
    };

    final contestAcs = acceptedByTopic[topic] ?? const [];
    final contestFails = failedByTopic[topic] ?? const [];
    final contestMisses = missedByTopic[topic] ?? const [];

    final hasContestTopics = acceptedByTopic.isNotEmpty ||
        failedByTopic.isNotEmpty ||
        missedByTopic.isNotEmpty;
    if (hasContestTopics &&
        contestAcs.isEmpty &&
        contestFails.isEmpty &&
        contestMisses.isEmpty) {
      continue;
    }
    final isFocus = contestFails.isNotEmpty ||
        (contestAcs.isEmpty && (contestMisses.isNotEmpty || acc < 55.0));

    final record =
        'You solved ${v.solved} of ${v.attempted} problems in your history';
    final String insight;
    if (contestFails.isNotEmpty) {
      insight =
          '$record. Retry Problem ${_problemCode(contestFails.first)} before starting a new one.';
    } else if (contestAcs.isNotEmpty) {
      insight =
          '$record, and solved ${contestAcs.map(_problemCode).join(', ')} this round.';
    } else if (contestMisses.isNotEmpty) {
      insight =
          '$record. Try Problem ${_problemCode(contestMisses.first)} from this round.';
    } else {
      insight = '$record.';
    }

    final item = TopicInsight(
      displayName: legacy ? '$topic · ${v.ratingBand}' : topic,
      ratingBand: v.ratingBand,
      solved: v.solved,
      attempted: v.attempted,
      wrongAttempts: v.wrongAttempts,
      accuracyPct: acc,
      tier: tier,
      insight: insight,
    );

    if (isFocus) {
      if (metrics.signals != null &&
          !metrics.weakestTags
              .take(1)
              .map(formatCoachTopicName)
              .contains(topic)) {
        continue;
      }
      focusAreas.add(item);
    } else {
      strengths.add(item);
    }
  }

  strengths.sort((a, b) => b.accuracyPct.compareTo(a.accuracyPct));
  focusAreas.sort((a, b) => a.accuracyPct.compareTo(b.accuracyPct));

  return ContestBreakdownInsights(
    acceptedChips: acceptedChips,
    failedAttempted: failedAttempted,
    missedUnsolved: missedUnsolved,
    strengths: strengths.take(4).toList(),
    focusAreas: focusAreas.take(4).toList(),
  );
}

({List<TopicInsight> strengths, List<TopicInsight> focusAreas})
    buildTopicInsights(ContestAutopsyMetrics metrics) {
  final full = buildContestBreakdownInsights(metrics);
  return (strengths: full.strengths, focusAreas: full.focusAreas);
}

String? problemLink(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null || uri.scheme != 'https') return null;
  const hosts = {
    'codeforces.com',
    'atcoder.jp',
    'leetcode.com',
    'www.leetcode.com',
    'www.codechef.com',
    'codechef.com'
  };
  if (!hosts.contains(uri.host) || uri.userInfo.isNotEmpty) return null;
  final isProblem = switch (uri.host) {
    'atcoder.jp' => uri.path.contains('/tasks/'),
    'codeforces.com' => uri.path.contains('/problem/'),
    _ => uri.path.contains('/problems/'),
  };
  return isProblem && uri.pathSegments.where((s) => s.isNotEmpty).length >= 2
      ? uri.toString()
      : null;
}

String contestSummary(ContestAutopsyMetrics metrics) {
  if (metrics.totalProblems <= 0) return 'Limited contest data';
  final solved = metrics.solvedCount;
  final remaining = metrics.attemptedCount - solved;
  if (remaining > 0) {
    return 'You solved $solved of ${metrics.attemptedCount} problems you tried.';
  }
  if (solved == 0) return 'No attempts recorded for this round.';
  if (solved == 1) return 'You solved the one problem you tried.';
  return 'You solved all $solved problems you tried.';
}

String nextPracticeStep(ContestCoachReport report) {
  if (report.metrics.lowDataMode) {
    return 'Start with 10–15 problems in your rating band and enter 2 live contests.';
  }
  if (report.metrics.signals != null &&
      report.rankCostAnalysis.trim().isNotEmpty) {
    return report.rankCostAnalysis;
  }
  final problems = report.metrics.problemBreakdown;
  final retry = problems.where((p) => !p.solved && p.attempts > 0).firstOrNull;
  if (retry != null) {
    final topic = retry.tags.isEmpty
        ? ''
        : ' (${formatCoachTopicName(retry.tags.first)})';
    final action = retry.verdicts
            .any((v) => v.toUpperCase().contains('TIME_LIMIT'))
        ? 'Check the running time on the largest input.'
        : 'Find a small input that breaks your solution, then test the fix.';
    return 'Retry Problem ${_problemCode(retry)}$topic. $action';
  }
  final target =
      report.immediateUpsolve ?? report.recommendedProblems.firstOrNull;
  if (target != null) {
    return 'Try ${target.name} without the editorial. Write down the idea before coding.';
  }
  return 'Review your submissions and note one change to try in your next contest.';
}

class RoadmapStep {
  const RoadmapStep({
    required this.dayNumber,
    required this.title,
    required this.detail,
  });

  final int dayNumber;
  final String title;
  final String detail;
}

RoadmapStep parseRoadmapStep(int index, String raw) {
  final day = index + 1;
  var text = raw.trim();

  // Strip optional "Day X:" or "Day X -" prefix since the stepper displays the Day node.
  final dayPrefix = RegExp(r'^Day\s*\d+\s*[:\-–—]\s*', caseSensitive: false);
  text = text.replaceFirst(dayPrefix, '').trim();

  // Split "<Title> — <Detail>" or "<Title>: <Detail>"
  for (final sep in const [' — ', ' - ', ': ']) {
    final idx = text.indexOf(sep);
    if (idx > 2 && idx < 42) {
      final title = text.substring(0, idx).trim();
      final detail = text.substring(idx + sep.length).trim();
      if (detail.isNotEmpty) {
        return RoadmapStep(dayNumber: day, title: title, detail: detail);
      }
    }
  }

  const fallbackTitles = [
    'Clean Upsolve',
    'Core Topic Reps',
    'Verdict Review',
    'Speed Sprint',
    'Pattern Precision',
    'Virtual Mashup',
    'Recap & Reset',
  ];
  final title =
      index < fallbackTitles.length ? fallbackTitles[index] : 'Day $day Focus';
  return RoadmapStep(dayNumber: day, title: title, detail: text);
}

({Color bg, Color fg}) ratingBadgeColors(int? rating, bool isDark) {
  if (rating == null || rating <= 0) {
    return (
      bg: isDark ? const Color(0x2694A3B8) : const Color(0xFFF1F5F9),
      fg: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
    );
  }
  if (rating < 1200) {
    return (
      bg: isDark ? const Color(0x2634D399) : const Color(0xFFD1FAE5),
      fg: isDark ? const Color(0xFF34D399) : const Color(0xFF065F46),
    );
  }
  if (rating < 1500) {
    return (
      bg: isDark ? const Color(0x2660A5FA) : const Color(0xFFDBEAFE),
      fg: isDark ? const Color(0xFF60A5FA) : const Color(0xFF1E40AF),
    );
  }
  if (rating < 1900) {
    return (
      bg: isDark ? const Color(0x26A78BFA) : const Color(0xFFEDE9FE),
      fg: isDark ? const Color(0xFFA78BFA) : const Color(0xFF5B21B6),
    );
  }
  return (
    bg: isDark ? const Color(0x26FBBF24) : const Color(0xFFFEF3C7),
    fg: isDark ? const Color(0xFFFBBF24) : const Color(0xFF92400E),
  );
}
