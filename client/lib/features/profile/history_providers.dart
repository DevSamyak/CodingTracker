import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api/krono_api.dart';
import '../../data/models/history.dart';
import '../../data/models/platform.dart';

/// Records have structural equality, so they work as family keys.
typedef ProfileKey = ({PlatformId platform, String handle});

final ratingHistoryProvider = FutureProvider.autoDispose
    .family<List<RatingPoint>, ProfileKey>((ref, key) {
  return ref.watch(apiProvider).ratingHistory(key.platform, key.handle);
});

final contestHistoryProvider = FutureProvider.autoDispose
    .family<List<ContestResult>, ProfileKey>((ref, key) {
  return ref.watch(apiProvider).contestHistory(key.platform, key.handle, limit: 20);
});
