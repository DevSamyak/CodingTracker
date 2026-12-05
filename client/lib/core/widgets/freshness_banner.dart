import 'package:flutter/material.dart';

import '../../data/models/platform.dart';
import '../theme/app_palette.dart';
import '../theme/app_text.dart';
import 'k_widgets.dart';

String formatSyncAge(DateTime? syncedAt, {DateTime? now}) {
  if (syncedAt == null) return 'Offline cache';
  final diff = (now ?? DateTime.now()).difference(syncedAt);
  if (diff.inSeconds < 60) return 'Synced just now';
  if (diff.inMinutes < 60) return 'Synced ${diff.inMinutes}m ago';
  if (diff.inHours < 24) return 'Synced ${diff.inHours}h ago';
  return 'Synced ${diff.inDays}d ago';
}

String formatDegradedMessage(List<String> degradedProviders) {
  if (degradedProviders.isEmpty) return '';
  final names = degradedProviders.map((raw) {
    final p = PlatformId.tryParse(raw);
    return p != null ? Platforms.of(p).name : raw;
  }).toList();
  return '${names.join(', ')} temporarily delayed';
}

/// Subtle pill displaying when data was last synchronized with the backend.
class SyncedChip extends StatelessWidget {
  const SyncedChip({
    super.key,
    required this.syncedAt,
    this.isStale = false,
  });

  final DateTime? syncedAt;
  final bool isStale;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final label = formatSyncAge(syncedAt);
    return PillTag(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: isStale ? pal.warning : const Color(0xFF10B981),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            isStale ? '$label (cached)' : label,
            style: AppText.ui(
              size: 10,
              weight: FontWeight.w800,
              color: pal.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Non-blocking notice for partial provider outages/delays.
class DegradedProvidersPill extends StatelessWidget {
  const DegradedProvidersPill({super.key, required this.providers});

  final List<String> providers;

  @override
  Widget build(BuildContext context) {
    if (providers.isEmpty) return const SizedBox.shrink();
    final pal = context.pal;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: pal.warning.withAlpha(pal.isDark ? 34 : 26),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.warning.withAlpha(90)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.schedule_rounded, size: 13, color: pal.warning),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              formatDegradedMessage(providers),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.ui(
                size: 11,
                weight: FontWeight.w700,
                color: pal.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
