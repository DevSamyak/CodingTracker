import 'dart:async';
import 'dart:convert';

import 'package:cpclient/app.dart';
import 'package:cpclient/core/storage/local_store.dart';
import 'package:cpclient/core/theme/accent_palette.dart';
import 'package:cpclient/core/theme/app_theme.dart';
import 'package:cpclient/data/api/krono_api.dart';
import 'package:cpclient/data/models/coach_report.dart';
import 'package:cpclient/data/models/contest.dart';
import 'package:cpclient/data/models/history.dart';
import 'package:cpclient/data/models/platform.dart';
import 'package:cpclient/data/models/potd.dart';
import 'package:cpclient/data/models/unified_profile.dart';
import 'package:cpclient/features/coach/coach_screen.dart';
import 'package:cpclient/features/home/home_widget_sync.dart';
import 'package:cpclient/features/notifications/fcm_bridge.dart';
import 'package:cpclient/features/notifications/notification_service.dart';
import 'package:cpclient/features/profile/contest_history.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _InMemoryStore implements LocalStore {
  _InMemoryStore({bool onboarded = true}) {
    _kv['krono_onboarding_completed'] = onboarded;
  }

  final Map<String, UnifiedProfile> _profiles = {};
  final Map<String, UnifiedProfile> _rivals = {};
  final Map<String, Contest> _contests = {};
  final Map<String, Object?> _kv = {};

  @override
  Future<void> clearProfiles() async => _profiles.clear();

  @override
  Future<void> deleteProfile(String id) async => _profiles.remove(id);

  @override
  Future<void> deleteRival(String id) async => _rivals.remove(id);

  @override
  bool getBool(String key, {bool fallback = false}) =>
      _kv[key] is bool ? _kv[key]! as bool : fallback;

  @override
  DateTime? getDateTime(String key) {
    final raw = getString(key);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  @override
  int getInt(String key, {int fallback = 0}) =>
      _kv[key] is int ? _kv[key]! as int : fallback;

  @override
  Map<String, dynamic>? getJson(String key) {
    final raw = getString(key);
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  @override
  List<UnifiedProfile> getProfiles() => _profiles.values.toList();

  @override
  List<UnifiedProfile> getRivals() => _rivals.values.toList();

  @override
  String? getString(String key) => _kv[key] as String?;

  @override
  List<String> getStringList(String key) {
    final v = _kv[key];
    return v is List ? v.map((e) => e.toString()).toList() : const [];
  }

  @override
  List<Contest> getUpcomingContests() => _contests.values.toList();

  @override
  Future<void> saveContest(Contest c) async => _contests[c.id] = c;

  @override
  Future<void> saveProfile(UnifiedProfile p) async => _profiles[p.id] = p;

  @override
  Future<void> saveRival(UnifiedProfile p) async => _rivals[p.id] = p;

  @override
  Future<void> setBool(String key, bool value) async => _kv[key] = value;

  @override
  Future<void> setDateTime(String key, DateTime value) async =>
      setString(key, value.toUtc().toIso8601String());

  @override
  Future<void> setInt(String key, int value) async => _kv[key] = value;

  @override
  Future<void> setJson(String key, Map<String, dynamic> value) =>
      setString(key, jsonEncode(value));

  @override
  Future<void> setString(String key, String value) async => _kv[key] = value;

  @override
  Future<void> setStringList(String key, List<String> value) async =>
      _kv[key] = List<String>.from(value);

  @override
  Future<void> upsertContests(List<Contest> incoming) async {
    for (final c in incoming) {
      _contests[c.id] = c;
    }
  }
}

class _FakeNoopPushDriver implements PushMessagingDriver {
  @override
  Future<bool> initialize() async => false;

  @override
  Future<String?> getToken() async => null;

  @override
  Stream<IncomingPushMessage> get onForegroundMessage => const Stream.empty();

  @override
  Stream<IncomingPushMessage> get onMessageOpenedApp => const Stream.empty();

  @override
  Future<IncomingPushMessage?> getInitialMessage() async => null;

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Future<void> subscribeToTopic(String topic) async {}

  @override
  Future<void> unsubscribeFromTopic(String topic) async {}
}

class _FakeNoopWidgetDriver implements HomeWidgetDriver {
  @override
  Future<void> saveData<T>(String id, T data) async {}

  @override
  Future<void> setAppGroupId(String groupId) async {}

  @override
  Future<void> updateWidget({String? androidName, String? iOSName}) async {}
}

class _FakeNavigationApi extends KronoApi {
  _FakeNavigationApi(this._report, {this.completer}) : super(Dio());

  final ContestCoachReport _report;
  final Completer<ContestCoachReport>? completer;
  int coachCalls = 0;
  ({PlatformId platform, String handle, String contestId})? lastCoachRequest;

  @override
  Future<void> warmUp() async {}

  @override
  Future<BatchSyncResponse> batchWithMeta(
    List<({PlatformId platform, String handle})> items, {
    bool force = false,
  }) async =>
      BatchSyncResponse(
        results: const <BatchResult>[],
        degradedProviders: const [],
        syncedAt: DateTime.now(),
      );

  @override
  Future<ContestsResponse> contests({
    List<PlatformId>? platforms,
    bool force = false,
  }) async =>
      ContestsResponse(
        contests: const [],
        warnings: const [],
        fetchedAt: DateTime.now(),
      );

  @override
  Future<PotdResponse> potd() async => const PotdResponse();

  @override
  Future<List<ContestResult>> contestHistory(
    PlatformId platform,
    String handle, {
    int limit = 20,
  }) async =>
      [
        ContestResult(
          event: 'Codeforces Round #2000',
          contestId: '2000',
          date: DateTime(2026, 12, 1),
          place: 412,
          ratingChange: 34,
          newRating: 1434,
        ),
      ];

  @override
  Future<ContestCoachReport> contestReview({
    required PlatformId platform,
    required String handle,
    required String contestId,
    bool forceRegenerate = false,
  }) async {
    coachCalls++;
    lastCoachRequest = (
      platform: platform,
      handle: handle,
      contestId: contestId,
    );
    if (completer != null) {
      return completer!.future;
    }
    return _report;
  }
}

ContestCoachReport _richSampleReport() => ContestCoachReport.fromJson({
      'platformId': 'codeforces',
      'handle': 'alice',
      'contestId': '2000',
      'analysisVersion': 2,
      'headline': '3 wrong attempts on Problem B cost you 38 minutes',
      'rankCostAnalysis':
          'You converted 2 of 3 attempted (67%, first AC at 12.0m). 3 wrong attempts on Problem B cost 38m penalty.',
      'immediateUpsolve': {
        'problemId': '2000B',
        'name': 'Greedy Trap',
        'rating': 1300,
        'tags': ['greedy', 'implementation'],
        'url': 'https://codeforces.com/contest/2000/problem/B',
        'reason': 'Finish the one that got away (3 WAs) • Greedy • 1300',
      },
      'sevenDayMicroPlan': [
        'Day 1: Revisit 2000B — Diagnose the 3 WA boundary cases and code an AC without the editorial.',
        'Day 2: Dynamic Programming Warmup — Solve 2 DP problems around 1400 in 40m.',
        'Day 3: 45-Min DP Sprint — Tackle 2 unseen 1300–1600 problems with <= 1 WA.',
        'Day 4: Speed Sprint — Solve two 1300 tasks in 40 minutes.',
        'Day 5: Greedy Reps — Practice invariant proofs on 2 problems.',
        'Day 6: 120-Min Virtual Contest — Full simulation: target First AC under 12m and 3+ solves.',
        'Day 7: 30-Min Mistake Audit — Review notes and re-solve 1 tricky pattern.',
      ],
      'recommendedProblems': [
        {
          'problemId': '1901B',
          'name': 'DP Staircase',
          'rating': 1400,
          'tags': ['dp'],
          'url': 'https://codeforces.com/problemset/problem/1901/B',
          'reason': 'Targets Problem C gap • Dynamic Programming • 1400',
        },
      ],
      'metrics': {
        'platformId': 'codeforces',
        'handle': 'alice',
        'contestId': '2000',
        'contestName': 'Codeforces Round #2000',
        'userRating': 1400,
        'solvedCount': 2,
        'totalProblems': 5,
        'attemptedCount': 3,
        'solveAccuracyPct': 66.7,
        'wrongSubmissions': 3,
        'timeToFirstAcMinutes': 12.0,
        'lastAcMinutes': 54.0,
        'contestDurationMinutes': 120,
        'totalPenaltyMinutesLost': 38,
        'performanceTrend': {
          'tier': 'Exceptional',
          'isFirstContest': false,
          'previousContestId': '1999',
          'previousContestName': 'Round #1999',
          'previousSolvedCount': 0,
          'deltaSolved': 2,
          'deltaRating': 64,
          'deltaWrongSubmissions': -1,
          'summary': 'Up from 0 solved in Round #1999; +64 rating.',
        },
        'weakestTags': ['dp', 'greedy'],
        'topicAccuracyMatrix': [
          {
            'tag': 'math',
            'ratingBand': '1200-1599',
            'attempted': 5,
            'solved': 4,
            'wrongAttempts': 1,
            'accuracyPct': 80.0,
          },
          {
            'tag': 'dp',
            'ratingBand': '1200-1599',
            'attempted': 9,
            'solved': 2,
            'wrongAttempts': 7,
            'accuracyPct': 22.2,
          },
        ],
        'problemBreakdown': [
          {
            'problemId': '2000A',
            'index': 'A',
            'name': 'Fast Warmup',
            'rating': 900,
            'tags': ['math'],
            'url': 'https://codeforces.com/contest/2000/problem/A',
            'solved': true,
            'attempts': 1,
            'wrongSubmissions': 0,
            'verdicts': ['OK'],
            'timeToAcMinutes': 12.0,
            'penaltyMinutesLost': 0,
          },
          {
            'problemId': '2000B',
            'index': 'B',
            'name': 'Greedy Trap',
            'rating': 1300,
            'tags': ['greedy'],
            'url': 'https://codeforces.com/contest/2000/problem/B',
            'solved': false,
            'attempts': 3,
            'wrongSubmissions': 3,
            'verdicts': ['WRONG_ANSWER'],
            'penaltyMinutesLost': 38,
          },
          {
            'problemId': '2000C',
            'index': 'C',
            'name': 'DP Staircase',
            'rating': 1500,
            'tags': ['dp'],
            'url': 'https://codeforces.com/contest/2000/problem/C',
            'solved': false,
            'attempts': 0,
            'wrongSubmissions': 0,
            'verdicts': [],
            'penaltyMinutesLost': 0,
          },
        ],
      },
      'provider': 'gemini',
      'cached': false,
      'createdAt': '2026-12-06T00:00:00Z',
    });

void _assertNoClinicalJargon(WidgetTester tester) {
  final allTexts = tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => (t.data ?? t.textSpan?.toPlainText() ?? '').toLowerCase());
  for (final value in allTexts) {
    expect(value.contains('autopsy'), isFalse, reason: 'Found Autopsy in: $value');
    expect(value.contains('matrix'), isFalse, reason: 'Found Matrix in: $value');
  }
}

