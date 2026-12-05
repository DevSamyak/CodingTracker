import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';

/// `true` once the user has finished (or skipped) onboarding.
class OnboardingNotifier extends Notifier<bool> {
  static const _key = 'krono_onboarding_completed';

  @override
  bool build() => ref.read(localStoreProvider).getBool(_key);

  Future<void> complete() async {
    state = true;
    await ref.read(localStoreProvider).setBool(_key, true);
  }

  Future<void> reset() async {
    state = false;
    await ref.read(localStoreProvider).setBool(_key, false);
  }
}

final onboardingProvider =
    NotifierProvider<OnboardingNotifier, bool>(OnboardingNotifier.new);
