import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/format.dart';
import '../../core/utils/links.dart';
import '../../core/widgets/k_widgets.dart';
import '../../core/widgets/scale_pressable.dart';
import '../../data/models/contest.dart';
import '../../data/models/platform.dart';
import '../notifications/notification_service.dart';
import '../shared/toast_provider.dart';
import 'contests_provider.dart';

/// One contest row: platform badge, date/live chip, title, and the
/// calendar / reminder / open actions (ContestList.tsx and contests.tsx).
class ContestCard extends ConsumerWidget {
  const ContestCard({super.key, required this.contest});

  final Contest contest;

  Future<void> _toggleReminder(WidgetRef ref) async {
    HapticFeedback.mediumImpact();
    final result = await ref
        .read(contestsProvider.notifier)
        .toggleReminder(contest.id, !contest.reminderSet);
    final toast = ref.read(toastProvider.notifier);
    switch (result) {
      case ReminderResult.scheduled:
        toast.show('Reminder set: you will be notified before it starts',
            type: ToastType.success);
      case ReminderResult.disabled:
        toast.show('Contest alerts are turned off in Settings',
            type: ToastType.info);
      case ReminderResult.permissionDenied:
        toast.show('Allow notifications in system settings to get reminders',
            type: ToastType.error);
      case ReminderResult.tooLate:
        toast.show('This contest starts too soon for a reminder',
            type: ToastType.info);
      case ReminderResult.unavailable:
        toast.show('Notifications are not available on this device',
            type: ToastType.error);
      case null:
        break; // reminder removed
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final platform = Platforms.of(contest.platformId);
    final dotColor = Platforms.visibleColor(contest.platformId, pal.isDark);
    final isLive = contest.isLiveAt(DateTime.now());

    return ScalePressable(
      onTap: () => openUrl(contest.url),
      child: KCard(
        radius: 24,
        padding: const EdgeInsets.all(16),
        borderColor: isLive ? const Color(0x73EF4444) : pal.outline,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: PillTag(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration:
                              BoxDecoration(color: dotColor, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            platform.name.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.ui(
                              size: 11,
                              weight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: pal.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (isLive)
                  PillTag(
                    color: const Color(0x1FEF4444),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const LiveDot(),
                        const SizedBox(width: 5),
                        Text(
                          'LIVE NOW',
                          style: AppText.ui(
                            size: 10,
                            weight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: const Color(0xFFEF4444),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  PillTag(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.schedule_rounded,
                            size: 13, color: pal.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Text(
                          formatContestDate(contest.startTime),
                          style: AppText.monoStyle(
                            size: 11,
                            color: pal.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 6),
              child: Text(
                contest.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.ui(
                  size: 15,
                  weight: FontWeight.w700,
                  height: 21 / 15,
                  color: pal.onSurface,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.only(top: 12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: pal.divider)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  PillTag(
                    color: pal.faintFill,
                    radius: 8,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.timer_outlined,
                            size: 14, color: pal.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Text(
                          formatDurationSeconds(contest.durationSeconds),
                          style: AppText.ui(
                            size: 11,
                            weight: FontWeight.w700,
                            color: pal.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ActionIcon(
                        icon: Icons.edit_calendar_rounded,
                        onTap: () => addContestToCalendar(contest),
                      ),
                      const SizedBox(width: 8),
                      _ActionIcon(
                        icon: contest.reminderSet
                            ? Icons.notifications_active_rounded
                            : Icons.notifications_none_rounded,
                        active: contest.reminderSet,
                        haptic: HapticKind.none,
                        onTap: () => _toggleReminder(ref),
                      ),
                      const SizedBox(width: 8),
                      AccentPillButton(
                        label: 'Open',
                        icon: Icons.open_in_new_rounded,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 9),
                        onTap: () => openUrl(contest.url),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.icon,
    required this.onTap,
    this.active = false,
    this.haptic = HapticKind.light,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final HapticKind haptic;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return ScalePressable(
      scale: 0.92,
      haptic: haptic,
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? pal.strongFill : pal.subtleFill,
          border: Border.all(color: active ? pal.primary : pal.outline),
        ),
        child: Icon(
          icon,
          size: 16,
          color: active ? pal.primary : pal.onSurfaceVariant,
        ),
      ),
    );
  }
}
