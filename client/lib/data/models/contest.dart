import 'platform.dart';

enum ContestPhase {
  upcoming,
  running,
  finished;

  static ContestPhase parse(String? value) {
    for (final p in ContestPhase.values) {
      if (p.name == value) return p;
    }
    return ContestPhase.upcoming;
  }
}

class Contest {
  const Contest({
    required this.id,
    required this.externalId,
    required this.platformId,
    required this.name,
    required this.startTime,
    required this.endTime,
    required this.durationSeconds,
    required this.url,
    this.isRated = true,
    this.phase = ContestPhase.upcoming,
    this.reminderSet = false,
  });

  final String id;
  final String externalId;
  final PlatformId platformId;
  final String name;
  final DateTime startTime;
  final DateTime endTime;
  final int durationSeconds;
  final String url;
  final bool isRated;
  final ContestPhase phase;

  /// Local-only: the user tapped the bell icon.
  final bool reminderSet;

  /// Cached rows go stale, so "live" is derived from the clock like Krono does.
  bool isLiveAt(DateTime now) {
    if (phase == ContestPhase.running) return true;
    return !startTime.isAfter(now) && !endTime.isBefore(now);
  }

  factory Contest.fromJson(Map<String, dynamic> json) {
    final platform = PlatformId.tryParse(json['platformId'] as String?);
    if (platform == null) {
      throw FormatException('Unknown platform: ${json['platformId']}');
    }
    final start = DateTime.parse(json['startTime'] as String);
    final duration = (json['durationSeconds'] as num?)?.toInt() ?? 7200;
    final end = json['endTime'] != null
        ? DateTime.parse(json['endTime'] as String)
        : start.add(Duration(seconds: duration));
    return Contest(
      id: json['id'] as String,
      externalId: json['externalId']?.toString() ?? '',
      platformId: platform,
      name: json['name'] as String,
      startTime: start,
      endTime: end,
      durationSeconds: duration,
      url: json['url']?.toString() ?? '',
      isRated: json['isRated'] as bool? ?? true,
      phase: ContestPhase.parse(json['phase'] as String?),
      reminderSet: json['reminderSet'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'externalId': externalId,
        'platformId': platformId.name,
        'name': name,
        'startTime': startTime.toUtc().toIso8601String(),
        'endTime': endTime.toUtc().toIso8601String(),
        'durationSeconds': durationSeconds,
        'url': url,
        'isRated': isRated,
        'phase': phase.name,
        'reminderSet': reminderSet,
      };

  Contest copyWith({bool? reminderSet}) => Contest(
        id: id,
        externalId: externalId,
        platformId: platformId,
        name: name,
        startTime: startTime,
        endTime: endTime,
        durationSeconds: durationSeconds,
        url: url,
        isRated: isRated,
        phase: phase,
        reminderSet: reminderSet ?? this.reminderSet,
      );
}

class ProviderWarning {
  const ProviderWarning({required this.platformId, required this.message});

  final PlatformId? platformId;
  final String message;

  factory ProviderWarning.fromJson(Map<String, dynamic> json) => ProviderWarning(
        platformId: PlatformId.tryParse(json['platformId'] as String?),
        message: json['message']?.toString() ?? '',
      );
}

class ContestsResponse {
  const ContestsResponse({
    required this.contests,
    required this.warnings,
    required this.fetchedAt,
    this.degradedProviders = const [],
    this.stale = false,
    this.syncedAt,
  });

  final List<Contest> contests;
  final List<ProviderWarning> warnings;
  final DateTime fetchedAt;
  final List<String> degradedProviders;
  final bool stale;
  final DateTime? syncedAt;

  factory ContestsResponse.fromJson(Map<String, dynamic> json) {
    final contests = <Contest>[];
    for (final raw in (json['contests'] as List? ?? const [])) {
      try {
        contests.add(Contest.fromJson(raw as Map<String, dynamic>));
      } catch (_) {
        // One malformed row should not hide the rest of the schedule.
      }
    }
    final rawDegraded = json['degradedProviders'];
    final fetched = DateTime.tryParse(json['fetchedAt']?.toString() ?? '') ??
        DateTime.now();
    return ContestsResponse(
      contests: contests,
      warnings: (json['warnings'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ProviderWarning.fromJson)
          .toList(),
      fetchedAt: fetched,
      degradedProviders: rawDegraded is List
          ? rawDegraded.map((e) => e.toString()).toList()
          : const [],
      stale: json['stale'] as bool? ?? false,
      syncedAt: DateTime.tryParse(json['syncedAt']?.toString() ?? '') ?? fetched,
    );
  }
}
