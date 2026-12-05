import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../data/api/krono_api.dart';
import '../../data/models/potd.dart';

class PotdState {
  const PotdState({this.leetcode, this.gfg, this.isLoading = false});

  final Potd? leetcode;
  final Potd? gfg;
  final bool isLoading;

  PotdState copyWith({Potd? leetcode, Potd? gfg, bool? isLoading}) => PotdState(
        leetcode: leetcode ?? this.leetcode,
        gfg: gfg ?? this.gfg,
        isLoading: isLoading ?? this.isLoading,
      );
}

/// Port of usePotdStore. The last successful result is cached so the card is
/// populated instantly on launch.
class PotdNotifier extends Notifier<PotdState> {
  static const _key = 'potd_cache';

  @override
  PotdState build() {
    final cached = ref.read(localStoreProvider).getJson(_key);
    if (cached == null) return const PotdState();
    final res = PotdResponse.fromJson(cached);
    return PotdState(leetcode: res.leetcode, gfg: res.gfg);
  }

  Future<void> refresh() async {
    state = state.copyWith(isLoading: true);
    try {
      final res = await ref.read(apiProvider).potd();
      state = PotdState(
        leetcode: res.leetcode ?? state.leetcode,
        gfg: res.gfg ?? state.gfg,
      );
      await ref.read(localStoreProvider).setJson(_key, {
        'leetcode': state.leetcode?.toJson(),
        'gfg': state.gfg?.toJson(),
      });
    } catch (_) {
      state = state.copyWith(isLoading: false); // keep cached values
    }
  }
}

final potdProvider =
    NotifierProvider<PotdNotifier, PotdState>(PotdNotifier.new);
