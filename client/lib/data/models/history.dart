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
  });

  final String event;
  final String? contestId;
  final DateTime? date;
  final int place;
  final int? ratingChange;
  final int? newRating;

  factory ContestResult.fromJson(Map<String, dynamic> json) => ContestResult(
        event: json['event']?.toString() ?? 'Contest',
        contestId: json['contestId']?.toString(),
        date: DateTime.tryParse(json['date']?.toString() ?? ''),
        place: (json['place'] as num?)?.toInt() ?? 0,
        ratingChange: (json['ratingChange'] as num?)?.toInt(),
        newRating: (json['newRating'] as num?)?.toInt(),
      );
}
