import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../data/models/platform.dart';
import '../contests/contests_provider.dart';
import '../notifications/notification_service.dart';

enum AlertTone { spicy, professional }

class SettingsState {
  const SettingsState({
    this.notificationsEnabled = true,
    this.backgroundSyncEnabled = true,
    this.alertPlatforms = PlatformId.values,
    this.alertTone = AlertTone.spicy,
    this.quietHoursEnabled = false,
    this.quietStart = '23:00',
    this.quietEnd = '07:00',
  });

  final bool notificationsEnabled;
  final bool backgroundSyncEnabled;
  final List<PlatformId> alertPlatforms;
  final AlertTone alertTone;
  final bool quietHoursEnabled;
  final String quietStart;
  final String quietEnd;

  ({String title, String body}) get previewCopy {
    switch (alertTone) {
      case AlertTone.spicy:
        return (
          title: 'LOCK IN! Codeforces Div 2 in 10m',
          body: 'Close Reels, open your editor, and don\'t let @rivalfarm pass you.',
        );
      case AlertTone.professional:
        return (
          title: 'Starting in 10m: Codeforces Div 2',
          body: 'Codeforces round begins shortly. Confirm your setup is ready.',
        );
    }
  }

  SettingsState copyWith({
    bool? notificationsEnabled,
    bool? backgroundSyncEnabled,
    List<PlatformId>? alertPlatforms,
    AlertTone? alertTone,
    bool? quietHoursEnabled,
    String? quietStart,
    String? quietEnd,
  }) =>
      SettingsState(
        notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
        backgroundSyncEnabled:
            backgroundSyncEnabled ?? this.backgroundSyncEnabled,
        alertPlatforms: alertPlatforms ?? this.alertPlatforms,
        alertTone: alertTone ?? this.alertTone,
        quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
        quietStart: quietStart ?? this.quietStart,
        quietEnd: quietEnd ?? this.quietEnd,
      );
}

/// Port of useSettingsStore with Phase 2 smart alert controls.
class SettingsNotifier extends Notifier<SettingsState> {
  static const _notifKey = 'settings_notifications';
  static const _syncKey = 'settings_background_sync';
  static const _platformsKey = 'settings_alert_platforms';
  static const _toneKey = 'settings_alert_tone';
  static const _quietEnabledKey = 'settings_quiet_enabled';
  static const _quietStartKey = 'settings_quiet_start';
  static const _quietEndKey = 'settings_quiet_end';

  @override
  SettingsState build() {
    final store = ref.read(localStoreProvider);
    final rawPlatforms = store.getStringList(_platformsKey);
    final parsedPlatforms = rawPlatforms.isEmpty && !store.getBool('${_platformsKey}_set')
        ? PlatformId.values
        : [
            for (final raw in rawPlatforms)
              if (PlatformId.tryParse(raw) != null) PlatformId.tryParse(raw)!,
          ];
    final toneStr = store.getString(_toneKey);
    return SettingsState(
      notificationsEnabled: store.getBool(_notifKey, fallback: true),
      backgroundSyncEnabled: store.getBool(_syncKey, fallback: true),
      alertPlatforms: parsedPlatforms,
      alertTone: toneStr == 'professional'
          ? AlertTone.professional
          : AlertTone.spicy,
      quietHoursEnabled: store.getBool(_quietEnabledKey, fallback: false),
      quietStart: store.getString(_quietStartKey) ?? '23:00',
      quietEnd: store.getString(_quietEndKey) ?? '07:00',
    );
  }

  /// Turning alerts off cancels everything; turning them on re-schedules the
  /// reminders for contests the user already bell-toggled.
  Future<void> toggleNotifications(bool enabled) async {
    state = state.copyWith(notificationsEnabled: enabled);
    await ref.read(localStoreProvider).setBool(_notifKey, enabled);

    try {
      final service = ref.read(notificationServiceProvider);
      if (!enabled) {
        await service.cancelAll();
      } else {
        await service.requestPermission();
        await _rescheduleLocalAlerts();
      }
    } catch (_) {}
  }

  Future<void> toggleBackgroundSync(bool enabled) async {
    state = state.copyWith(backgroundSyncEnabled: enabled);
    await ref.read(localStoreProvider).setBool(_syncKey, enabled);
  }

  Future<void> toggleAlertPlatform(PlatformId platform, bool enabled) async {
    final next = List<PlatformId>.from(state.alertPlatforms);
    if (enabled) {
      if (!next.contains(platform)) next.add(platform);
    } else {
      next.remove(platform);
    }
    state = state.copyWith(alertPlatforms: next);
    final store = ref.read(localStoreProvider);
    await store.setBool('${_platformsKey}_set', true);
    await store.setStringList(_platformsKey, [for (final p in next) p.name]);
    await _rescheduleLocalAlerts();
  }

  Future<void> setAlertTone(AlertTone tone) async {
    state = state.copyWith(alertTone: tone);
    await ref.read(localStoreProvider).setString(_toneKey, tone.name);
    await _rescheduleLocalAlerts();
  }

  Future<void> setQuietHours({
    bool? enabled,
    String? start,
    String? end,
  }) async {
    state = state.copyWith(
      quietHoursEnabled: enabled ?? state.quietHoursEnabled,
      quietStart: start ?? state.quietStart,
      quietEnd: end ?? state.quietEnd,
    );
    final store = ref.read(localStoreProvider);
    await store.setBool(_quietEnabledKey, state.quietHoursEnabled);
    await store.setString(_quietStartKey, state.quietStart);
    await store.setString(_quietEndKey, state.quietEnd);
    await _rescheduleLocalAlerts();
  }

  Future<void> _rescheduleLocalAlerts() async {
    try {
      await ref.read(notificationServiceProvider).scheduleAll(
            ref.read(contestsProvider).contests,
            enabled: state.notificationsEnabled,
            allowedPlatforms: state.alertPlatforms,
            spicyTone: state.alertTone == AlertTone.spicy,
            quietHoursEnabled: state.quietHoursEnabled,
            quietStart: state.quietStart,
            quietEnd: state.quietEnd,
          );
    } catch (_) {}
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, SettingsState>(SettingsNotifier.new);
