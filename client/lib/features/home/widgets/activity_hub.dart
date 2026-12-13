import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/k_widgets.dart';
import '../../../data/models/platform.dart';
import '../../../data/models/unified_profile.dart';

class ActivityHub extends StatelessWidget {
  const ActivityHub({super.key, required this.profile});

  final UnifiedProfile profile;

  @override
  Widget build(BuildContext context) {
    final dark = context.pal.isDark;
    final platform = Platforms.of(profile.platformId);
    final solved = profile.problemsSolved;
    final contests = profile.totalContests;
    final submissions = profile.totalSubmissions;
    final missingSubmissions = switch (profile.platformId) {
      PlatformId.atcoder => submissions == 0,
      PlatformId.codechef => submissions == 0 || submissions == solved,
      _ => false,
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SectionHeading('Activity Hub'),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${platform.name} · @${profile.username}',
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.ui(
                      size: 12,
                      weight: FontWeight.w600,
                      color: context.pal.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 155,
            child: Row(
              children: [
                Expanded(
                  flex: 11,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: dark
                          ? const Color(0xFF132D20)
                          : const Color(0xFFE8F5E9),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: dark
                            ? const Color(0x3334D399)
                            : const Color(0x26059669),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: dark
                                ? const Color(0xFF064E3B)
                                : const Color(0xFFC8E6C9),
                          ),
                          child: Icon(
                            Icons.verified_rounded,
                            size: 22,
                            color: dark
                                ? const Color(0xFF34D399)
                                : const Color(0xFF059669),
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                formatInt(solved),
                                style: AppText.monoStyle(
                                  size: 32,
                                  height: 38 / 32,
                                  letterSpacing: -1,
                                  color: dark
                                      ? const Color(0xFFECFDF5)
                                      : const Color(0xFF064E3B),
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Problems Solved',
                              style: AppText.ui(
                                size: 12,
                                weight: FontWeight.w700,
                                color: dark
                                    ? const Color(0xFF6EE7B7)
                                    : const Color(0xFF047857),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 10,
                  child: Column(
                    children: [
                      Expanded(
                        child: _SmallTile(
                          icon: Icons.emoji_events_rounded,
                          value: formatInt(contests),
                          label: 'Contests',
                          bg: dark
                              ? const Color(0xFF2E2108)
                              : const Color(0xFFFEF3C7),
                          border: dark
                              ? const Color(0x33FBBF24)
                              : const Color(0x26D97706),
                          iconBg: dark
                              ? const Color(0xFF451A03)
                              : const Color(0xFFFDE68A),
                          iconColor: dark
                              ? const Color(0xFFFBBF24)
                              : const Color(0xFFD97706),
                          valueColor: dark
                              ? const Color(0xFFFFFBEB)
                              : const Color(0xFF78350F),
                          labelColor: dark
                              ? const Color(0xFFFCD34D)
                              : const Color(0xFFB45309),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: _SmallTile(
                          icon: Icons.code_rounded,
                          value:
                              missingSubmissions ? '—' : formatInt(submissions),
                          label: 'Submissions',
                          bg: dark
                              ? const Color(0xFF112240)
                              : const Color(0xFFDBEAFE),
                          border: dark
                              ? const Color(0x3360A5FA)
                              : const Color(0x262563EB),
                          iconBg: dark
                              ? const Color(0xFF1E3A8A)
                              : const Color(0xFFBFDBFE),
                          iconColor: dark
                              ? const Color(0xFF60A5FA)
                              : const Color(0xFF2563EB),
                          valueColor: dark
                              ? const Color(0xFFEFF6FF)
                              : const Color(0xFF1E3A8A),
                          labelColor: dark
                              ? const Color(0xFF93C5FD)
                              : const Color(0xFF1D4ED8),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallTile extends StatelessWidget {
  const _SmallTile({
    required this.icon,
    required this.value,
    required this.label,
    required this.bg,
    required this.border,
    required this.iconBg,
    required this.iconColor,
    required this.valueColor,
    required this.labelColor,
  });

  final IconData icon;
  final String value;
  final String label;
  final Color bg;
  final Color border;
  final Color iconBg;
  final Color iconColor;
  final Color valueColor;
  final Color labelColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
            child: Icon(icon, size: 16, color: iconColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    style: AppText.monoStyle(
                      size: 18,
                      height: 22 / 18,
                      color: valueColor,
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.ui(
                    size: 10,
                    weight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color: labelColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
