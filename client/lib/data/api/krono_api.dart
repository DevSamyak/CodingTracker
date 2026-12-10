import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../models/coach_report.dart';
import '../models/contest.dart';
import '../models/history.dart';
import '../models/platform.dart';
import '../models/potd.dart';
import '../models/unified_profile.dart';
import 'api_exception.dart';

/// Result of one item in `POST /profiles/batch`.
class BatchResult {
  const BatchResult({
    required this.platformId,
    required this.handle,
    this.profile,
    this.error,
  });

  final PlatformId? platformId;
  final String handle;
  final UnifiedProfile? profile;
  final String? error;
}

class BatchSyncResponse {
  const BatchSyncResponse({
    required this.results,
    this.degradedProviders = const [],
    this.stale = false,
    this.syncedAt,
  });

  final List<BatchResult> results;
  final List<String> degradedProviders;
  final bool stale;
  final DateTime? syncedAt;
}

/// Typed client for the CpTracker FastAPI backend (see backend README).
class KronoApi {
  KronoApi(this._dio);

  final Dio _dio;

  static Dio createDio({String? baseUrl}) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl ?? AppConfig.apiBaseUrl,
        connectTimeout: AppConfig.connectTimeout,
        receiveTimeout: AppConfig.receiveTimeout,
        sendTimeout: AppConfig.connectTimeout,
        headers: const {'Accept': 'application/json'},
        responseType: ResponseType.json,
      ),
    );
    if (kDebugMode) {
      dio.interceptors.add(
        LogInterceptor(requestBody: false, responseBody: false),
      );
    }
    return dio;
  }

  // ---------------------------------------------------------------- helpers

  Future<Map<String, dynamic>> _getMap(
    String path, {
    Map<String, dynamic>? query,
  }) async {
    try {
      final res = await _dio.get<dynamic>(path, queryParameters: query);
      return _asMap(res.data);
    } on DioException catch (e) {
      throw _mapError(e);
    } on FormatException {
      throw const ApiException('Unexpected response from the server.',
          code: 'unknown');
    }
  }

  Future<Map<String, dynamic>> _sendMap(
    String method,
    String path, {
    Object? data,
  }) async {
    try {
      final res = method == 'PATCH'
          ? await _dio.patch<dynamic>(path, data: data)
          : await _dio.post<dynamic>(path, data: data);
      return _asMap(res.data);
    } on DioException catch (e) {
      throw _mapError(e);
    } on FormatException {
      throw const ApiException('Unexpected response from the server.',
          code: 'unknown');
    }
  }

  Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    throw const FormatException('Expected a JSON object');
  }

  ApiException _mapError(DioException e) {
    final status = e.response?.statusCode;
    final data = e.response?.data;
    if (data is Map && data['error'] is Map) {
      final err = data['error'] as Map;
      return ApiException(
        err['message']?.toString() ?? 'Request failed',
        code: err['code']?.toString(),
        statusCode: status,
      );
    }
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const ApiException(
          'The server took too long to respond. Try again in a moment.',
          code: 'timeout',
        );
      case DioExceptionType.connectionError:
        return const ApiException(
          "Can't reach the server. Check your connection and API address.",
          code: 'network',
        );
      default:
        break;
    }
    if (status == 429) {
      return ApiException('Too many refreshes. Please wait a bit.',
          code: 'rate_limited', statusCode: status);
    }
    if (status == 422) {
      return ApiException('Invalid request.',
          code: 'bad_request', statusCode: status);
    }
    return ApiException(
      status != null ? 'Server error ($status).' : 'Something went wrong.',
      code: 'unknown',
      statusCode: status,
    );
  }

  String _profilePath(PlatformId platform, String handle, [String suffix = '']) =>
      '/api/v1/profiles/${platform.name}/${Uri.encodeComponent(handle.trim())}$suffix';

  // -------------------------------------------------------------- endpoints

  /// Pings `/health`; used to wake sleeping free-tier hosts. Never throws.
  Future<void> warmUp() async {
    try {
      await _dio.get<dynamic>('/health');
    } catch (_) {}
  }

  Future<UnifiedProfile> profile(
    PlatformId platform,
    String handle, {
    bool force = false,
  }) async {
    final json = await _getMap(
      _profilePath(platform, handle),
      query: force ? const {'force': true} : null,
    );
    return UnifiedProfile.fromJson(json);
  }

  /// Refreshes many profiles in one round trip and returns batch results plus
  /// additive health/freshness metadata.
  Future<BatchSyncResponse> batchWithMeta(
    List<({PlatformId platform, String handle})> items, {
    bool force = false,
  }) async {
    if (items.isEmpty) {
      return const BatchSyncResponse(results: []);
    }
    try {
      final res = await _dio.post<dynamic>(
        '/api/v1/profiles/batch',
        queryParameters: force ? const {'force': true} : null,
        data: {
          'items': [
            for (final i in items)
              {'platformId': i.platform.name, 'handle': i.handle},
          ],
        },
      );
      final map = _asMap(res.data);
      final out = <BatchResult>[];
      for (final raw in (map['results'] as List? ?? const [])) {
        if (raw is! Map<String, dynamic>) continue;
        UnifiedProfile? profile;
        if (raw['profile'] is Map<String, dynamic>) {
          try {
            profile =
                UnifiedProfile.fromJson(raw['profile'] as Map<String, dynamic>);
          } catch (_) {}
        }
        out.add(
          BatchResult(
            platformId: PlatformId.tryParse(raw['platformId'] as String?),
            handle: raw['handle']?.toString() ?? '',
            profile: profile,
            error: raw['error']?.toString(),
          ),
        );
      }
      final rawDegraded = map['degradedProviders'];
      return BatchSyncResponse(
        results: out,
        degradedProviders: rawDegraded is List
            ? rawDegraded.map((e) => e.toString()).toList()
            : const [],
        stale: map['stale'] as bool? ?? false,
        syncedAt: DateTime.tryParse(map['syncedAt']?.toString() ?? ''),
      );
    } on DioException catch (e) {
      throw _mapError(e);
    } on FormatException {
      throw const ApiException('Unexpected response from the server.',
          code: 'unknown');
    }
  }

  /// Refreshes many profiles in one round trip. A failing item gets an [error]
  /// instead of failing the whole batch.
  Future<List<BatchResult>> batch(
    List<({PlatformId platform, String handle})> items, {
    bool force = false,
  }) async {
    final res = await batchWithMeta(items, force: force);
    return res.results;
  }

  Future<List<RatingPoint>> ratingHistory(
      PlatformId platform, String handle) async {
    final json = await _getMap(_profilePath(platform, handle, '/rating-history'));
    return (json['points'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(RatingPoint.fromJson)
        .toList();
  }

  /// Newest first, with rating deltas.
  Future<List<ContestResult>> contestHistory(
    PlatformId platform,
    String handle, {
    int limit = 20,
  }) async {
    final json = await _getMap(
      _profilePath(platform, handle, '/contest-history'),
      query: {'limit': limit},
    );
    return (json['entries'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ContestResult.fromJson)
        .toList();
  }

  /// `{ "YYYY-MM-DD": count }` in the device's timezone.
  Future<Map<String, int>> activity(
    PlatformId platform,
    String handle, {
    int limit = 500,
  }) async {
    final json = await _getMap(
      _profilePath(platform, handle, '/activity'),
      query: {
        'tzOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
        'limit': limit,
      },
    );
    final days = json['days'];
    if (days is! Map) return const {};
    return {
      for (final e in days.entries)
        e.key.toString(): (e.value as num?)?.toInt() ?? 0,
    };
  }

  Future<ContestsResponse> contests({
    List<PlatformId>? platforms,
    bool force = false,
  }) async {
    final query = <String, dynamic>{};
    if (platforms != null && platforms.isNotEmpty) {
      query['platforms'] = platforms.map((p) => p.name).join(',');
    }
    if (force) {
      query['force'] = true;
    }
    final json = await _getMap(
      '/api/v1/contests',
      query: query.isEmpty ? null : query,
    );
    return ContestsResponse.fromJson(json);
  }

  Future<PotdResponse> potd() async {
    final json = await _getMap('/api/v1/potd');
    return PotdResponse.fromJson(json);
  }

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
  }) {
    return _sendMap(
      'POST',
      '/api/v1/notifications/register-device',
      data: {
        'token': token,
        if (deviceId != null) 'deviceId': deviceId,
        'timezone': timezone,
        'platforms': [for (final p in platforms) p.name],
        'quietStart': quietStart,
        'quietEnd': quietEnd,
        'tone': tone,
        'dailyCap': dailyCap,
        if (handles != null)
          'handles': [
            for (final h in handles)
              {'platformId': h.platform.name, 'handle': h.handle},
          ],
        if (rivals != null)
          'rivals': [
            for (final r in rivals)
              {
                'platformId': r.platform.name,
                'handle': r.handle,
                if (r.lastRating != null) 'lastRating': r.lastRating,
              },
          ],
        if (streakActiveToday != null) 'streakActiveToday': streakActiveToday,
      },
    );
  }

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
  }) {
    return _sendMap(
      'PATCH',
      '/api/v1/notifications/preferences',
      data: {
        'token': token,
        if (timezone != null) 'timezone': timezone,
        if (platforms != null) 'platforms': [for (final p in platforms) p.name],
        if (quietStart != null) 'quietStart': quietStart,
        if (quietEnd != null) 'quietEnd': quietEnd,
        if (clearQuietHours) 'clearQuietHours': true,
        if (tone != null) 'tone': tone,
        if (dailyCap != null) 'dailyCap': dailyCap,
        if (handles != null)
          'handles': [
            for (final h in handles)
              {'platformId': h.platform.name, 'handle': h.handle},
          ],
        if (rivals != null)
          'rivals': [
            for (final r in rivals)
              {
                'platformId': r.platform.name,
                'handle': r.handle,
                if (r.lastRating != null) 'lastRating': r.lastRating,
              },
          ],
        if (streakActiveToday != null) 'streakActiveToday': streakActiveToday,
      },
    );
  }

  Future<ContestCoachReport> contestReview({
    required PlatformId platform,
    required String handle,
    required String contestId,
    bool forceRegenerate = false,
  }) async {
    final json = await _sendMap(
      'POST',
      '/api/v1/coach/contest-review',
      data: {
        'platformId': platform.name,
        'handle': handle.trim(),
        'contestId': contestId.trim(),
        if (forceRegenerate) 'forceRegenerate': true,
      },
    );
    return ContestCoachReport.fromJson(json);
  }
}

final dioProvider = Provider<Dio>((ref) {
  final dio = KronoApi.createDio();
  ref.onDispose(() => dio.close());
  return dio;
});

final apiProvider = Provider<KronoApi>((ref) => KronoApi(ref.watch(dioProvider)));
