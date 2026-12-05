import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../core/utils/format.dart';
import '../../data/api/krono_api.dart';
import '../../data/models/unified_profile.dart';

class StreakState {
  const StreakState({
    this.currentStreak = 0,
    this.bestStreak = 0,
    this.dailyGoal = 2,
    this.history = const {},
  });

  final int currentStreak;
  final int bestStreak;
  final int dailyGoal;

  /// "YYYY-MM-DD" -> solved count (platform activity + inferred + manual).
  final Map<String, int> history;

  int get todaySolved => history[todayKey()] ?? 0;

  StreakState copyWith({
    int? currentStreak,
    int? bestStreak,
    int? dailyGoal,
    Map<String, int>? history,
  }) =>
      StreakState(
        currentStreak: currentStreak ?? this.currentStreak,
        bestStreak: bestStreak ?? this.bestStreak,
        dailyGoal: dailyGoal ?? this.dailyGoal,
        history: history ?? this.history,
      );
}

/// Port of useStreakStore.
///
/// Krono merged everything into one map, which double-counted Codeforces
/// submissions on every sync. Here the sources are kept apart and summed:
///   * remote   - per-profile activity from `/profiles/.../activity`
///   * inferred - solved-count increases for platforms with no activity feed
///   * manual   - the "+1 Log Practice Solve" button
/// The streak keeps Krono's grace rule: today OR yesterday keeps it alive.
class StreakNotifier extends Notifier<StreakState> {
  static const _goalKey = 'streak_goal';
  static const _bestKey = 'streak_best';
  static const _manualKey = 'streak_manual';
  static const _inferredKey = 'streak_inferred';
  static const _baselinesKey = 'streak_baselines';
  static const _remoteKey = 'streak_remote';

  LocalStore get _store => ref.read(localStoreProvider);

  Map<String, int> _manual = {};
  Map<String, int> _inferred = {};
  Map<String, int> _baselines = {};
  Map<String, Map<String, int>> _remote = {}; // profileId -> day -> count

  @override
  StreakState build() {
    _manual = _readIntMap(_manualKey);
    _inferred = _readIntMap(_inferredKey);
    _baselines = _readIntMap(_baselinesKey);
    _remote = _readNestedMap(_remoteKey);
    return _recompute(
      StreakState(
        dailyGoal: _store.getInt(_goalKey, fallback: 2),
        bestStreak: _store.getInt(_bestKey),
      ),
    );
  }

  Map<String, int> _readIntMap(String key) {
    final raw = _store.getString(key);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  Map<String, Map<String, int>> _readNestedMap(String key) {
    final raw = _store.getString(key);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map(
        (id, days) => MapEntry(
          id,
          (days as Map<String, dynamic>)
              .map((k, v) => MapEntry(k, (v as num).toInt())),
        ),
      );
    } catch (_) {
      return {};
    }
  }

  Map<String, int> _combined() {
    final out = <String, int>{};
    void add(Map<String, int> m) =>
        m.forEach((k, v) => out[k] = (out[k] ?? 0) + v);
    _remote.values.forEach(add);
    add(_inferred);
    add(_manual);
    return out;
  }

  StreakState _recompute(StreakState base) {
    final history = _combined();
    final todayCount = history[todayKey()] ?? 0;
    final yesterdayCount = history[yesterdayKey()] ?? 0;

    var streak = 0;
    if (todayCount > 0 || yesterdayCount > 0) {
      final now = DateTime.now();
      var cursor = DateTime(now.year, now.month, now.day - (todayCount == 0 ? 1 : 0));
      while ((history[dateKey(cursor)] ?? 0) > 0) {
        streak++;
        cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
      }
    }

    final best = streak > base.bestStreak ? streak : base.bestStreak;
    if (best != base.bestStreak) _store.setInt(_bestKey, best);

    return base.copyWith(currentStreak: streak, bestStreak: best, history: history);
  }

  void setDailyGoal(int goal) {
    final g = goal < 1 ? 1 : goal;
    _store.setInt(_goalKey, g);
    state = state.copyWith(dailyGoal: g);
  }

  void recordManualSolve() {
    final key = todayKey();
    _manual[key] = (_manual[key] ?? 0) + 1;
    _store.setString(_manualKey, jsonEncode(_manual));
    state = _recompute(state);
  }

  Future<(UnifiedProfile, Map<String, int>?)> _fetch(UnifiedProfile p) async {
    try {
      final days = await ref.read(apiProvider).activity(p.platformId, p.username);
      return (p, days);
    } catch (_) {
      return (p, null);
    }
  }

  /// Pulls per-day activity for every connected profile and recomputes the streak.
  Future<void> sync(List<UnifiedProfile> profiles) async {
    if (profiles.isEmpty) return;

    final results = await Future.wait(profiles.map(_fetch));
    final today = todayKey();
    var inferredToday = 0;

    // Drop data for profiles that were disconnected.
    final ids = profiles.map((p) => p.id).toSet();
    _remote.removeWhere((id, _) => !ids.contains(id));

    for (final (profile, days) in results) {
      if (days != null && days.isNotEmpty) {
        _remote[profile.id] = days; // replace: the API returns the whole window
      } else if (days != null) {
        // Reachable but no feed (CodeChef, AtCoder, ...): infer from solved-count deltas.
        final previous = _baselines[profile.id];
        if (previous != null && profile.problemsSolved > previous) {
          inferredToday += profile.problemsSolved - previous;
        }
      }
      // days == null means the request failed: keep whatever was cached.
      _baselines[profile.id] = profile.problemsSolved;
    }

    if (inferredToday > 0) {
      _inferred[today] = (_inferred[today] ?? 0) + inferredToday;
    }

    await _store.setString(_remoteKey, jsonEncode(_remote));
    await _store.setString(_inferredKey, jsonEncode(_inferred));
    await _store.setString(_baselinesKey, jsonEncode(_baselines));
    state = _recompute(state);
  }
}

final streakProvider =
    NotifierProvider<StreakNotifier, StreakState>(StreakNotifier.new);
