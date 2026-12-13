import 'dart:async';

import 'package:cpclient/core/storage/local_store.dart';
import 'package:cpclient/core/theme/accent_palette.dart';
import 'package:cpclient/core/theme/app_theme.dart';
import 'package:cpclient/data/api/krono_api.dart';
import 'package:cpclient/features/contests/contests_screen.dart';
import 'package:cpclient/data/models/contest.dart';
import 'package:cpclient/data/models/platform.dart';
import 'package:cpclient/features/home/home_widget_sync.dart';
import 'package:cpclient/features/home/streak_provider.dart';
import 'package:cpclient/features/notifications/fcm_bridge.dart';
import 'package:cpclient/features/notifications/notification_service.dart';
import 'package:cpclient/features/settings/settings_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'memory_store.dart';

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
  late MemoryStore store;

  setUp(() {
    store = MemoryStore();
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

      var tone = 'spicy';
      await bridge.start(
        onNavigate: navigated.add,
        syncDevice: () => bridge.syncRegistration(
          platforms: const [PlatformId.codeforces, PlatformId.leetcode],
          notificationsEnabled: true,
          tone: tone,
        ),
      );

      expect(driver.subscribed, ['alerts_codeforces', 'alerts_leetcode']);
      expect(api.registerCalls.length, 1);
      expect(api.registerCalls.first['token'], 'fcm-fake-token');

      tone = 'professional';
      driver.tokenCtrl.add('rotated-test-token');
      await Future<void>.delayed(Duration.zero);
      expect(api.registerCalls.last['token'], 'rotated-test-token');
      expect(api.registerCalls.last['tone'], 'professional');
      expect(driver.subscribed, hasLength(2));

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

    testWidgets('Contest filters show four platforms and retry a failed fetch', (tester) async {
      final dio = Dio();
      var requests = 0;
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        expect(options.path, '/api/v1/contests');
        if (++requests == 1) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ));
          return;
        }
        handler.resolve(Response(
          requestOptions: options,
          data: {'contests': [], 'warnings': [], 'fetchedAt': '2026-12-13T12:00:00Z'},
        ));
      }));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          localStoreProvider.overrideWithValue(store),
          apiProvider.overrideWithValue(KronoApi(dio)),
          notificationServiceProvider.overrideWithValue(_FakeNotificationService()),
        ],
        child: MaterialApp(
          theme: buildTheme(isDark: true, accent: AccentName.blue),
          home: const Scaffold(body: ContestsScreen()),
        ),
      ));
      await tester.pumpAndSettle();
      expect(PlatformId.values.map((p) => p.name), ['codeforces', 'leetcode', 'codechef', 'atcoder']);
      for (final platform in PlatformId.values) {
        expect(find.text(Platforms.of(platform).name), findsOneWidget);
      }
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(requests, 2);
      expect(find.text('No contests found'), findsOneWidget);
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
