import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';

import '../../data/models/contest.dart';
import '../../data/models/platform.dart';
import 'streak_provider.dart';

abstract class HomeWidgetDriver {
  Future<void> setAppGroupId(String groupId);
  Future<void> saveData<T>(String id, T data);
  Future<void> updateWidget({String? androidName, String? iOSName});
}

class NativeHomeWidgetDriver implements HomeWidgetDriver {
  @override
  Future<void> setAppGroupId(String groupId) async {
    try {
      await HomeWidget.setAppGroupId(groupId);
    } catch (_) {}
  }

  @override
  Future<void> saveData<T>(String id, T data) async {
    try {
      await HomeWidget.saveWidgetData<T>(id, data);
    } catch (_) {}
  }

  @override
  Future<void> updateWidget({String? androidName, String? iOSName}) async {
    try {
      await HomeWidget.updateWidget(
        androidName: androidName,
        iOSName: iOSName,
      );
    } catch (_) {}
  }
}

class HomeWidgetPayload {
  const HomeWidgetPayload({
    required this.nextContestTitle,
    required this.nextContestPlatform,
    required this.nextContestCountdown,
    required this.nextContestEpochMs,
    required this.streakDays,
    required this.streakTodaySolved,
    required this.streakDailyGoal,
    required this.updatedAtIso,
  });

  final String nextContestTitle;
  final String nextContestPlatform;
  final String nextContestCountdown;
  final int nextContestEpochMs;
  final int streakDays;
  final int streakTodaySolved;
  final int streakDailyGoal;
  final String updatedAtIso;
}

/// Pushes next contest countdown and current streak to shared native widget storage.
class HomeWidgetSync {
  HomeWidgetSync({HomeWidgetDriver? driver})
      : _driver = driver ?? NativeHomeWidgetDriver();

  static const String appGroupId = 'group.com.example.cpclient.widget';
  static const String androidProviderName = 'KronoHomeWidgetProvider';
  static const String iosWidgetKind = 'KronoHomeWidget';

  final HomeWidgetDriver _driver;
  bool _groupConfigured = false;

  static HomeWidgetPayload buildPayload({
    required List<Contest> contests,
    required StreakState streak,
    DateTime? now,
  }) {
    final clock = now ?? DateTime.now();
    final active = contests.where((c) => c.endTime.isAfter(clock)).toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));

    final next = active.isEmpty ? null : active.first;
    final countdown = next == null
        ? 'No contests'
        : next.isLiveAt(clock)
            ? 'LIVE NOW'
            : _formatDelta(next.startTime.difference(clock));

    return HomeWidgetPayload(
      nextContestTitle: next?.name ?? 'All caught up',
      nextContestPlatform:
          next != null ? _shortCode(next.platformId) : 'CODLY',
      nextContestCountdown: countdown,
      nextContestEpochMs: next?.startTime.millisecondsSinceEpoch ?? 0,
      streakDays: streak.currentStreak,
      streakTodaySolved: streak.todaySolved,
      streakDailyGoal: streak.dailyGoal,
      updatedAtIso: clock.toUtc().toIso8601String(),
    );
  }

  static String _shortCode(PlatformId id) {
    switch (id) {
      case PlatformId.codeforces:
        return 'CF';
      case PlatformId.leetcode:
        return 'LC';
      case PlatformId.codechef:
        return 'CC';
      case PlatformId.atcoder:
        return 'AC';
      default:
        return Platforms.of(id).name;
    }
  }

  static String _formatDelta(Duration diff) {
    if (diff.isNegative) return 'LIVE NOW';
    final days = diff.inDays;
    final hours = diff.inHours.remainder(24);
    final mins = diff.inMinutes.remainder(60);
    if (days > 0) return 'in ${days}d ${hours}h';
    if (hours > 0) return 'in ${hours}h ${mins}m';
    return 'in ${mins.clamp(1, 59)}m';
  }

  Future<HomeWidgetPayload> push({
    required List<Contest> contests,
    required StreakState streak,
    DateTime? now,
  }) async {
    final payload = buildPayload(contests: contests, streak: streak, now: now);
    try {
      if (!_groupConfigured) {
        await _driver.setAppGroupId(appGroupId);
        _groupConfigured = true;
      }
      await Future.wait([
        _driver.saveData<String>('next_contest_title', payload.nextContestTitle),
        _driver.saveData<String>(
            'next_contest_platform', payload.nextContestPlatform),
        _driver.saveData<String>(
            'next_contest_countdown', payload.nextContestCountdown),
        _driver.saveData<int>(
            'next_contest_epoch_ms', payload.nextContestEpochMs),
        _driver.saveData<int>('streak_days', payload.streakDays),
        _driver.saveData<int>('streak_today_solved', payload.streakTodaySolved),
        _driver.saveData<int>('streak_daily_goal', payload.streakDailyGoal),
        _driver.saveData<String>('updated_at', payload.updatedAtIso),
      ]);
      await _driver.updateWidget(
        androidName: androidProviderName,
        iOSName: iosWidgetKind,
      );
    } catch (e) {
      debugPrint('[HomeWidgetSync] skipped cleanly: $e');
    }
    return payload;
  }
}

final homeWidgetSyncProvider = Provider<HomeWidgetSync>((ref) => HomeWidgetSync());
