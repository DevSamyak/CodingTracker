import 'package:cpclient/core/observability/error_reporter.dart';
import 'package:cpclient/core/theme/accent_palette.dart';
import 'package:cpclient/core/theme/app_theme.dart';
import 'package:cpclient/core/widgets/freshness_banner.dart';
import 'package:cpclient/data/models/contest.dart';
import 'package:cpclient/data/models/platform.dart';
import 'package:cpclient/data/models/unified_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Phase 1 model resilience', () {
    test('UnifiedProfile parses additive stale/syncedAt/degradedProviders', () {
      final p = UnifiedProfile.fromJson({
        'id': 'codeforces:tourist',
        'platformId': 'codeforces',
        'username': 'tourist',
        'rating': 3700,
        'maxRating': 3979,
        'lastUpdated': '2026-12-05T12:00:00Z',
        'stale': true,
        'syncedAt': '2026-12-05T11:55:00Z',
        'degradedProviders': ['codeforces'],
      });

      expect(p.platformId, PlatformId.codeforces);
      expect(p.isStale, isTrue);
      expect(p.syncedAt, isNotNull);
      expect(p.degradedProviders, ['codeforces']);
      expect(p.toJson()['stale'], isTrue);
    });

    test('ContestsResponse parses additive degradedProviders and stale flags', () {
      final res = ContestsResponse.fromJson({
        'contests': [],
        'warnings': [
          {'platformId': 'codechef', 'message': 'timeout'},
        ],
        'fetchedAt': '2026-12-05T12:00:00Z',
        'degradedProviders': ['codechef'],
        'stale': true,
        'syncedAt': '2026-12-05T11:50:00Z',
      });

      expect(res.degradedProviders, ['codechef']);
      expect(res.stale, isTrue);
      expect(res.syncedAt, isNotNull);
      expect(res.warnings.length, 1);
    });

    test('Freshness formatting helpers produce clean labels', () {
      final now = DateTime(2026, 12, 5, 12, 30);
      expect(formatSyncAge(null, now: now), 'Offline cache');
      expect(
        formatSyncAge(now.subtract(const Duration(minutes: 7)), now: now),
        'Synced 7m ago',
      );
      expect(
        formatDegradedMessage(['codechef']),
        'CodeChef temporarily delayed',
      );
    });
  });

  group('Phase 1 widgets and observability', () {
    testWidgets('SyncedChip and DegradedProvidersPill render properly',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(isDark: true, accent: AccentName.blue),
          home: Scaffold(
            body: Column(
              children: [
                SyncedChip(
                  syncedAt: DateTime.now().subtract(const Duration(minutes: 5)),
                  isStale: true,
                ),
                const DegradedProvidersPill(providers: ['codechef']),
              ],
            ),
          ),
        ),
      );

      expect(find.textContaining('Synced 5m ago'), findsOneWidget);
      expect(find.text('CodeChef temporarily delayed'), findsOneWidget);
    });

    test('ErrorReporter safely records errors with default no-op sink', () {
      expect(
        () => ErrorReporter.record(
          StateError('test'),
          StackTrace.current,
          context: 'unit_test',
        ),
        returnsNormally,
      );
    });
  });
}
