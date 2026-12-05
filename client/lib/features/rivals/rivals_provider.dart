import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../data/api/api_exception.dart';
import '../../data/api/krono_api.dart';
import '../../data/models/platform.dart';
import '../../data/models/unified_profile.dart';

class RivalsState {
  const RivalsState({this.rivals = const [], this.isLoading = false, this.error});

  final List<UnifiedProfile> rivals;
  final bool isLoading;
  final String? error;

  RivalsState copyWith({
    List<UnifiedProfile>? rivals,
    bool? isLoading,
    String? error,
    bool clearError = false,
  }) =>
      RivalsState(
        rivals: rivals ?? this.rivals,
        isLoading: isLoading ?? this.isLoading,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Port of useRivalsStore. A rival is simply a cached [UnifiedProfile] that is
/// not the user's own.
class RivalsNotifier extends Notifier<RivalsState> {
  LocalStore get _store => ref.read(localStoreProvider);
  KronoApi get _api => ref.read(apiProvider);

  @override
  RivalsState build() => RivalsState(rivals: _store.getRivals());

  /// Returns an error message, or `null` on success.
  Future<String?> addRival(PlatformId platform, String handle) async {
    final trimmed = handle.trim();
    final exists = state.rivals.any(
      (r) =>
          r.platformId == platform &&
          r.username.toLowerCase() == trimmed.toLowerCase(),
    );
    if (exists) {
      const msg = 'Rival already exists';
      state = state.copyWith(error: msg);
      return msg;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final profile = await _api.profile(platform, trimmed);
      await _store.saveRival(profile);
      state = state.copyWith(
        rivals: [...state.rivals.where((r) => r.id != profile.id), profile],
        isLoading: false,
      );
      return null;
    } on ApiException catch (e) {
      state = state.copyWith(isLoading: false, error: e.message);
      return e.message;
    } catch (_) {
      const msg = 'Failed to add rival';
      state = state.copyWith(isLoading: false, error: msg);
      return msg;
    }
  }

  Future<void> removeRival(String id) async {
    await _store.deleteRival(id);
    state = state.copyWith(rivals: state.rivals.where((r) => r.id != id).toList());
  }

  Future<void> refresh() async {
    final current = state.rivals;
    if (current.isEmpty) return;

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final results = await _api.batch([
        for (final r in current) (platform: r.platformId, handle: r.username),
      ]);
      final byKey = <String, BatchResult>{
        for (final r in results)
          '${r.platformId?.name}:${r.handle.toLowerCase()}': r,
      };
      final updated = <UnifiedProfile>[];
      for (final r in current) {
        final fresh =
            byKey['${r.platformId.name}:${r.username.toLowerCase()}']?.profile;
        if (fresh != null) {
          await _store.saveRival(fresh);
          updated.add(fresh);
        } else {
          updated.add(r); // ignore failed fetches, keep cached numbers
        }
      }
      state = state.copyWith(rivals: updated, isLoading: false);
    } on ApiException catch (e) {
      state = state.copyWith(isLoading: false, error: e.message);
    }
  }
}

final rivalsProvider =
    NotifierProvider<RivalsNotifier, RivalsState>(RivalsNotifier.new);
