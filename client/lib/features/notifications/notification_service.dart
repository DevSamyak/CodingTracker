import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../data/models/contest.dart';

enum ReminderResult { scheduled, disabled, permissionDenied, tooLate, unavailable }

/// Local contest reminders. Port of services/notificationService.ts:
/// reminders fire 60 and 15 minutes before start, only for contests the user
/// bell-toggled, capped at 50 so iOS' 64-notification limit is never hit.
class NotificationService {
  NotificationService();

  static const List<int> reminderMinutes = [60, 15];
  static const int _maxScheduled = 50;
  static const String _channelId = 'contest_reminders';
  static const String _channelName = 'Contest Reminders';
  static const String _channelDescription =
      'Reminders before upcoming competitive programming contests';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;
  void Function(String route)? _onNavigate;

  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDescription,
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: false,
      presentSound: true,
    ),
  );

  void attachNavigationHandler(void Function(String route) handler) {
    _onNavigate = handler;
  }

  Future<void> init() async {
    if (_ready) return;
    try {
      tzdata.initializeTimeZones();
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        const InitializationSettings(android: android, iOS: darwin),
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload != null && payload.startsWith('/')) {
            _onNavigate?.call(payload);
          } else if (payload != null && payload.isNotEmpty) {
            _onNavigate?.call('/contests');
          }
        },
      );
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(
            const AndroidNotificationChannel(
              _channelId,
              _channelName,
              description: _channelDescription,
              importance: Importance.high,
            ),
          );
      _ready = true;
    } catch (e) {
      if (kDebugMode) debugPrint('[Notifications] init failed: $e');
    }
  }

  /// Stable 31-bit id per (contest, minutes) so reminders can be cancelled later.
  /// (`String.hashCode` is not stable across app launches, so this uses FNV-1a.)
  @visibleForTesting
  static int notificationId(String contestId, int minutes) {
    var hash = 0x811C9DC5;
    for (final unit in '$contestId|$minutes'.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }

  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      if (Platform.isAndroid) {
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        if (await android?.areNotificationsEnabled() ?? false) return true;
        return await android?.requestNotificationsPermission() ?? false;
      }
      if (Platform.isIOS) {
        final ios = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        return await ios?.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[Notifications] requestPermission failed: $e');
    }
    return false;
  }

  /// Exact alarms need a user-granted permission on Android 12+; fall back to
  /// inexact (a few minutes of slack) when it has not been granted.
  Future<AndroidScheduleMode> _scheduleMode() async {
    if (!Platform.isAndroid) return AndroidScheduleMode.exactAllowWhileIdle;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final canExact = await android?.canScheduleExactNotifications() ?? false;
    return canExact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  Future<int> _scheduleContest(Contest c, AndroidScheduleMode mode) async {
    var count = 0;
    final now = DateTime.now();
    for (final minutes in reminderMinutes) {
      final trigger = c.startTime.subtract(Duration(minutes: minutes));
      if (!trigger.isAfter(now)) continue;
      try {
        await _plugin.zonedSchedule(
          notificationId(c.id, minutes),
          '🏆 ${c.name}',
          'Starts in $minutes minutes! Open Codly to join.',
          tz.TZDateTime.from(trigger, tz.UTC),
          _details,
          androidScheduleMode: mode,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          payload: c.id,
        );
        count++;
      } catch (e) {
        if (kDebugMode) debugPrint('[Notifications] schedule failed for ${c.id}: $e');
      }
    }
    return count;
  }

  Future<void> cancelReminder(Contest c) async {
    if (!_ready) return;
    for (final minutes in reminderMinutes) {
      try {
        await _plugin.cancel(notificationId(c.id, minutes));
      } catch (_) {}
    }
  }

  Future<void> cancelAll() async {
    if (!_ready) return;
    try {
      await _plugin.cancelAll();
    } catch (e) {
      if (kDebugMode) debugPrint('[Notifications] cancelAll failed: $e');
    }
  }

  /// Displays a foreground remote push notification as a heads-up local alert.
  Future<void> showRemoteAlert({
    required String title,
    required String body,
    String route = '/contests',
    String? dedupeTag,
  }) async {
    if (!_ready) return;
    try {
      final id = notificationId(dedupeTag ?? '$title|$body', 0);
      await _plugin.show(id, title, body, _details, payload: route);
    } catch (e) {
      if (kDebugMode) debugPrint('[Notifications] showRemoteAlert failed: $e');
    }
  }

  /// Bell-icon toggle for a single contest.
  Future<ReminderResult> scheduleReminder(
    Contest contest, {
    required bool enabled,
  }) async {
    if (!_ready) return ReminderResult.unavailable;
    await cancelReminder(contest); // never double-schedule
    if (!enabled) return ReminderResult.disabled;
    if (!await requestPermission()) return ReminderResult.permissionDenied;
    if (!contest.startTime.isAfter(DateTime.now())) {
      return ReminderResult.tooLate;
    }
    final scheduled = await _scheduleContest(contest, await _scheduleMode());
    return scheduled > 0 ? ReminderResult.scheduled : ReminderResult.tooLate;
  }

  /// Re-creates every reminder after a contest sync (times can change upstream).
  Future<void> scheduleAll(List<Contest> contests, {required bool enabled}) async {
    if (!_ready) return;
    if (!enabled) {
      await cancelAll();
      return;
    }
    final wanted = contests.where((c) => c.reminderSet).toList();
    if (wanted.isEmpty) {
      await cancelAll();
      return;
    }
    // Do not prompt here; the permission is requested when the user sets a reminder.
    if (Platform.isAndroid) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (!(await android?.areNotificationsEnabled() ?? false)) return;
    }
    await cancelAll();
    final mode = await _scheduleMode();
    var scheduled = 0;
    for (final c in wanted) {
      if (scheduled >= _maxScheduled) break;
      scheduled += await _scheduleContest(c, mode);
    }
  }
}

final notificationServiceProvider = Provider<NotificationService>((ref) {
  throw UnimplementedError(
    'notificationServiceProvider must be overridden in main()',
  );
});
