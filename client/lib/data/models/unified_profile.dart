import 'platform.dart';

class Badge {
  const Badge({required this.id, required this.name, this.icon, this.description});

  final String id;
  final String name;
  final String? icon;
  final String? description;

  factory Badge.fromJson(Map<String, dynamic> json) => Badge(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        icon: json['icon'] as String?,
        description: json['description'] as String?,
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'icon': icon, 'description': description};
}

/// Port of `UnifiedProfile`; the JSON shape is the backend's camelCase schema,
/// which is also what gets cached in Hive.
class UnifiedProfile {
  const UnifiedProfile({
    required this.id,
    required this.platformId,
    required this.username,
    this.displayName,
    this.avatar,
    this.rating = 0,
    this.maxRating = 0,
    this.rank,
    this.globalRank,
    this.topPercentage,
    this.problemsSolved = 0,
    this.totalSubmissions = 0,
    this.totalContests = 0,
    this.badges = const [],
    required this.lastUpdated,
    this.isStale = false,
    this.syncedAt,
    this.degradedProviders = const [],
  });

  final String id; // "codeforces:tourist"
  final PlatformId platformId;
  final String username;
  final String? displayName;
  final String? avatar;
  final int rating;
  final int maxRating;
  final String? rank;
  final int? globalRank;
  final double? topPercentage;
  final int problemsSolved;
  final int totalSubmissions;
  final int totalContests;
  final List<Badge> badges;
  final DateTime lastUpdated;
  final bool isStale;
  final DateTime? syncedAt;
  final List<String> degradedProviders;

  bool get hasRating => rating > 0;
  String get shownName {
    final n = displayName?.trim();
    return (n == null || n.isEmpty) ? username : n;
  }

  factory UnifiedProfile.fromJson(Map<String, dynamic> json) {
    final platform = PlatformId.tryParse(json['platformId'] as String?);
    if (platform == null) {
      throw FormatException('Unknown platform: ${json['platformId']}');
    }
    final rawBadges = json['badges'];
    final staleFlag = (json['isStale'] as bool? ?? false) || (json['stale'] as bool? ?? false);
    final rawDegraded = json['degradedProviders'];
    return UnifiedProfile(
      id: json['id'] as String,
      platformId: platform,
      username: json['username'] as String,
      displayName: json['displayName'] as String?,
      avatar: json['avatar'] as String?,
      rating: (json['rating'] as num?)?.toInt() ?? 0,
      maxRating: (json['maxRating'] as num?)?.toInt() ?? 0,
      rank: json['rank'] as String?,
      globalRank: (json['globalRank'] as num?)?.toInt(),
      topPercentage: (json['topPercentage'] as num?)?.toDouble(),
      problemsSolved: (json['problemsSolved'] as num?)?.toInt() ?? 0,
      totalSubmissions: (json['totalSubmissions'] as num?)?.toInt() ?? 0,
      totalContests: (json['totalContests'] as num?)?.toInt() ?? 0,
      badges: rawBadges is List
          ? rawBadges
              .whereType<Map<String, dynamic>>()
              .map(Badge.fromJson)
              .toList()
          : const [],
      lastUpdated:
          DateTime.tryParse(json['lastUpdated']?.toString() ?? '') ??
              DateTime.now(),
      isStale: staleFlag,
      syncedAt: DateTime.tryParse(json['syncedAt']?.toString() ?? ''),
      degradedProviders: rawDegraded is List
          ? rawDegraded.map((e) => e.toString()).toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'platformId': platformId.name,
        'username': username,
        'displayName': displayName,
        'avatar': avatar,
        'rating': rating,
        'maxRating': maxRating,
        'rank': rank,
        'globalRank': globalRank,
        'topPercentage': topPercentage,
        'problemsSolved': problemsSolved,
        'totalSubmissions': totalSubmissions,
        'totalContests': totalContests,
        'badges': badges.map((b) => b.toJson()).toList(),
        'lastUpdated': lastUpdated.toUtc().toIso8601String(),
        'isStale': isStale,
        'stale': isStale,
        if (syncedAt != null) 'syncedAt': syncedAt!.toUtc().toIso8601String(),
        if (degradedProviders.isNotEmpty) 'degradedProviders': degradedProviders,
      };

  UnifiedProfile copyWith({
    bool? isStale,
    DateTime? syncedAt,
    List<String>? degradedProviders,
  }) =>
      UnifiedProfile(
        id: id,
        platformId: platformId,
        username: username,
        displayName: displayName,
        avatar: avatar,
        rating: rating,
        maxRating: maxRating,
        rank: rank,
        globalRank: globalRank,
        topPercentage: topPercentage,
        problemsSolved: problemsSolved,
        totalSubmissions: totalSubmissions,
        totalContests: totalContests,
        badges: badges,
        lastUpdated: lastUpdated,
        isStale: isStale ?? this.isStale,
        syncedAt: syncedAt ?? this.syncedAt,
        degradedProviders: degradedProviders ?? this.degradedProviders,
      );
}
