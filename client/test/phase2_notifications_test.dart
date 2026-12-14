import 'package:cpclient/core/storage/local_store.dart';
import 'package:cpclient/core/theme/accent_palette.dart';
import 'package:cpclient/core/theme/app_theme.dart';
import 'package:cpclient/data/api/krono_api.dart';
import 'package:cpclient/features/contests/contests_screen.dart';
import 'package:cpclient/data/models/contest.dart';
import 'package:cpclient/data/models/platform.dart';
import 'package:cpclient/features/home/home_widget_sync.dart';
import 'package:cpclient/features/home/streak_provider.dart';
import 'package:cpclient/features/notifications/notification_service.dart';
import 'package:cpclient/features/settings/settings_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'memory_store.dart';

class _FakeKronoApi extends KronoApi {
  _FakeKronoApi() : super(Dio());

  @override
  Future<void> warmUp() async {}
}

class _FakeNotificationService extends NotificationService {
  @override
  Future<void> init() async {}

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> scheduleAll(
    List<Contest> contests, {
    required bool enabled,
    List<PlatformId>? allowedPlatforms,
    bool spicyTone = true,
    bool quietHoursEnabled = false,
    String quietStart = '23:00',
    String quietEnd = '07:00',
  }) async {}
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
    test('isInQuietHours handles overnight and daytime quiet windows', () {
      expect(
        isInQuietHours(
          DateTime(2026, 12, 5, 23, 30),
          enabled: true,
          start: '23:00',
          end: '07:00',
        ),
        isTrue,
      );
      expect(
        isInQuietHours(
          DateTime(2026, 12, 5, 14, 0),
          enabled: true,
          start: '23:00',
          end: '07:00',
        ),
        isFalse,
      );
      expect(
        isInQuietHours(
          DateTime(2026, 12, 5, 23, 30),
          enabled: false,
          start: '23:00',
          end: '07:00',
        ),
        isFalse,
      );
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

      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            notificationServiceProvider.overrideWithValue(fakeNotif),
            apiProvider.overrideWithValue(fakeApi),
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
