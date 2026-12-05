import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/storage/local_store.dart';
import '../../data/api/api_exception.dart';
import '../../data/api/krono_api.dart';
import '../../data/models/platform.dart';
import '../../data/models/unified_profile.dart';

class ProfilesState {
  const ProfilesState({
    this.profiles = const [],
    this.isLoading = false,
    this.error,
    this.lastRefreshedAt,
    this.degradedProviders = const [],
    this.isStale = false,
  });

  final List<UnifiedProfile> profiles;
  final bool isLoading;
  final String? error;
  final DateTime? lastRefreshedAt;
  final List<String> degradedProviders;
  final bool isStale;

  ProfilesState copyWith({
    List<UnifiedProfile>? profiles,
    bool? isLoading,
    String? error,
    bool clearError = false,
    DateTime? lastRefreshedAt,
    List<String>? degradedProviders,
    bool? isStale,
  }) =>
      ProfilesState(
        profiles: profiles ?? this.profiles,
        isLoading: isLoading ?? this.isLoading,
        error: clearError ? null : (error ?? this.error),
        lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
        degradedProviders: degradedProviders ?? this.degradedProviders,
        isStale: isStale ?? this.isStale,
      );
}

/// Port of useProfileStore. Cached profiles load synchronously from Hive in
/// `build()`, then `refresh()` reconciles silently in the background.
class ProfilesNotifier extends Notifier<ProfilesState> {
  static const _orderKey = 'krono_profile_order';
  static const _syncAtKey = 'profiles_last_synced_at';
  static const _degradedKey = 'profiles_degraded_providers';
  static const _staleKey = 'profiles_is_stale';

  LocalStore get _store => ref.read(localStoreProvider);
  KronoApi get _api => ref.read(apiProvider);

  @override
  ProfilesState build() {
    final cached = _sorted(_store.getProfiles());
    DateTime? lastSync = _store.getDateTime(_syncAtKey);
    if (lastSync == null && cached.isNotEmpty) {
      lastSync = cached
          .map((p) => p.syncedAt ?? p.lastUpdated)
          .reduce((a, b) => a.isAfter(b) ? a : b);
    }
    return ProfilesState(
      profiles: cached,
      lastRefreshedAt: lastSync,
      degradedProviders: _store.getStringList(_degradedKey),
      isStale: _store.getBool(_staleKey),
    );
  }

  List<UnifiedProfile> _sorted(List<UnifiedProfile> list) {
    final order = _store.getStringList(_orderKey);
    int rank(UnifiedProfile p) {
      final i = order.indexOf(p.id);
      return i == -1 ? 1 << 30 : i;
    }

    final sorted = [...list];
    sorted.sort((a, b) => rank(a).compareTo(rank(b)));
    return sorted;
  }

  /// Returns an error message, or `null` on success.
  Future<String?> addProfile(PlatformId platform, String handle) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final profile = await _api.profile(platform, handle.trim());
      await _store.saveProfile(profile);

      final order = [..._store.getStringList(_orderKey)];
      if (!order.contains(profile.id)) {
        order.add(profile.id);
        await _store.setStringList(_orderKey, order);
      }

      final now = profile.syncedAt ?? DateTime.now();
      await _store.setDateTime(_syncAtKey, now);

      state = state.copyWith(
        profiles: _sorted(_store.getProfiles()),
        isLoading: false,
        lastRefreshedAt: now,
        isStale: profile.isStale,
      );
      return null;
    } on ApiException catch (e) {
      state = state.copyWith(isLoading: false, error: e.message);
      return e.message;
    } catch (_) {
      const msg = 'Failed to add profile';
      state = state.copyWith(isLoading: false, error: msg);
      return msg;
    }
  }

  Future<void> removeProfile(String id) async {
    await _store.deleteProfile(id);
    final order = _store.getStringList(_orderKey).where((e) => e != id).toList();
    await _store.setStringList(_orderKey, order);
    state = state.copyWith(
      profiles: state.profiles.where((p) => p.id != id).toList(),
    );
  }

  Future<void> removeAll() async {
    await _store.clearProfiles();
    await _store.setStringList(_orderKey, const []);
    await _store.setStringList(_degradedKey, const []);
    await _store.setBool(_staleKey, false);
    state = const ProfilesState();
  }

  Future<void> refresh({bool force = false}) async {
    final current = state.profiles;
    if (current.isEmpty) return;

    final last = state.lastRefreshedAt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < AppConfig.profileCacheTtl) {
      return; // cached stats are still fresh
    }

    state = state.copyWith(isLoading: true, clearError: true);
    var degraded = <String>[];
    var isStale = false;
    DateTime? syncedAt = state.lastRefreshedAt;

    try {
      final response = await _api.batchWithMeta(
        [
          for (final p in current) (platform: p.platformId, handle: p.username),
        ],
        force: force,
      );
      final byKey = <String, BatchResult>{
        for (final r in response.results)
          '${r.platformId?.name}:${r.handle.toLowerCase()}': r,
      };
      final degradedSet = <String>{...response.degradedProviders};
      for (final p in current) {
        final item = byKey['${p.platformId.name}:${p.username.toLowerCase()}'];
        final fresh = item?.profile;
        if (fresh == null) {
          degradedSet.add(p.platformId.name);
          isStale = true;
        }
        // A failed item keeps its cached numbers but is flagged as stale.
        await _store.saveProfile(fresh ?? p.copyWith(isStale: true));
      }
      degraded = degradedSet.toList();
      isStale = isStale || response.stale;
      syncedAt = response.syncedAt ?? DateTime.now();
      await _store.setDateTime(_syncAtKey, syncedAt);
      await _store.setStringList(_degradedKey, degraded);
      await _store.setBool(_staleKey, isStale);
    } on ApiException catch (e) {
      if (e.code == 'rate_limited') {
        state = state.copyWith(isLoading: false, error: e.message);
        return;
      }
      isStale = true;
      await _store.setBool(_staleKey, true);
      for (final p in current) {
        await _store.saveProfile(p.copyWith(isStale: true));
      }
    } catch (_) {
      isStale = true;
      await _store.setBool(_staleKey, true);
    }

    state = state.copyWith(
      profiles: _sorted(_store.getProfiles()),
      isLoading: false,
      lastRefreshedAt: syncedAt,
      degradedProviders: degraded,
      isStale: isStale,
    );
  }

  Future<void> reorder(List<String> orderedIds) async {
    await _store.setStringList(_orderKey, orderedIds);
    state = state.copyWith(profiles: _sorted(state.profiles));
  }
}

final profilesProvider =
    NotifierProvider<ProfilesNotifier, ProfilesState>(ProfilesNotifier.new);
