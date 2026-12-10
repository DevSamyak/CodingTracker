import 'dart:convert';

import 'package:cpclient/core/storage/local_store.dart';
import 'package:cpclient/core/theme/accent_palette.dart';
import 'package:cpclient/core/theme/app_theme.dart';
import 'package:cpclient/data/api/api_exception.dart';
import 'package:cpclient/data/api/krono_api.dart';
import 'package:cpclient/data/models/coach_report.dart';
import 'package:cpclient/data/models/contest.dart';
import 'package:cpclient/data/models/history.dart';
import 'package:cpclient/data/models/platform.dart';
import 'package:cpclient/data/models/unified_profile.dart';
import 'package:cpclient/features/coach/coach_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore implements LocalStore {
  final Map<String, Object?> _kv = {};

  @override
  Future<void> clearProfiles() async {}

  @override
  Future<void> deleteProfile(String id) async {}

  @override
  Future<void> deleteRival(String id) async {}

  @override
  bool getBool(String key, {bool fallback = false}) =>
      _kv[key] is bool ? _kv[key]! as bool : fallback;

  @override
  DateTime? getDateTime(String key) => null;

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
  List<UnifiedProfile> getProfiles() => const [];

  @override
  List<UnifiedProfile> getRivals() => const [];

  @override
  String? getString(String key) => _kv[key] as String?;

  @override
  List<String> getStringList(String key) => const [];

  @override
  List<Contest> getUpcomingContests() => const [];

  @override
  Future<void> saveContest(Contest c) async {}

  @override
  Future<void> saveProfile(UnifiedProfile p) async {}

  @override
  Future<void> saveRival(UnifiedProfile p) async {}

  @override
  Future<void> setBool(String key, bool value) async => _kv[key] = value;

  @override
  Future<void> setDateTime(String key, DateTime value) async {}

  @override
  Future<void> setInt(String key, int value) async => _kv[key] = value;

  @override
  Future<void> setJson(String key, Map<String, dynamic> value) =>
      setString(key, jsonEncode(value));

  @override
  Future<void> setString(String key, String value) async => _kv[key] = value;

  @override
  Future<void> setStringList(String key, List<String> value) async =>
      _kv[key] = value;

  @override
  Future<void> upsertContests(List<Contest> incoming) async {}
}

class _FakeCoachApi extends KronoApi {
  _FakeCoachApi({this.report, this.error}) : super(Dio());

  final ContestCoachReport? report;
  final Object? error;
  int calls = 0;

  @override
  Future<ContestCoachReport> contestReview({
    required PlatformId platform,
    required String handle,
    required String contestId,
    bool forceRegenerate = false,
  }) async {
    calls++;
    if (error != null) throw error!;
    return report!;
  }
}

ContestCoachReport _sampleReport() => ContestCoachReport.fromJson({
      'platformId': 'codeforces',
      'handle': 'alice',
      'contestId': '2000',
      'headline': 'Two TLEs on B cost 40m',
      'rankCostAnalysis':
          'First AC took 15.0m; wrong submissions added 80m total penalty.',
      'immediateUpsolve': {
        'problemId': '2000B',
        'name': 'Greedy Trap',
        'rating': 1200,
        'tags': ['greedy'],
        'url': 'https://codeforces.com/contest/2000/problem/B',
        'reason': 'First unsolved task in contest order.',
      },
      'sevenDayMicroPlan': [
        'Day 1: Upsolve 2000B cleanly.',
        'Day 2: Solve 2 DP problems rated 1400-1600.',
      ],
      'recommendedProblems': [
        {
          'problemId': '1901B',
          'name': 'Candidate DP Easy-Mid',
          'rating': 1500,
          'tags': ['dp', 'greedy'],
          'url': 'https://codeforces.com/problemset/problem/1901/B',
          'reason': 'Targets weak DP band.',
        },
      ],
        'metrics': {
          'platformId': 'codeforces',
          'handle': 'alice',
          'contestId': '2000',
          'contestName': 'Codeforces Round #2000',
          'userRating': 1400,
          'solvedCount': 1,
          'totalProblems': 4,
          'attemptedCount': 3,
          'solveAccuracyPct': 33.3,
          'wrongSubmissions': 4,
          'timeToFirstAcMinutes': 15.0,
          'lastAcMinutes': 15.0,
          'contestDurationMinutes': 120,
          'totalPenaltyMinutesLost': 80,
          'performanceTrend': {
            'tier': 'Better than last round',
            'isFirstContest': false,
            'previousContestId': '1999',
            'previousContestName': 'Round #1999',
            'deltaSolved': 1,
            'deltaRating': 28,
            'summary': 'Up from 0 solved in Round #1999; +28 rating.',
          },
          'weakestTags': ['dp', 'greedy'],
          'topicAccuracyMatrix': [
            {
              'tag': 'dp',
              'ratingBand': '1200-1599',
              'attempted': 3,
              'solved': 1,
              'wrongAttempts': 2,
              'accuracyPct': 33.3,
            },
          ],
          'problemBreakdown': [],
        },
        'analysisVersion': 2,
        'provider': 'groq',
        'cached': false,
        'createdAt': '2026-12-05T12:00:00Z',
      });

