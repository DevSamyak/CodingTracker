import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../data/api/api_exception.dart';
import '../../data/api/krono_api.dart';
import '../../data/models/contest.dart';
import '../notifications/notification_service.dart';
import '../settings/settings_provider.dart';

class ContestsState {
  const ContestsState({
    this.contests = const [],
    this.isLoading = false,
    this.error,
    this.lastSyncTime,
    this.degradedProviders = const [],
    this.isStale = false,
  });

  final List<Contest> contests;
  final bool isLoading;
  final String? error;
  final DateTime? lastSyncTime;
  final List<String> degradedProviders;
  final bool isStale;

  ContestsState copyWith({
    List<Contest>? contests,
    bool? isLoading,
    String? error,
    bool clearError = false,
    DateTime? lastSyncTime,
    List<String>? degradedProviders,
    bool? isStale,
  }) =>
      ContestsState(
        contests: contests ?? this.contests,
        isLoading: isLoading ?? this.isLoading,
        error: clearError ? null : (error ?? this.error),
        lastSyncTime: lastSyncTime ?? this.lastSyncTime,
        degradedProviders: degradedProviders ?? this.degradedProviders,
        isStale: isStale ?? this.isStale,
      );
}

/// Port of useContestStore. The backend merges every platform's schedule, so one
/// request replaces Krono's four parallel scrapers.
class ContestsNotifier extends Notifier<ContestsState> {
  static const _syncAtKey = 'contests_last_synced_at';
  static const _degradedKey = 'contests_degraded_providers';
  static const _staleKey = 'contests_is_stale';

  bool _syncing = false;

  LocalStore get _store => ref.read(localStoreProvider);

  @override
  ContestsState build() => ContestsState(
        contests: _store.getUpcomingContests(),
        lastSyncTime: _store.getDateTime(_syncAtKey),
        degradedProviders: _store.getStringList(_degradedKey),
        isStale: _store.getBool(_staleKey),
      );

  Future<void> sync({bool force = false}) async {
    if (_syncing) return;
    _syncing = true;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final res = await ref.read(apiProvider).contests(force: force);
      await _store.upsertContests(res.contests);
      final upcoming = _store.getUpcomingContests();
      final degraded = <String>{
        ...res.degradedProviders,
        for (final w in res.warnings)
          if (w.platformId != null) w.platformId!.name,
      }.toList();
      final syncedAt = res.syncedAt ?? res.fetchedAt;
      await _store.setDateTime(_syncAtKey, syncedAt);
      await _store.setStringList(_degradedKey, degraded);
      await _store.setBool(_staleKey, res.stale);

      state = state.copyWith(
        contests: upcoming,
        isLoading: false,
        lastSyncTime: syncedAt,
        degradedProviders: degraded,
        isStale: res.stale,
      );
      try {
        final settings = ref.read(settingsProvider);
        await ref.read(notificationServiceProvider).scheduleAll(
              upcoming,
              enabled: settings.notificationsEnabled,
              allowedPlatforms: settings.alertPlatforms,
              spicyTone: settings.alertTone == AlertTone.spicy,
              quietHoursEnabled: settings.quietHoursEnabled,
              quietStart: settings.quietStart,
              quietEnd: settings.quietEnd,
            );
      } catch (e) {
        if (kDebugMode) debugPrint('Failed to schedule notifications: $e');
      }
    } catch (e) {
      if (e is ApiException && e.code == 'rate_limited') {
        state = state.copyWith(isLoading: false, error: e.message);
      } else {
        state = state.copyWith(
          isLoading: false,
          error: e is ApiException ? e.message : 'Could not refresh the contest schedule.',
          isStale: true,
        );
        await _store.setBool(_staleKey, true);
      }
    } finally {
      _syncing = false;
    }
  }

  /// Bell toggle. Returns the scheduling outcome so the UI can explain failures
  /// (permission denied, alerts disabled, contest too close to start).
  Future<ReminderResult?> toggleReminder(String contestId, bool enable) async {
    final index = state.contests.indexWhere((c) => c.id == contestId);
    if (index < 0) return null;
    final contest = state.contests[index];
    final service = ref.read(notificationServiceProvider);

    if (enable) {
      final settings = ref.read(settingsProvider);
      final result = await service.scheduleReminder(
        contest,
        enabled: settings.notificationsEnabled,
        spicyTone: settings.alertTone == AlertTone.spicy,
        quietHoursEnabled: settings.quietHoursEnabled,
        quietStart: settings.quietStart,
        quietEnd: settings.quietEnd,
      );
      if (result != ReminderResult.scheduled) return result;
    } else {
      await service.cancelReminder(contest);
    }

    final updated = contest.copyWith(reminderSet: enable);
    await _store.saveContest(updated);
    final next = [...state.contests];
    next[index] = updated;
    state = state.copyWith(contests: next);
    return enable ? ReminderResult.scheduled : null;
  }
}

final contestsProvider =
    NotifierProvider<ContestsNotifier, ContestsState>(ContestsNotifier.new);
