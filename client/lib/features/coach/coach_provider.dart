import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../data/api/api_exception.dart';
import '../../data/api/krono_api.dart';
import '../../data/models/coach_report.dart';
import '../../data/models/platform.dart';
import 'coach_copy.dart';

typedef CoachRequestKey = ({
  PlatformId platform,
  String handle,
  String contestId,
});

const int currentCoachAnalysisVersion = 2;
const String _latestMetaKey = 'coach_latest_meta';
const String _upsolveDoneKey = 'coach_upsolve_completed_v1';

String _cacheKey(CoachRequestKey k) =>
    'coach_report:${k.platform.name}:${k.handle.trim().toLowerCase()}:${k.contestId.trim()}';

String _handleKey(PlatformId platform) => 'coach_last_handle:${platform.name}';

String? getSavedCoachHandle(LocalStore store, PlatformId platform) {
  final saved = store.getString(_handleKey(platform))?.trim();
  if (saved != null && saved.isNotEmpty) return saved;
  for (final p in store.getProfiles()) {
    if (p.platformId == platform && p.username.trim().isNotEmpty) {
      return p.username.trim();
    }
  }
  return null;
}

Future<void> saveCoachHandle(
  LocalStore store,
  PlatformId platform,
  String handle,
) async {
  final clean = handle.trim();
  if (clean.isEmpty) return;
  await store.setString(_handleKey(platform), clean);
}

class LatestCoachSummary {
  const LatestCoachSummary({
    required this.platformId,
    required this.handle,
    required this.contestId,
    required this.contestName,
    required this.headline,
    required this.solvedCount,
    required this.totalProblems,
    required this.savedAt,
  });

  final PlatformId platformId;
  final String handle;
  final String contestId;
  final String contestName;
  final String headline;
  final int solvedCount;
  final int totalProblems;
  final DateTime savedAt;

  factory LatestCoachSummary.fromReport(ContestCoachReport r) =>
      LatestCoachSummary(
        platformId: r.platformId,
        handle: r.handle,
        contestId: r.contestId,
        contestName: r.metrics.contestName,
        headline: r.platformId == PlatformId.leetcode
            ? r.metrics.contestResult?.resultLabel ??
                'Review your LeetCode result'
            : contestSummary(r.metrics),
        solvedCount: r.metrics.solvedCount,
        totalProblems: r.metrics.totalProblems,
        savedAt: r.createdAt,
      );

  factory LatestCoachSummary.fromJson(Map<String, dynamic> json) =>
      LatestCoachSummary(
        platformId: PlatformId.tryParse(json['platformId'] as String?) ??
            PlatformId.codeforces,
        handle: json['handle']?.toString() ?? '',
        contestId: json['contestId']?.toString() ?? '',
        contestName: json['contestName']?.toString() ?? 'Contest',
        headline: json['headline']?.toString() ?? '',
        solvedCount: (json['solvedCount'] as num?)?.toInt() ?? 0,
        totalProblems: (json['totalProblems'] as num?)?.toInt() ?? 0,
        savedAt: DateTime.tryParse(json['savedAt']?.toString() ?? '') ??
            DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'platformId': platformId.name,
        'handle': handle,
        'contestId': contestId,
        'contestName': contestName,
        'headline': headline,
        'solvedCount': solvedCount,
        'totalProblems': totalProblems,
        'savedAt': savedAt.toUtc().toIso8601String(),
      };
}

class LatestCoachNotifier extends Notifier<LatestCoachSummary?> {
  @override
  LatestCoachSummary? build() {
    final raw = ref.read(localStoreProvider).getJson(_latestMetaKey);
    if (raw == null) return null;
    try {
      final parsed = LatestCoachSummary.fromJson(raw);
      if (parsed.handle.isEmpty || parsed.contestId.isEmpty) return null;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  Future<void> record(ContestCoachReport report) async {
    final summary = LatestCoachSummary.fromReport(report);
    state = summary;
    await ref
        .read(localStoreProvider)
        .setJson(_latestMetaKey, summary.toJson());
  }
}

final latestCoachSummaryProvider =
    NotifierProvider<LatestCoachNotifier, LatestCoachSummary?>(
  LatestCoachNotifier.new,
);

String upsolveQuestKey(PlatformId platform, String problemId) =>
    '${platform.name}:${problemId.trim().toUpperCase()}';

class UpsolveQuestsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final raw = ref.read(localStoreProvider).getString(_upsolveDoneKey);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return {for (final item in decoded) item.toString()};
      }
    } catch (_) {}
    return <String>{};
  }

  bool isMastered(PlatformId platform, String problemId) =>
      state.contains(upsolveQuestKey(platform, problemId));

  Future<void> toggle(PlatformId platform, String problemId) async {
    final key = upsolveQuestKey(platform, problemId);
    final next = Set<String>.from(state);
    if (next.contains(key)) {
      next.remove(key);
    } else {
      next.add(key);
    }
    state = next;
    await ref
        .read(localStoreProvider)
        .setString(_upsolveDoneKey, jsonEncode(next.toList()..sort()));
  }
}

