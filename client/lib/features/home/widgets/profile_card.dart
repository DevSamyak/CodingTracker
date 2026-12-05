import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/scale_pressable.dart';
import '../../../data/models/platform.dart';
import '../../../data/models/unified_profile.dart';

/// 290x195 platform-coloured rating card (ProfileCard.tsx).
class ProfileCard extends StatelessWidget {
  const ProfileCard({super.key, required this.profile, this.onTap});

  final UnifiedProfile profile;
  final VoidCallback? onTap;

  static const double width = 290;
  static const double height = 195;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final platform = Platforms.of(profile.platformId);
    final style = ProfileCardStyle.of(profile.platformId);
    final solvedOnly = profile.platformId.isSolvedOnly;

    final String hero = solvedOnly
        ? '${profile.problemsSolved}'
        : (profile.hasRating ? '${profile.rating}' : '—');
    final String unit = solvedOnly ? 'SOLVED' : 'RATING';
    final String rank = solvedOnly ? 'Solved' : (profile.rank ?? '');
    final int peak = solvedOnly ? 0 : profile.maxRating;
    final bool solvedInFooter = !solvedOnly;

    const white = Colors.white;
    final white80 = const Color.fromRGBO(255, 255, 255, 0.8);

    Widget circle(IconData icon, double size) => Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(color: style.pillBg, shape: BoxShape.circle),
          child: Icon(icon, size: size, color: white),
        );

    return ScalePressable(
      scale: 0.97,
      onTap: onTap,
      child: Container(
        width: width,
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: style.bg,
          borderRadius: BorderRadius.circular(32),
          border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.16)),
          boxShadow: [
            BoxShadow(
              color: style.bg.withAlpha(pal.isDark ? 102 : 64),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Stack(
          children: [
            // Watermark
            Positioned(
              right: -25,
              bottom: -25,
              child: Transform.rotate(
                angle: -12 * math.pi / 180,
                child: Icon(
                  platform.icon,
                  size: 160,
                  color: const Color.fromRGBO(255, 255, 255, 0.1),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top row
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: style.pillBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(platform.icon, size: 14, color: white),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  platform.name.toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.ui(
                                    size: 11,
                                    weight: FontWeight.w900,
                                    letterSpacing: 0.6,
                                    color: white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (profile.isStale) ...[
                            circle(Icons.cloud_off_rounded, 12),
                            const SizedBox(width: 6),
                          ],
                          circle(Icons.north_east_rounded, 14),
                        ],
                      ),
                    ],
                  ),

                  // Hero
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            child: Text(
                              hero,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.monoStyle(
                                size: 40,
                                height: 46 / 40,
                                letterSpacing: -1.2,
                                color: white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            unit,
                            style: AppText.ui(
                              size: 11,
                              weight: FontWeight.w900,
                              letterSpacing: 0.8,
                              color: white80,
                            ),
                          ),
                        ],
                      ),
                      if (rank.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: style.pillBg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.verified_user_rounded, size: 12, color: white),
                              const SizedBox(width: 4),
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 190),
                                child: Text(
                                  rank,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.ui(
                                    size: 11,
                                    weight: FontWeight.w800,
                                    color: white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),

                  // Footer
                  Container(
                    padding: const EdgeInsets.only(top: 12),
                    decoration: const BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: Color.fromRGBO(255, 255, 255, 0.18),
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            profile.shownName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.ui(
                              size: 13,
                              weight: FontWeight.w800,
                              color: const Color.fromRGBO(255, 255, 255, 0.95),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (peak > 0)
                          _StatPill(
                              label: 'PEAK', value: '$peak', bg: style.pillBg)
                        else if (solvedInFooter && profile.problemsSolved > 0)
                          _StatPill(
                            label: 'SOLVED',
                            value: formatInt(profile.problemsSolved),
                            bg: style.pillBg,
                          ),
                      ],
                    ),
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

class _StatPill extends StatelessWidget {
  const _StatPill({required this.label, required this.value, required this.bg});

  final String label;
  final String value;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: AppText.ui(
              size: 9,
              weight: FontWeight.w900,
              letterSpacing: 0.5,
              color: const Color.fromRGBO(255, 255, 255, 0.8),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: AppText.monoStyle(size: 13, color: Colors.white),
          ),
        ],
      ),
    );
  }
}
