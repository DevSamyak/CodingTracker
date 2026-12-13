import 'history.dart';
import 'platform.dart';

class ProblemCandidate {
  const ProblemCandidate({
    required this.platformId,
    required this.problemId,
    required this.name,
    this.rating,
    this.tags = const [],
    required this.url,
  });

  final PlatformId platformId;
  final String problemId;
  final String name;
  final int? rating;
  final List<String> tags;
  final String url;

  factory ProblemCandidate.fromJson(Map<String, dynamic> json) =>
      ProblemCandidate(
        platformId: PlatformId.tryParse(json['platformId'] as String?) ??
            PlatformId.codeforces,
        problemId: json['problemId']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Problem',
        rating: (json['rating'] as num?)?.toInt(),
        tags: [
          for (final t in (json['tags'] as List? ?? const [])) t.toString(),
        ],
        url: json['url']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'platformId': platformId.name,
        'problemId': problemId,
        'name': name,
        if (rating != null) 'rating': rating,
        'tags': tags,
        'url': url,
      };
}

class RecommendedProblem {
  const RecommendedProblem({
    required this.problemId,
    required this.name,
    this.rating,
    this.tags = const [],
    required this.url,
    this.reason = '',
  });

  final String problemId;
  final String name;
  final int? rating;
  final List<String> tags;
  final String url;
  final String reason;

  factory RecommendedProblem.fromJson(Map<String, dynamic> json) =>
      RecommendedProblem(
        problemId: json['problemId']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Problem',
        rating: (json['rating'] as num?)?.toInt(),
        tags: [
          for (final t in (json['tags'] as List? ?? const [])) t.toString(),
        ],
        url: json['url']?.toString() ?? '',
        reason: json['reason']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'problemId': problemId,
        'name': name,
        if (rating != null) 'rating': rating,
        'tags': tags,
        'url': url,
        'reason': reason,
      };
}

class ProblemAttemptBreakdown {
  const ProblemAttemptBreakdown({
    required this.problemId,
    required this.index,
    required this.name,
    this.rating,
    this.tags = const [],
    required this.url,
    this.solved = false,
    this.attempts = 0,
    this.wrongSubmissions = 0,
    this.verdicts = const [],
    this.timeToAcMinutes,
    this.penaltyMinutesLost = 0,
  });

  final String problemId;
  final String index;
  final String name;
  final int? rating;
  final List<String> tags;
  final String url;
  final bool solved;
  final int attempts;
  final int wrongSubmissions;
  final List<String> verdicts;
  final double? timeToAcMinutes;
  final int penaltyMinutesLost;