void main() {
  group('Phase 3 Contest Analysis & Coach', () {
    test('ContestCoachReport and ContestResult parse Phase 3 v2 fields cleanly', () {
      final result = ContestResult.fromJson({
        'event': 'Round #2000',
        'contestId': '2000',
        'place': 120,
        'ratingChange': 42,
        'newRating': 1442,
      });
      expect(result.contestId, '2000');

      final legacy = ContestCoachReport.fromJson({
        ..._sampleReport().toJson()..remove('analysisVersion'),
      });
      expect(legacy.analysisVersion, 1);

      final report = _sampleReport();
      final roundtrip = ContestCoachReport.fromJson(report.toJson());
      expect(roundtrip.analysisVersion, 2);
      expect(roundtrip.provider, 'groq');
      expect(roundtrip.metrics.attemptedCount, 3);
      expect(roundtrip.metrics.solveAccuracyPct, 33.3);
      expect(roundtrip.metrics.performanceTrend?.tier, 'Better than last round');
      expect(roundtrip.metrics.totalPenaltyMinutesLost, 80);
      expect(roundtrip.immediateUpsolve?.problemId, '2000B');
      expect(roundtrip.recommendedProblems.first.url,
          'https://codeforces.com/problemset/problem/1901/B');
    });

    testWidgets(
        'ContestCoachScreen waits for manual Analyze tap, renders metrics, upsolve, plan, and caches offline',
        (tester) async {
      final store = _MemoryStore();
      final api = _FakeCoachApi(report: _sampleReport());

      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            apiProvider.overrideWithValue(api),
          ],
          child: MaterialApp(
            theme: buildTheme(isDark: false, accent: AccentName.emerald),
            home: const ContestCoachScreen(
              platform: PlatformId.codeforces,
              handle: 'alice',
              contestId: '2000',
              contestName: 'Codeforces Round #2000',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Zero auto-fetch before user taps Analyze Contest
      expect(api.calls, 0);
      expect(find.text('Ready when you are'), findsOneWidget);

      await tester.tap(find.text('Analyze Contest'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Two TLEs on B cost 40m'), findsOneWidget);
      expect(find.text('GROQ'), findsOneWidget);
      expect(find.text('↗ Better than last round'), findsOneWidget);
      expect(find.text('1 / 4'), findsOneWidget);
      expect(find.text('1 / 3 attempted (33%)'), findsOneWidget);
      expect(find.text('4 WAs • 80m'), findsOneWidget);
      expect(find.text('First AC 15m • Last AC 15m / 120m'), findsOneWidget);
      expect(find.text('Greedy Trap'), findsOneWidget);
      expect(find.text('Candidate DP Easy-Mid'), findsOneWidget);
      expect(api.calls, 1);
      expect(store.getJson('coach_report:codeforces:alice:2000'), isNotNull);
    });

    testWidgets('ContestCoachScreen displays rate limit error state cleanly',
        (tester) async {
      final store = _MemoryStore();
      final api = _FakeCoachApi(
        error: const ApiException(
          'AI Coach limit reached (2 contest reviews per day).',
          code: 'rate_limited',
          statusCode: 429,
        ),
      );

      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            apiProvider.overrideWithValue(api),
          ],
          child: MaterialApp(
            theme: buildTheme(isDark: false, accent: AccentName.emerald),
            home: const ContestCoachScreen(
              platform: PlatformId.codeforces,
              handle: 'alice',
              contestId: '2005',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(api.calls, 0);

      await tester.tap(find.text('Analyze Contest'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(api.calls, 1);
      expect(
        find.text('AI Coach limit reached (2 contest reviews per day).'),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);
    });
  });
}
