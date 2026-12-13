import 'dart:async';

import 'package:cpclient/app.dart';
import 'package:cpclient/core/storage/local_store.dart';
import 'package:cpclient/core/theme/accent_palette.dart';
import 'package:cpclient/core/theme/app_theme.dart';
import 'package:cpclient/data/api/api_exception.dart';
import 'package:cpclient/data/api/krono_api.dart';
import 'package:cpclient/data/models/coach_report.dart';
import 'package:cpclient/data/models/contest.dart';
import 'package:cpclient/data/models/history.dart';
import 'package:cpclient/data/models/platform.dart';
import 'package:cpclient/data/models/potd.dart';
import 'package:cpclient/data/models/unified_profile.dart';
import 'package:cpclient/features/coach/coach_screen.dart';
import 'package:cpclient/features/home/home_widget_sync.dart';
import 'package:cpclient/features/home/widgets/activity_hub.dart';
import 'package:cpclient/features/home/widgets/profile_carousel.dart';
import 'package:cpclient/features/notifications/fcm_bridge.dart';
import 'package:cpclient/features/notifications/notification_service.dart';
import 'package:cpclient/features/profile/contest_history.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'memory_store.dart';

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
  List<ContestResult>? history;
  ApiException? error;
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
      history ??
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
    if (error != null) throw error!;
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
    expect(value.contains('autopsy'), isFalse,
        reason: 'Found Autopsy in: $value');
    expect(value.contains('matrix'), isFalse,
        reason: 'Found Matrix in: $value');
  }
}