  factory ProblemAttemptBreakdown.fromJson(Map<String, dynamic> json) =>
      ProblemAttemptBreakdown(
        problemId: json['problemId']?.toString() ?? '',
        index: json['index']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Problem',
        rating: (json['rating'] as num?)?.toInt(),
        tags: [
          for (final t in (json['tags'] as List? ?? const [])) t.toString(),
        ],
        url: json['url']?.toString() ?? '',
        solved: json['solved'] as bool? ?? false,
        attempts: (json['attempts'] as num?)?.toInt() ?? 0,
        wrongSubmissions: (json['wrongSubmissions'] as num?)?.toInt() ?? 0,
        verdicts: [
          for (final v in (json['verdicts'] as List? ?? const [])) v.toString(),
        ],
        timeToAcMinutes: (json['timeToAcMinutes'] as num?)?.toDouble(),
        penaltyMinutesLost: (json['penaltyMinutesLost'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'problemId': problemId,
        'index': index,
        'name': name,
        if (rating != null) 'rating': rating,
        'tags': tags,
        'url': url,
        'solved': solved,
        'attempts': attempts,
        'wrongSubmissions': wrongSubmissions,
        'verdicts': verdicts,
        if (timeToAcMinutes != null) 'timeToAcMinutes': timeToAcMinutes,
        'penaltyMinutesLost': penaltyMinutesLost,
      };
}

class TopicBandStat {
  const TopicBandStat({
    required this.tag,
    required this.ratingBand,
    required this.attempted,
    required this.solved,
    required this.wrongAttempts,
    required this.accuracyPct,
    this.mastery,
  });

  final String tag;
  final String ratingBand;
  final int attempted;
  final int solved;
  final int wrongAttempts;
  final double accuracyPct;
  final String? mastery;

  factory TopicBandStat.fromJson(Map<String, dynamic> json) => TopicBandStat(
        tag: json['tag']?.toString() ?? 'general',
        ratingBand: json['ratingBand']?.toString() ?? 'unrated',
        attempted: (json['attempted'] as num?)?.toInt() ?? 0,
        solved: (json['solved'] as num?)?.toInt() ?? 0,
        wrongAttempts: (json['wrongAttempts'] as num?)?.toInt() ?? 0,
        mastery: json['mastery'] as String?,
        accuracyPct: (json['accuracyPct'] as num?)?.toDouble() ?? 0.0,
      );

  Map<String, dynamic> toJson() => {
        'tag': tag,
        'ratingBand': ratingBand,
        'attempted': attempted,
        'solved': solved,
        'wrongAttempts': wrongAttempts,
        if (mastery != null) 'mastery': mastery,
        'accuracyPct': accuracyPct,
      };
}

class PerformanceTrend {
  const PerformanceTrend({
    required this.tier,
    this.isFirstContest = false,
    this.previousContestId,
    this.previousContestName,
    this.previousSolvedCount,
    this.deltaSolved,
    this.deltaRating,
    this.deltaWrongSubmissions,
    this.summary = '',
  });

  final String tier;
  final bool isFirstContest;
  final String? previousContestId;
  final String? previousContestName;
  final int? previousSolvedCount;
  final int? deltaSolved;
  final int? deltaRating;
  final int? deltaWrongSubmissions;
  final String summary;

  factory PerformanceTrend.fromJson(Map<String, dynamic> json) =>
      PerformanceTrend(
        tier: json['tier']?.toString() ?? 'On par',
        isFirstContest: json['isFirstContest'] as bool? ?? false,
        previousContestId: json['previousContestId']?.toString(),
        previousContestName: json['previousContestName']?.toString(),
        previousSolvedCount: (json['previousSolvedCount'] as num?)?.toInt(),
        deltaSolved: (json['deltaSolved'] as num?)?.toInt(),
        deltaRating: (json['deltaRating'] as num?)?.toInt(),
        deltaWrongSubmissions: (json['deltaWrongSubmissions'] as num?)?.toInt(),
        summary: json['summary']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'tier': tier,
        'isFirstContest': isFirstContest,
        if (previousContestId != null) 'previousContestId': previousContestId,
        if (previousContestName != null)
          'previousContestName': previousContestName,
        if (previousSolvedCount != null)
          'previousSolvedCount': previousSolvedCount,
        if (deltaSolved != null) 'deltaSolved': deltaSolved,
        if (deltaRating != null) 'deltaRating': deltaRating,
        if (deltaWrongSubmissions != null)
          'deltaWrongSubmissions': deltaWrongSubmissions,
        'summary': summary,
      };
}

class ContestAutopsyMetrics {
  const ContestAutopsyMetrics({
    required this.platformId,
    required this.handle,
    required this.contestId,
    required this.contestName,
    this.userRating = 0,
    this.solvedCount = 0,
    this.totalProblems = 0,
    this.attemptedCount = 0,
    this.solveAccuracyPct,
    this.wrongSubmissions = 0,
    this.timeToFirstAcMinutes,
    this.lastAcMinutes,
    this.contestDurationMinutes,
    this.totalPenaltyMinutesLost = 0,
    this.performanceTrend,
    this.nextUnsolvedUpsolveTarget,
    this.signals,
    this.contestResult,
    this.weakestTags = const [],
    this.topicSummary = const [],
    this.topicAccuracyMatrix = const [],
    this.problemBreakdown = const [],
  });

  final PlatformId platformId;
  final String handle;
  final String contestId;
  final String contestName;
  final int userRating;
  final int solvedCount;
  final int totalProblems;
  final int attemptedCount;
  final double? solveAccuracyPct;
  final int wrongSubmissions;
  final double? timeToFirstAcMinutes;
  final double? lastAcMinutes;
  final int? contestDurationMinutes;
  final int totalPenaltyMinutesLost;
  final PerformanceTrend? performanceTrend;
  final ProblemCandidate? nextUnsolvedUpsolveTarget;
  // Absent on legacy reports. Preserve all signal fields for offline viewing.
  final Map<String, dynamic>? signals;
  final ContestResult? contestResult;
  bool get lowDataMode => signals?['lowDataMode'] == true;
  final List<String> weakestTags;
  final List<TopicBandStat> topicSummary;
  final List<TopicBandStat> topicAccuracyMatrix;
  final List<ProblemAttemptBreakdown> problemBreakdown;

  factory ContestAutopsyMetrics.fromJson(Map<String, dynamic> json) =>
      ContestAutopsyMetrics(
        platformId: PlatformId.tryParse(json['platformId'] as String?) ??
            PlatformId.codeforces,
        handle: json['handle']?.toString() ?? '',
        contestId: json['contestId']?.toString() ?? '',
        contestName: json['contestName']?.toString() ?? 'Contest',
        userRating: (json['userRating'] as num?)?.toInt() ?? 0,
        solvedCount: (json['solvedCount'] as num?)?.toInt() ?? 0,
        totalProblems: (json['totalProblems'] as num?)?.toInt() ?? 0,
        attemptedCount: (json['attemptedCount'] as num?)?.toInt() ?? 0,
        solveAccuracyPct: (json['solveAccuracyPct'] as num?)?.toDouble(),
        wrongSubmissions: (json['wrongSubmissions'] as num?)?.toInt() ?? 0,
        timeToFirstAcMinutes:
            (json['timeToFirstAcMinutes'] as num?)?.toDouble(),
        lastAcMinutes: (json['lastAcMinutes'] as num?)?.toDouble(),
        contestDurationMinutes:
            (json['contestDurationMinutes'] as num?)?.toInt(),
        totalPenaltyMinutesLost:
            (json['totalPenaltyMinutesLost'] as num?)?.toInt() ?? 0,
        performanceTrend: json['performanceTrend'] is Map<String, dynamic>
            ? PerformanceTrend.fromJson(
                json['performanceTrend'] as Map<String, dynamic>)
            : null,
        nextUnsolvedUpsolveTarget:
            json['nextUnsolvedUpsolveTarget'] is Map<String, dynamic>
                ? ProblemCandidate.fromJson(
                    json['nextUnsolvedUpsolveTarget'] as Map<String, dynamic>)
                : null,
        contestResult: json['contestResult'] is Map<String, dynamic>
            ? ContestResult.fromJson(
                json['contestResult'] as Map<String, dynamic>)
            : null,
        signals: json['signals'] is Map<String, dynamic>
            ? json['signals'] as Map<String, dynamic>
            : null,
        weakestTags: [
          for (final t in (json['weakestTags'] as List? ?? const []))
            t.toString(),
        ],
        topicSummary: [
          for (final item in (json['topicSummary'] as List? ?? const []))
            if (item is Map<String, dynamic>) TopicBandStat.fromJson(item),
        ],
        topicAccuracyMatrix: [
          for (final item in (json['topicAccuracyMatrix'] as List? ?? const []))
            if (item is Map<String, dynamic>) TopicBandStat.fromJson(item),
        ],
        problemBreakdown: [
          for (final item in (json['problemBreakdown'] as List? ?? const []))
            if (item is Map<String, dynamic>)
              ProblemAttemptBreakdown.fromJson(item),
        ],
      );

  Map<String, dynamic> toJson() => {
        'platformId': platformId.name,
        'handle': handle,
        'contestId': contestId,
        'contestName': contestName,
        'userRating': userRating,
        'solvedCount': solvedCount,
        'totalProblems': totalProblems,
        'attemptedCount': attemptedCount,
        if (solveAccuracyPct != null) 'solveAccuracyPct': solveAccuracyPct,
        'wrongSubmissions': wrongSubmissions,
        if (timeToFirstAcMinutes != null)
          'timeToFirstAcMinutes': timeToFirstAcMinutes,
        if (lastAcMinutes != null) 'lastAcMinutes': lastAcMinutes,
        if (contestDurationMinutes != null)
          'contestDurationMinutes': contestDurationMinutes,
        'totalPenaltyMinutesLost': totalPenaltyMinutesLost,
        if (performanceTrend != null)
          'performanceTrend': performanceTrend!.toJson(),
        if (nextUnsolvedUpsolveTarget != null)
          'nextUnsolvedUpsolveTarget': nextUnsolvedUpsolveTarget!.toJson(),
        if (signals != null) 'signals': signals,
        if (contestResult != null) 'contestResult': contestResult!.toJson(),
        'weakestTags': weakestTags,
        'topicSummary': [for (final row in topicSummary) row.toJson()],
        'topicAccuracyMatrix': [
          for (final row in topicAccuracyMatrix) row.toJson(),
        ],
        'problemBreakdown': [for (final p in problemBreakdown) p.toJson()],
      };
}

class ContestCoachReport {
  const ContestCoachReport({
    required this.platformId,
    required this.handle,
    required this.contestId,
    this.analysisVersion = 1,
    required this.headline,
    required this.rankCostAnalysis,
    this.immediateUpsolve,
    this.sevenDayMicroPlan = const [],
    this.recommendedProblems = const [],
    required this.metrics,
    this.provider = 'deterministic',
    this.cached = false,
    required this.createdAt,
  });

  final PlatformId platformId;
  final String handle;
  final String contestId;
  final int analysisVersion;
  final String headline;
  final String rankCostAnalysis;
  final RecommendedProblem? immediateUpsolve;
  final List<String> sevenDayMicroPlan;
  final List<RecommendedProblem> recommendedProblems;
  final ContestAutopsyMetrics metrics;
  final String provider;
  final bool cached;
  final DateTime createdAt;

  ContestCoachReport copyWith({bool? cached, int? analysisVersion}) =>
      ContestCoachReport(
        platformId: platformId,
        handle: handle,
        contestId: contestId,
        analysisVersion: analysisVersion ?? this.analysisVersion,
        headline: headline,
        rankCostAnalysis: rankCostAnalysis,
        immediateUpsolve: immediateUpsolve,
        sevenDayMicroPlan: sevenDayMicroPlan,
        recommendedProblems: recommendedProblems,
        metrics: metrics,
        provider: provider,
        cached: cached ?? this.cached,
        createdAt: createdAt,
      );

  factory ContestCoachReport.fromJson(Map<String, dynamic> json) =>
      ContestCoachReport(
        platformId: PlatformId.tryParse(json['platformId'] as String?) ??
            PlatformId.codeforces,
        handle: json['handle']?.toString() ?? '',
        contestId: json['contestId']?.toString() ?? '',
        analysisVersion: (json['analysisVersion'] as num?)?.toInt() ?? 1,
        headline: json['headline']?.toString() ?? '',
        rankCostAnalysis: json['rankCostAnalysis']?.toString() ?? '',
        immediateUpsolve: json['immediateUpsolve'] is Map<String, dynamic>
            ? RecommendedProblem.fromJson(
                json['immediateUpsolve'] as Map<String, dynamic>)
            : null,
        sevenDayMicroPlan: [
          for (final s in (json['sevenDayMicroPlan'] as List? ?? const []))
            s.toString(),
        ],
        recommendedProblems: [
          for (final r in (json['recommendedProblems'] as List? ?? const []))
            if (r is Map<String, dynamic>) RecommendedProblem.fromJson(r),
        ],
        metrics: ContestAutopsyMetrics.fromJson(
          json['metrics'] as Map<String, dynamic>? ?? const {},
        ),
        provider: json['provider']?.toString() ?? 'deterministic',
        cached: json['cached'] as bool? ?? false,
        createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
            DateTime.now().toUtc(),
      );

  Map<String, dynamic> toJson() => {
        'platformId': platformId.name,
        'handle': handle,
        'contestId': contestId,
        'analysisVersion': analysisVersion,
        'headline': headline,
        'rankCostAnalysis': rankCostAnalysis,
        if (immediateUpsolve != null)
          'immediateUpsolve': immediateUpsolve!.toJson(),
        'sevenDayMicroPlan': sevenDayMicroPlan,
        'recommendedProblems': [
          for (final r in recommendedProblems) r.toJson(),
        ],
        'metrics': metrics.toJson(),
        'provider': provider,
        'cached': cached,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };
}