void main() {
  group('Phase 3 navigation & humanized UI', () {
    testWidgets(
        'Analysis tab & Home spotlight card are visible on launch and navigate to humanized analysis',
        (tester) async {
      final store = _InMemoryStore(onboarded: true);
      await store.saveProfile(
        UnifiedProfile(
          id: 'codeforces:alice',
          platformId: PlatformId.codeforces,
          username: 'alice',
          rating: 1434,
          maxRating: 1434,
          problemsSolved: 210,
          lastUpdated: DateTime(2026, 12, 1),
        ),
      );
      final completer = Completer<ContestCoachReport>();
      final api = _FakeNavigationApi(_richSampleReport(), completer: completer);
      final push = FcmBridge(
        localNotifications: NotificationService(),
        driver: _FakeNoopPushDriver(),
        api: api,
        store: store,
      );
      final widgetSync = HomeWidgetSync(driver: _FakeNoopWidgetDriver());

      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            apiProvider.overrideWithValue(api),
            fcmBridgeProvider.overrideWithValue(push),
            homeWidgetSyncProvider.overrideWithValue(widgetSync),
            notificationServiceProvider.overrideWithValue(NotificationService()),
          ],
          child: const KronoApp(),
        ),
      );

      // Bounded pumps instead of pumpAndSettle (LiveDot / infinite animations may exist elsewhere).
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      // Entry point 1 & 2 visible on launch: Analysis tab & Home Spotlight Card
      expect(find.text('Analysis'), findsOneWidget);
      expect(find.text('Contest Analysis'), findsOneWidget);
      expect(find.text('Analyze your latest contest'), findsOneWidget);
      expect(api.coachCalls, 0);
      _assertNoClinicalJargon(tester);

      // Tap Home Spotlight Card -> opens /coach (Analysis tab) in idle ready state (0 calls)
      await tester.tap(find.text('Analyze your latest contest'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('CONTEST ANALYSIS'), findsOneWidget);
      expect(find.text('Codeforces'), findsOneWidget);
      expect(find.text('AtCoder'), findsOneWidget);
      expect(find.text('LeetCode'), findsOneWidget);
      expect(find.text('Analyze Contest'), findsOneWidget);
      expect(find.text('Ready when you are'), findsOneWidget);
      expect(api.coachCalls, 0);

      // Switching platforms triggers 0 coach API calls
      await tester.tap(find.text('AtCoder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(api.coachCalls, 0);
      await tester.tap(find.text('Codeforces'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(api.coachCalls, 0);

      // Selecting a recent contest chip ONLY selects it (0 calls until Analyze Contest is tapped)
      expect(find.text('Codeforces Round #2000'), findsOneWidget);
      await tester.tap(find.text('Codeforces Round #2000'));
      await tester.pump(const Duration(milliseconds: 60));
      expect(api.coachCalls, 0);
      expect(find.text('Selected: Codeforces Round #2000'), findsOneWidget);

      // Explicit tap on Analyze Contest triggers stepped waiting animation + 1 API call
      await tester.tap(find.text('Analyze Contest'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(api.coachCalls, 1);
      expect(find.text('Fetching contest submissions...'), findsWidgets);

      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Analyzing penalty & weak topics...'), findsWidgets);

      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Building your 7-day roadmap...'), findsWidgets);

      // Deliver response -> transitions cleanly out of waiting animation into all 4 sections
      completer.complete(_richSampleReport());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 650));

      // Section 1: Hero Insight Card metrics & previous-contest comparison badge
      expect(
        find.text('3 wrong attempts on Problem B cost you 38 minutes'),
        findsOneWidget,
      );
      expect(find.text('★ Exceptional'), findsOneWidget);
      expect(find.text('2 / 5'), findsOneWidget);
      expect(find.text('2 / 3 attempted (67%)'), findsOneWidget);
      expect(find.text('3 WAs • 38m'), findsOneWidget);
      expect(find.text('First AC 12m • Last AC 54m / 120m'), findsOneWidget);

      // Section 2: Strengths & Focus Areas (accepted vs attempted-failed vs missed)
      expect(find.text('YOUR STRENGTHS & FOCUS AREAS'), findsOneWidget);
      expect(find.text("What's Clicking"), findsOneWidget);
      expect(find.text('Where to Level Up'), findsOneWidget);
      expect(find.text('A (12m, clean)'), findsOneWidget);
      expect(find.text('ATTEMPTED BUT FAILED'), findsOneWidget);
      expect(find.text('Attempted • 3 WAs'), findsOneWidget);
      expect(find.text('MISSED / NEXT UNSOLVED'), findsOneWidget);
      expect(find.text('Missed'), findsOneWidget);
      expect(find.text('Strong'), findsOneWidget);
      expect(find.text('Building'), findsOneWidget);

      // Section 3: Interactive Upsolve Quests + Finish the One That Got Away + persisted completion
      expect(find.text('0 of 2 mastered'), findsOneWidget);
      expect(find.text('Finish the One That Got Away'), findsOneWidget);
      expect(find.text('Greedy Trap'), findsOneWidget);
      expect(find.text('DP Staircase'), findsWidgets);

      // Scroll Upsolve Quests into view, then toggle first quest checkmark
      await tester.drag(find.byType(ListView).first, const Offset(0, -450));
      await tester.pump(const Duration(milliseconds: 100));

      final checkTargets = find.byWidgetPredicate(
        (w) =>
            w is AnimatedContainer &&
            w.constraints?.maxWidth == 24 &&
            w.constraints?.maxHeight == 24,
      );
      expect(checkTargets, findsNWidgets(2));
      await tester.tap(checkTargets.first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('1 of 2 mastered'), findsOneWidget);

      // Section 4: Scroll down to verify 7-Day Roadmap timeline (time sprints + virtual contest)
      await tester.drag(find.byType(ListView).first, const Offset(0, -700));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('7-DAY ROADMAP'), findsOneWidget);
      expect(find.text('DAY 1'), findsOneWidget);
      expect(find.text('120-Min Virtual Contest'), findsOneWidget);

      // Zero clinical Autopsy / Matrix jargon anywhere in UI
      _assertNoClinicalJargon(tester);
    });

    testWidgets(
        'ContestHistory renders Analyze pill and pre-fills /coach without auto-fetching',
        (tester) async {
      final store = _InMemoryStore(onboarded: true);
      final api = _FakeNavigationApi(_richSampleReport());
      final profile = UnifiedProfile(
        id: 'codeforces:alice',
        platformId: PlatformId.codeforces,
        username: 'alice',
        rating: 1434,
        maxRating: 1434,
        problemsSolved: 210,
        lastUpdated: DateTime(2026, 12, 1),
      );

      final router = GoRouter(
        initialLocation: '/history',
        routes: [
          GoRoute(
            path: '/history',
            builder: (_, __) => Scaffold(
              body: SingleChildScrollView(
                child: ContestHistory(profile: profile),
              ),
            ),
          ),
          GoRoute(
            path: '/coach',
            builder: (_, state) {
              final q = state.uri.queryParameters;
              return ContestCoachScreen(
                platform: PlatformId.tryParse(q['platform']) ??
                    PlatformId.codeforces,
                handle: q['handle'] ?? '',
                contestId: q['contestId'] ?? '',
                contestName: q['contestName'],
              );
            },
          ),
        ],
      );

      tester.view.physicalSize = const Size(500, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            apiProvider.overrideWithValue(api),
          ],
          child: MaterialApp.router(
            theme: buildTheme(isDark: false, accent: AccentName.emerald),
            routerConfig: router,
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(find.text('Analyze'), findsOneWidget);
      expect(find.text('Autopsy'), findsNothing);

      // Navigates pre-filled cleanly in idle ready state (0 API calls)
      await tester.tap(find.text('Analyze'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(api.coachCalls, 0);
      expect(find.text('Selected: Codeforces Round #2000'), findsOneWidget);

      // User explicitly taps Analyze Contest -> calls API exactly once
      await tester.tap(find.text('Analyze Contest'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(api.coachCalls, 1);
      expect(api.lastCoachRequest, (
        platform: PlatformId.codeforces,
        handle: 'alice',
        contestId: '2000',
      ));
      expect(
        find.text('3 wrong attempts on Problem B cost you 38 minutes'),
        findsOneWidget,
      );
      _assertNoClinicalJargon(tester);
    });
  });
}
