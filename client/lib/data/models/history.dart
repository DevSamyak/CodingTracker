import 'platform.dart';

/// One point on the rating chart (`/rating-history`).
class RatingPoint {
  const RatingPoint({required this.date, required this.rating, this.label});

  final DateTime date;
  final int rating;
  final String? label;

  factory RatingPoint.fromJson(Map<String, dynamic> json) => RatingPoint(
        date: DateTime.parse(json['date'] as String),
        rating: (json['rating'] as num).toInt(),
        label: json['label'] as String?,
      );
}

/// One row of the "Past contests" list (`/contest-history`, newest first).
class ContestResult {
  const ContestResult({
    required this.event,
    this.contestId,
    this.date,
    this.place = 0,
    this.ratingChange,
    this.newRating,
    this.solvedCount,
    this.totalProblems,
  });

  final String event;
  final String? contestId;
  final DateTime? date;
  final int place;
  final int? ratingChange;
  final int? newRating;
  final int? solvedCount;
  final int? totalProblems;

  String? analysisId(PlatformId platform) {
    final id = contestId?.trim();
    if (id != null && id.isNotEmpty) return id;
    // LeetCode history supplies a title and start time, without an ID.
    if (platform == PlatformId.leetcode) {
      final match =
          RegExp(r'^(biweekly|weekly) contest (\d+)$', caseSensitive: false)
              .firstMatch(event.trim());
      if (match != null) {
        return '${match[1]!.toLowerCase()}-contest-${match[2]}';
      }
    }
    return null;
  }

  // Older deployments omit IDs. Use the history timestamp as a lookup key,
  // never the Codeforces round number (which differs from its contest ID).
  String selectionKey(PlatformId platform) {
    final id = analysisId(platform);
    if (id != null) return id;
    if (platform == PlatformId.atcoder) {
      final match = RegExp(r'AtCoder (Beginner|Regular|Grand) Contest\s+(\d+)',
              caseSensitive: false)
          .firstMatch(event);
      if (match != null) {
        final series = match[1]!.toLowerCase()[0];
        return 'a${series}c${match[2]!.padLeft(3, '0')}';
      }
    }
    return date == null
        ? 'event:$event'
        : 'history:${date!.millisecondsSinceEpoch ~/ 1000}';
  }

  String get resultLabel => [
        if (place > 0) 'Rank #$place',
        if (newRating != null) 'Rating $newRating',
        if (ratingChange != null)
          '${ratingChange! > 0 ? '+' : ''}$ratingChange pts',
      ].join(' · ');

  Map<String, dynamic> toJson() => {
        'event': event,
        'contestId': contestId,
        'date': date?.toIso8601String(),
        'place': place,
        'ratingChange': ratingChange,
        'newRating': newRating,
        'solvedCount': solvedCount,
        'totalProblems': totalProblems,
      };

  factory ContestResult.fromJson(Map<String, dynamic> json) => ContestResult(
        event: json['event']?.toString() ?? 'Contest',
        contestId: (json['contestId'] ?? json['contest_id'])?.toString(),
        date: DateTime.tryParse(json['date']?.toString() ?? ''),
        place: (json['place'] as num?)?.toInt() ?? 0,
        ratingChange: (json['ratingChange'] as num?)?.toInt(),
        newRating: (json['newRating'] as num?)?.toInt(),
        solvedCount: (json['solvedCount'] as num?)?.toInt(),
        totalProblems: (json['totalProblems'] as num?)?.toInt(),
      );
}