void main() {
  for (final example in [
    (
      platform: PlatformId.codeforces,
      title: 'Codeforces Round #965',
      key: 'history:1700000000'
    ),
    (
      platform: PlatformId.atcoder,
      title: 'AtCoder Beginner Contest 345',
      key: 'abc345'
    ),
    (
      platform: PlatformId.leetcode,
      title: 'Biweekly Contest 77',
      key: 'biweekly-contest-77'
    ),
  ]) {
    testWidgets(
        '${example.platform.name} can review a past contest without entering an ID',
        (tester) async {
      final api = _FakeNavigationApi(_richSampleReport())
        ..history = [
          ContestResult(
              event: example.title,
              place: 42,
              newRating: 1440,
              ratingChange: 18,
              date: DateTime.fromMillisecondsSinceEpoch(1700000000000,
                  isUtc: true))
        ]
        ..error = const ApiException('Server error (404).',
            statusCode: 404, code: 'unknown');
      await tester.pumpWidget(ProviderScope(
        overrides: [
          localStoreProvider.overrideWithValue(MemoryStore()),
          apiProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: buildTheme(isDark: false, accent: AccentName.emerald),
          home: ContestCoachScreen(platform: example.platform, handle: 'alice'),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text(example.title));
      await tester.pumpAndSettle();
      expect(find.text('Enter ID'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      await tester.tap(find.text('Analyze Contest'));
      await tester.pumpAndSettle();
      expect(api.lastCoachRequest?.contestId, example.key);
      expect(api.lastCoachRequest?.platform, example.platform);
      expect(find.text('Rating increased by 18 points'), findsOneWidget);
      expect(find.textContaining('404'), findsNothing);
      await tester.tap(find.text('Custom ID'));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<TextField>(find.byType(TextField).last)
              .controller!
              .text,
          isEmpty);
      expect(find.text('Rating increased by 18 points'), findsNothing);
    });
  }

  group('Phase 3 navigation & humanized UI', () {
    testWidgets(
        'Custom ID works on mobile and changing accounts clears a pending review',
        (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final response = Completer<ContestCoachReport>();
      final api = _FakeNavigationApi(_richSampleReport(), completer: response);
      final store = MemoryStore();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          localStoreProvider.overrideWithValue(store),
          apiProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: buildTheme(isDark: true, accent: AccentName.blue),
          home: const ContestCoachScreen(handle: 'alice'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('Rank #412'), findsOneWidget);
      await tester.tap(find.text('Custom ID'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '1998');
      await tester.tap(find.text('Analyze Contest'));
      await tester.pump();
      expect(api.lastCoachRequest?.contestId, '1998');
      await tester.tap(find.text('AtCoder'));
      await tester.pump();
      response.complete(_richSampleReport());
      await tester.pumpAndSettle();
      expect(find.text('Ready when you are'), findsOneWidget);
      expect(find.byKey(const ValueKey('analysis-progress')), findsNothing);
      expect(store.getJson('coach_report:codeforces:alice:1998'), isNull);
    });

    test(
        'LeetCode history resolves only recognizable round titles without an ID',
        () {
      const weekly = ContestResult(event: 'Weekly Contest 412');
      const biweekly = ContestResult(event: 'Biweekly Contest 77');
      expect(weekly.analysisId(PlatformId.leetcode), 'weekly-contest-412');
      expect(biweekly.analysisId(PlatformId.leetcode), 'biweekly-contest-77');
      expect(weekly.analysisId(PlatformId.codeforces), isNull);
    });

    testWidgets(
        'Analysis tab & Home spotlight card are visible on launch and navigate to humanized analysis',
        (tester) async {
      final store = MemoryStore(onboarded: true);
      await store.saveProfile(
        UnifiedProfile(
          id: 'codeforces:alice',
          platformId: PlatformId.codeforces,
          username: 'alice',
          rating: 1434,
          maxRating: 1434,
          problemsSolved: 210,
          totalContests: 42,
          totalSubmissions: 517,
          lastUpdated: DateTime(2026, 12, 1),
        ),
      );
      await store.saveProfile(UnifiedProfile(
        id: 'leetcode:bob',
        platformId: PlatformId.leetcode,
        username: 'bob',
        problemsSolved: 89,
        totalContests: 12,
        totalSubmissions: 178,
        lastUpdated: DateTime(2026, 12, 1),
      ));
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
            notificationServiceProvider
                .overrideWithValue(NotificationService()),
          ],
          child: const KronoApp(),
        ),
      );

      // Bounded pumps instead of pumpAndSettle (LiveDot / infinite animations may exist elsewhere).
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      void expectHub(String user, List<String> values) {
        final hub = find.byType(ActivityHub);
        expect(find.descendant(of: hub, matching: find.textContaining(user)),
            findsOneWidget);
        for (final value in values) {
          expect(find.descendant(of: hub, matching: find.text(value)),
              findsOneWidget);
        }
      }

      expectHub('@alice', ['210', '42', '517']);
      await tester.drag(find.byType(ProfileCarousel), const Offset(-550, 0));
      await tester.pumpAndSettle();
      expectHub('@bob', ['89', '12', '178']);
      await tester.drag(find.byType(ProfileCarousel), const Offset(550, 0));
      await tester.pumpAndSettle();
      expectHub('@alice', ['210', '42', '517']);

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
      final indicator = find.byKey(const ValueKey('analysis-progress'));
      double progress() =>
          tester.widget<LinearProgressIndicator>(indicator).value!;
      var last = progress();
      for (final ms in [700, 700, 500, 700, 1400, 19000]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(progress(), greaterThanOrEqualTo(last));
        expect(progress(), lessThan(1));
        last = progress();
      }

      // Deliver response -> transitions cleanly out of waiting animation into all 4 sections
      completer.complete(_richSampleReport());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 650));

      // Section 1: Hero Insight Card metrics & previous-contest comparison badge
      expect(
        find.text('You solved 2 of 3 problems you tried.'),
        findsOneWidget,
      );
      expect(find.text('★ Exceptional'), findsOneWidget);
      expect(find.text('2 / 5'), findsOneWidget);
      expect(find.text('2 / 3 attempted (67%)'), findsOneWidget);
      expect(find.text('Failed attempts'), findsOneWidget);
      expect(find.text('First solve at 12m • Last at 54m'), findsOneWidget);

      expect(find.textContaining('Retry Problem B (Greedy)'), findsOneWidget);
      expect(find.text('Open Problem B'), findsOneWidget);
      expect(find.text('Open Problem C'), findsOneWidget);

      // Section 2: Strengths & Focus Areas (accepted vs attempted-failed vs missed)
      expect(find.text('PROBLEM REVIEW'), findsOneWidget);
      expect(find.text("Solved this round"), findsOneWidget);
      expect(find.text('Unsolved this round'), findsOneWidget);
      expect(find.text('A (12m, clean)'), findsOneWidget);
      expect(find.text('ATTEMPTED BUT FAILED'), findsOneWidget);
      expect(find.text('Attempted • 3 failed attempts'), findsOneWidget);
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
      final store = MemoryStore(onboarded: true);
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
                platform:
                    PlatformId.tryParse(q['platform']) ?? PlatformId.codeforces,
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
        find.text('You solved 2 of 3 problems you tried.'),
        findsOneWidget,
      );
      _assertNoClinicalJargon(tester);
    });
  });
}
