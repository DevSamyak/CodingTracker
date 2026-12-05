import 'dart:async';
import 'dart:convert';

import 'package:cpclient/core/storage/local_store.dart';
import 'package:cpclient/core/theme/accent_palette.dart';
import 'package:cpclient/core/theme/app_theme.dart';
import 'package:cpclient/data/api/krono_api.dart';
import 'package:cpclient/data/models/contest.dart';
import 'package:cpclient/data/models/platform.dart';
import 'package:cpclient/data/models/unified_profile.dart';
import 'package:cpclient/features/home/home_widget_sync.dart';
import 'package:cpclient/features/home/streak_provider.dart';
import 'package:cpclient/features/notifications/fcm_bridge.dart';
import 'package:cpclient/features/notifications/notification_service.dart';
import 'package:cpclient/features/settings/settings_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryLocalStore implements LocalStore {
  final Map<String, UnifiedProfile> _profiles = {};
  final Map<String, UnifiedProfile> _rivals = {};
  final Map<String, Contest> _contests = {};
  final Map<String, Object?> _kv = {};

  @override
  List<UnifiedProfile> getProfiles() => _profiles.values.toList();

  @override
  Future<void> saveProfile(UnifiedProfile p) async => _profiles[p.id] = p;

  @override
  Future<void> deleteProfile(String id) async => _profiles.remove(id);

  @override
  Future<void> clearProfiles() async => _profiles.clear();

  @override
  List<UnifiedProfile> getRivals() => _rivals.values.toList();

  @override
  Future<void> saveRival(UnifiedProfile p) async => _rivals[p.id] = p;

  @override
  Future<void> deleteRival(String id) async => _rivals.remove(id);

  @override
  List<Contest> getUpcomingContests() => _contests.values.toList();

  @override
  Future<void> saveContest(Contest c) async => _contests[c.id] = c;

  @override
  Future<void> upsertContests(List<Contest> incoming) async {
    for (final c in incoming) {
      _contests[c.id] = c;
    }
  }

  @override
  bool getBool(String key, {bool fallback = false}) {
    final v = _kv[key];
    return v is bool ? v : fallback;
  }

  @override
  Future<void> setBool(String key, bool value) async => _kv[key] = value;

  @override
  String? getString(String key) {
    final v = _kv[key];
    return v is String ? v : null;
  }

  @override
  Future<void> setString(String key, String value) async => _kv[key] = value;

  @override
  int getInt(String key, {int fallback = 0}) {
    final v = _kv[key];
    return v is int ? v : fallback;
  }

  @override
  Future<void> setInt(String key, int value) async => _kv[key] = value;

  @override
  List<String> getStringList(String key) {
    final v = _kv[key];
    return v is List ? v.map((e) => e.toString()).toList() : const [];
  }

  @override
  Future<void> setStringList(String key, List<String> value) async =>
      _kv[key] = List<String>.from(value);

  @override
  Map<String, dynamic>? getJson(String key) {
    final raw = getString(key);
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  @override
  Future<void> setJson(String key, Map<String, dynamic> value) =>
      setString(key, jsonEncode(value));

  @override
  DateTime? getDateTime(String key) {
    final raw = getString(key);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  @override
  Future<void> setDateTime(String key, DateTime value) =>
      setString(key, value.toUtc().toIso8601String());
}

class _FakeKronoApi extends KronoApi {
  _FakeKronoApi() : super(Dio());

  final List<Map<String, dynamic>> registerCalls = [];
  final List<Map<String, dynamic>> preferenceCalls = [];

  @override
  Future<void> warmUp() async {}

  @override
  Future<Map<String, dynamic>> registerNotificationDevice({
    required String token,
    String? deviceId,
    required String timezone,
    required List<PlatformId> platforms,
    String? quietStart,
    String? quietEnd,
    required String tone,
    int dailyCap = 3,
    List<({PlatformId platform, String handle})>? handles,
    List<({PlatformId platform, String handle, int? lastRating})>? rivals,
    bool? streakActiveToday,
  }) async {
    final payload = {
      'token': token,
      'deviceId': deviceId,
      'timezone': timezone,
      'platforms': [for (final p in platforms) p.name],
      'quietStart': quietStart,
      'quietEnd': quietEnd,
      'tone': tone,
      'dailyCap': dailyCap,
    };
    registerCalls.add(payload);
    return payload;
  }

  @override
  Future<Map<String, dynamic>> updateNotificationPreferences({
    required String token,
    String? timezone,
    List<PlatformId>? platforms,
    String? quietStart,
    String? quietEnd,
    bool clearQuietHours = false,
    String? tone,
    int? dailyCap,
    List<({PlatformId platform, String handle})>? handles,
    List<({PlatformId platform, String handle, int? lastRating})>? rivals,
    bool? streakActiveToday,
  }) async {
    final payload = {
      'token': token,
      if (platforms != null) 'platforms': [for (final p in platforms) p.name],
      if (tone != null) 'tone': tone,
      'clearQuietHours': clearQuietHours,
    };
    preferenceCalls.add(payload);
    return payload;
  }
}

class _FakePushDriver implements PushMessagingDriver {
  final List<String> subscribed = [];
  final List<String> unsubscribed = [];
  final StreamController<String> tokenCtrl = StreamController.broadcast();
  final StreamController<IncomingPushMessage> fgCtrl =
      StreamController.broadcast();
  final StreamController<IncomingPushMessage> openCtrl =
      StreamController.broadcast();

  @override
  Future<bool> initialize() async => true;

  @override
  Future<String?> getToken() async => 'fcm-fake-token';

  @override
  Stream<String> get onTokenRefresh => tokenCtrl.stream;

  @override
  Stream<IncomingPushMessage> get onForegroundMessage => fgCtrl.stream;

  @override
  Stream<IncomingPushMessage> get onMessageOpenedApp => openCtrl.stream;

  @override
  Future<IncomingPushMessage?> getInitialMessage() async => null;

  @override
  Future<void> subscribeToTopic(String topic) async => subscribed.add(topic);

  @override
  Future<void> unsubscribeFromTopic(String topic) async =>
      unsubscribed.add(topic);

  Future<void> close() async {
    await tokenCtrl.close();
    await fgCtrl.close();
    await openCtrl.close();
  }
}

class _FakeNotificationService extends NotificationService {
  final List<({String title, String body, String route})> shownAlerts = [];

  @override
  Future<void> init() async {}

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> scheduleAll(List<Contest> contests, {required bool enabled}) async {}

  @override
  Future<void> showRemoteAlert({
    required String title,
    required String body,
    String route = '/contests',
    String? dedupeTag,
  }) async {
    shownAlerts.add((title: title, body: body, route: route));
  }
}

class _FakeWidgetDriver implements HomeWidgetDriver {
  final Map<String, Object?> saved = {};
  int updateCalls = 0;

  @override
  Future<void> setAppGroupId(String groupId) async {
    saved['__group__'] = groupId;
  }

  @override
  Future<void> saveData<T>(String id, T data) async {
    saved[id] = data;
  }

  @override
  Future<void> updateWidget({String? androidName, String? iOSName}) async {
    updateCalls++;
  }
}

void main() {
  late _MemoryLocalStore store;

  setUp(() {
    store = _MemoryLocalStore();
  });

  group('Phase 2 retention & home widget', () {
    test('FcmBridge subscribes/unsubscribes topics and routes opened notifications',
        () async {
      final driver = _FakePushDriver();
      final notif = _FakeNotificationService();
      final api = _FakeKronoApi();
      final navigated = <String>[];
      final bridge = FcmBridge(
        localNotifications: notif,
        store: store,
        api: api,
        driver: driver,
      );

      await bridge.start(
        onNavigate: navigated.add,
        initialPlatforms: const [PlatformId.codeforces, PlatformId.leetcode],
        notificationsEnabled: true,
        tone: 'spicy',
      );

      expect(driver.subscribed, ['alerts_codeforces', 'alerts_leetcode']);
      expect(api.registerCalls.length, 1);
      expect(api.registerCalls.first['token'], 'fcm-fake-token');

      driver.fgCtrl.add(
        const IncomingPushMessage(
          title: 'LOCK IN!',
          body: 'Starts in 10m',
          data: {'route': '/contests'},
        ),
      );
      driver.openCtrl.add(
        const IncomingPushMessage(
          title: 'Overtake!',
          body: 'Passed you',
          data: {'route': '/rivals'},
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(notif.shownAlerts.length, 1);
      expect(navigated, ['/rivals']);

      await bridge.syncTopics(const [PlatformId.codeforces], enabled: true);
      expect(driver.unsubscribed, ['alerts_leetcode']);

      await bridge.dispose();
      await driver.close();
    });

    test('HomeWidgetSync computes countdown and streak payload cleanly',
        () async {
      final driver = _FakeWidgetDriver();
      final sync = HomeWidgetSync(driver: driver);
      final now = DateTime.utc(2026, 12, 5, 12, 0);

      final payload = await sync.push(
        now: now,
        contests: [
          Contest(
            id: 'cf:999',
            externalId: '999',
            platformId: PlatformId.codeforces,
            name: 'Codeforces Round 999',
            startTime: now.add(const Duration(hours: 2, minutes: 15)),
            endTime: now.add(const Duration(hours: 4, minutes: 15)),
            durationSeconds: 7200,
            url: 'https://codeforces.com/contests/999',
          ),
        ],
        streak: const StreakState(
          currentStreak: 5,
          bestStreak: 12,
          dailyGoal: 3,
        ),
      );

      expect(payload.nextContestTitle, 'Codeforces Round 999');
      expect(payload.nextContestPlatform, 'CF');
      expect(payload.nextContestCountdown, 'in 2h 15m');
      expect(payload.streakDays, 5);
      expect(driver.saved['next_contest_title'], 'Codeforces Round 999');
      expect(driver.saved['streak_days'], 5);
      expect(driver.updateCalls, 1);
    });

    testWidgets('SettingsScreen renders smart alert controls and live tone preview',
        (tester) async {
      final fakeNotif = _FakeNotificationService();
      final fakeApi = _FakeKronoApi();
      final fakeDriver = _FakePushDriver();
      final bridge = FcmBridge(
        localNotifications: fakeNotif,
        store: store,
        api: fakeApi,
        driver: fakeDriver,
      );
      addTearDown(() async {
        await bridge.dispose();
        await fakeDriver.close();
      });

      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            notificationServiceProvider.overrideWithValue(fakeNotif),
            apiProvider.overrideWithValue(fakeApi),
            fcmBridgeProvider.overrideWithValue(bridge),
          ],
          child: MaterialApp(
            theme: buildTheme(isDark: false, accent: AccentName.emerald),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Platform Alert Channels'), findsOneWidget);
      expect(find.text('Spicy'), findsOneWidget);
      expect(find.text('Professional'), findsOneWidget);
      expect(find.text('PREVIEW · SPICY'), findsOneWidget);

      await tester.ensureVisible(find.text('Professional'));
      await tester.tap(find.text('Professional'));
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('PREVIEW · PROFESSIONAL'), findsOneWidget);
      expect(store.getString('settings_alert_tone'), 'professional');
    });
  });
}
