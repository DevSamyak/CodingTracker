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
    'math': 'Math & Number Theory',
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
  });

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
  final matrix = metrics.topicAccuracyMatrix;

  // Aggregate historical solve stats per formatted topic.
  final grouped = <String, ({
    String band,
    int attempted,
    int solved,
    int wrongAttempts,
  })>{};
  for (final row in matrix) {
    final key = formatCoachTopicName(row.tag);
    final prev = grouped[key];
    if (prev == null) {
      grouped[key] = (
        band: row.ratingBand,
        attempted: row.attempted,
        solved: row.solved,
        wrongAttempts: row.wrongAttempts,
      );
    } else {
      grouped[key] = (
        band: row.attempted >= prev.attempted ? row.ratingBand : prev.band,
        attempted: prev.attempted + row.attempted,
        solved: prev.solved + row.solved,
        wrongAttempts: prev.wrongAttempts + row.wrongAttempts,
      );
    }
  }

  final acceptedByTopic = <String, List<ProblemAttemptBreakdown>>{};
  final failedByTopic = <String, List<ProblemAttemptBreakdown>>{};
  final missedByTopic = <String, List<ProblemAttemptBreakdown>>{};

  final acceptedChips = <AcceptedContestChipData>[];
  final failedAttempted = <ContestGapCalloutData>[];
  final missedUnsolved = <ContestGapCalloutData>[];

  for (final p in metrics.problemBreakdown) {
    final code = _problemCode(p);
    if (p.solved) {
      final timePart = p.timeToAcMinutes != null
          ? '${p.timeToAcMinutes!.round()}m'
          : null;
      final waPart = p.wrongSubmissions == 0
          ? 'clean'
          : '${p.wrongSubmissions} ${p.wrongSubmissions == 1 ? 'WA' : 'WAs'}';
      final summary = timePart != null ? '$code ($timePart, $waPart)' : '$code ($waPart)';
      acceptedChips.add(
        AcceptedContestChipData(problemLabel: code, summary: summary),
      );
      for (final t in p.tags) {
        acceptedByTopic.putIfAbsent(formatCoachTopicName(t), () => []).add(p);
      }
    } else if (p.wrongSubmissions > 0 || p.attempts > 0) {
      final waCount = p.wrongSubmissions > 0 ? p.wrongSubmissions : p.attempts;
      final waText = '$waCount ${waCount == 1 ? 'WA' : 'WAs'}';
      final firstTag = p.tags.isNotEmpty ? formatCoachTopicName(p.tags.first) : null;
      final hist = firstTag != null ? grouped[firstTag] : null;
      final pct = hist != null && hist.attempted > 0
          ? ((hist.solved / hist.attempted) * 100.0).round()
          : null;
      final detail = firstTag != null
          ? (pct != null
              ? '$firstTag — $pct% solve rate • Blocked you on Problem $code ($waText)'
              : '$firstTag • Blocked you on Problem $code ($waText)')
          : 'Problem $code (${p.name}) • Attempted ($waText)';
      failedAttempted.add(
        ContestGapCalloutData(
          problemLabel: 'Problem $code',
          isAttemptedFailed: true,
          badgeLabel: 'Attempted • $waText',
          detail: detail,
        ),
      );
      for (final t in p.tags) {
        failedByTopic.putIfAbsent(formatCoachTopicName(t), () => []).add(p);
      }
    } else {
      final firstTag = p.tags.isNotEmpty ? formatCoachTopicName(p.tags.first) : null;
      final hist = firstTag != null ? grouped[firstTag] : null;
      final pct = hist != null && hist.attempted > 0
          ? ((hist.solved / hist.attempted) * 100.0).round()
          : null;
      final ratingText = p.rating != null ? ' • ${p.rating}' : '';
      final detail = firstTag != null
          ? (pct != null
              ? '$firstTag — $pct% solve rate • Untouched on Problem $code$ratingText'
              : '$firstTag • Untouched on Problem $code$ratingText')
          : 'Problem $code (${p.name}) • Left untouched$ratingText';
      missedUnsolved.add(
        ContestGapCalloutData(
          problemLabel: 'Problem $code',
          isAttemptedFailed: false,
          badgeLabel: 'Missed',
          detail: detail,
        ),
      );
      for (final t in p.tags) {
        missedByTopic.putIfAbsent(formatCoachTopicName(t), () => []).add(p);
      }
    }
  }

  final strengths = <TopicInsight>[];
  final focusAreas = <TopicInsight>[];

  for (final entry in grouped.entries) {
    final topic = entry.key;
    final v = entry.value;
    final acc = v.attempted > 0 ? (v.solved / v.attempted) * 100.0 : 0.0;

    final MasteryTier tier;
    if (acc >= 70.0) {
      tier = MasteryTier.strong;
    } else if (acc >= 45.0) {
      tier = MasteryTier.medium;
    } else {
      tier = MasteryTier.building;
    }

    final contestAcs = acceptedByTopic[topic] ?? const [];
    final contestFails = failedByTopic[topic] ?? const [];
    final contestMisses = missedByTopic[topic] ?? const [];

    final isFocus = contestFails.isNotEmpty ||
        (contestAcs.isEmpty && (contestMisses.isNotEmpty || acc < 55.0));

    final bandText = v.band == 'unrated' ? 'your current level' : v.band;
    final String insight;
    if (!isFocus && contestAcs.isNotEmpty) {
      final acLabels = contestAcs.map((p) {
        final code = _problemCode(p);
        final time = p.timeToAcMinutes != null
            ? '${p.timeToAcMinutes!.round()}m'
            : null;
        return time != null ? '$code ($time)' : code;
      }).join(' & ');
      insight = 'Cleared $acLabels — ${v.solved} of ${v.attempted} solved near $bandText.';
    } else if (contestFails.isNotEmpty) {
      final p = contestFails.first;
      final code = _problemCode(p);
      final waWord = p.wrongSubmissions == 1 ? 'WA' : 'WAs';
      insight =
          '${acc.round()}% solve rate (${v.solved}/${v.attempted}) • Blocked you on Problem $code (${p.wrongSubmissions} $waWord).';
    } else if (contestMisses.isNotEmpty) {
      final p = contestMisses.first;
      final code = _problemCode(p);
      insight =
          '${acc.round()}% solve rate near $bandText • Left Problem $code unsolved.';
    } else if (tier == MasteryTier.strong) {
      insight = 'Reliable conversion — ${v.solved} of ${v.attempted} solved around $bandText.';
    } else if (tier == MasteryTier.medium) {
      insight = 'Consistent mid-band pace — ${v.solved} of ${v.attempted} solved near $bandText.';
    } else {
      insight =
          '${v.solved} of ${v.attempted} solved near $bandText — prime target to raise contest ceiling.';
    }

    final item = TopicInsight(
      displayName: topic,
      ratingBand: v.band,
      solved: v.solved,
      attempted: v.attempted,
      wrongAttempts: v.wrongAttempts,
      accuracyPct: acc,
      tier: tier,
      insight: insight,
    );

    if (isFocus) {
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

/// Generates a specific, plain-English time-loss highlight when breakdown exists.
String? humanTimeLossHighlight(ContestAutopsyMetrics metrics) {
  final penalized = metrics.problemBreakdown
      .where((p) => p.wrongSubmissions > 0 && p.penaltyMinutesLost > 0)
      .toList();
  if (penalized.isEmpty) return null;
  penalized.sort((a, b) {
    final cmp = b.penaltyMinutesLost.compareTo(a.penaltyMinutesLost);
    return cmp != 0 ? cmp : b.wrongSubmissions.compareTo(a.wrongSubmissions);
  });
  final top = penalized.first;
  final label = top.index.isNotEmpty ? top.index : top.problemId;
  final word = top.wrongSubmissions == 1 ? 'attempt' : 'attempts';
  return '${top.wrongSubmissions} wrong $word on Problem $label cost you ${top.penaltyMinutesLost} minutes.';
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
  final title = index < fallbackTitles.length ? fallbackTitles[index] : 'Day $day Focus';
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
