import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../contests/contests_provider.dart';
import '../notifications/notification_service.dart';

class SettingsState {
  const SettingsState({
    this.notificationsEnabled = true,
    this.backgroundSyncEnabled = true,
  });

  final bool notificationsEnabled;
  final bool backgroundSyncEnabled;

  SettingsState copyWith({bool? notificationsEnabled, bool? backgroundSyncEnabled}) =>
      SettingsState(
        notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
        backgroundSyncEnabled: backgroundSyncEnabled ?? this.backgroundSyncEnabled,
      );
}

/// Port of useSettingsStore.
class SettingsNotifier extends Notifier<SettingsState> {
  static const _notifKey = 'settings_notifications';
  static const _syncKey = 'settings_background_sync';

  @override
  SettingsState build() {
    final store = ref.read(localStoreProvider);
    return SettingsState(
      notificationsEnabled: store.getBool(_notifKey, fallback: true),
      backgroundSyncEnabled: store.getBool(_syncKey, fallback: true),
    );
  }

  /// Turning alerts off cancels everything; turning them on re-schedules the
  /// reminders for contests the user already bell-toggled.
  Future<void> toggleNotifications(bool enabled) async {
    state = state.copyWith(notificationsEnabled: enabled);
    await ref.read(localStoreProvider).setBool(_notifKey, enabled);

    final service = ref.read(notificationServiceProvider);
    if (!enabled) {
      await service.cancelAll();
      return;
    }
    await service.requestPermission();
    await service.scheduleAll(
      ref.read(contestsProvider).contests,
      enabled: true,
    );
  }

  Future<void> toggleBackgroundSync(bool enabled) async {
    state = state.copyWith(backgroundSyncEnabled: enabled);
    await ref.read(localStoreProvider).setBool(_syncKey, enabled);
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, SettingsState>(SettingsNotifier.new);