final upsolveQuestsProvider =
    NotifierProvider<UpsolveQuestsNotifier, Set<String>>(
  UpsolveQuestsNotifier.new,
);

enum CoachAnalysisPhase { idle, loading, saving, loaded, error }

class CoachAnalysisState {
  const CoachAnalysisState._({
    required this.phase,
    this.activeKey,
    this.report,
    this.error,
  });

  const CoachAnalysisState.idle() : this._(phase: CoachAnalysisPhase.idle);

  const CoachAnalysisState.loading(CoachRequestKey key)
      : this._(phase: CoachAnalysisPhase.loading, activeKey: key);

  const CoachAnalysisState.saving(CoachRequestKey key)
      : this._(phase: CoachAnalysisPhase.saving, activeKey: key);

  const CoachAnalysisState.loaded(
    CoachRequestKey key,
    ContestCoachReport report,
  ) : this._(
          phase: CoachAnalysisPhase.loaded,
          activeKey: key,
          report: report,
        );

  const CoachAnalysisState.error(CoachRequestKey key, Object error)
      : this._(
          phase: CoachAnalysisPhase.error,
          activeKey: key,
          error: error,
        );

  final CoachAnalysisPhase phase;
  final CoachRequestKey? activeKey;
  final ContestCoachReport? report;
  final Object? error;

  bool get isIdle => phase == CoachAnalysisPhase.idle;
  bool get isLoading =>
      phase == CoachAnalysisPhase.loading || phase == CoachAnalysisPhase.saving;
  bool get hasValue => phase == CoachAnalysisPhase.loaded && report != null;
  ContestCoachReport? get valueOrNull => report;
}

class CoachAnalysisNotifier extends AutoDisposeNotifier<CoachAnalysisState> {
  int _request = 0;

  @override
  CoachAnalysisState build() {
    ref.onDispose(() => _request++);
    return const CoachAnalysisState.idle();
  }

  Future<void> _persistLatest(
    CoachRequestKey key,
    ContestCoachReport report,
    int request,
  ) async {
    final store = ref.read(localStoreProvider);
    await store.setJson(_cacheKey(key), report.toJson());
    if (request != _request) return;
    await saveCoachHandle(store, report.platformId, report.handle);
    if (request != _request) return;
    await ref.read(latestCoachSummaryProvider.notifier).record(report);
  }

  void resetToIdle() {
    _request++;
    if (!state.isIdle) {
      state = const CoachAnalysisState.idle();
    }
  }

  Future<void> analyze(
    CoachRequestKey key, {
    bool forceRegenerate = false,
  }) async {
    if (state.isLoading) return;
    final request = ++_request;
    state = CoachAnalysisState.loading(key);

    try {
      final report = await ref.read(apiProvider).contestReview(
            platform: key.platform,
            handle: key.handle,
            contestId: key.contestId,
            forceRegenerate: forceRegenerate,
          );
      if (request != _request) return;
      state = CoachAnalysisState.saving(key);
      try {
        await _persistLatest(key, report, request);
      } catch (_) {
        // A failed local write should still leave the live report usable.
      }
      if (request == _request) state = CoachAnalysisState.loaded(key, report);
    } catch (err) {
      if (request != _request) return;
      final isClientError = err is ApiException &&
          err.statusCode != null &&
          err.statusCode! >= 400 &&
          err.statusCode! < 500;
      if (!forceRegenerate && !isClientError) {
        final raw = ref.read(localStoreProvider).getJson(_cacheKey(key));
        if (raw != null) {
          try {
            final cached =
                ContestCoachReport.fromJson({...raw, 'cached': true});
            if (cached.analysisVersion >= currentCoachAnalysisVersion) {
              await ref
                  .read(latestCoachSummaryProvider.notifier)
                  .record(cached);
              if (request == _request) {
                state = CoachAnalysisState.loaded(key, cached);
              }
              return;
            }
          } catch (_) {}
        }
      }
      if (request == _request) state = CoachAnalysisState.error(key, err);
    }
  }
}

final coachAnalysisProvider =
    AutoDisposeNotifierProvider<CoachAnalysisNotifier, CoachAnalysisState>(
  CoachAnalysisNotifier.new,
);
