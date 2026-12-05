import 'package:flutter/material.dart';

import '../theme/app_palette.dart';

/// Shimmering placeholder bar (SkeletonLoader.tsx): opacity loops 0.3 <-> 0.7.
class Skeleton extends StatefulWidget {
  const Skeleton({
    super.key,
    this.width,
    this.height = 16,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = context.pal.isDark;
    return FadeTransition(
      opacity: Tween<double>(begin: 0.3, end: 0.7).animate(_c),
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: dark ? const Color(0x14FFFFFF) : const Color(0x14000000),
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    );
  }
}

class _SkeletonBlock extends StatelessWidget {
  const _SkeletonBlock({required this.child, this.width, this.height, this.radius = 22});

  final Widget child;
  final double? width;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = context.pal.isDark;
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: dark ? const Color(0x0AFFFFFF) : const Color(0x08000000),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
  }
}

class ProfileCardSkeleton extends StatelessWidget {
  const ProfileCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const _SkeletonBlock(
      width: 260,
      height: 165,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Skeleton(width: 80, height: 18, radius: 10),
          Skeleton(width: 200, height: 40),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Skeleton(width: 100, height: 16),
              Skeleton(width: 70, height: 16),
            ],
          ),
        ],
      ),
    );
  }
}

class ContestItemSkeleton extends StatelessWidget {
  const ContestItemSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 14, horizontal: 4),
      child: Row(
        children: [
          Skeleton(width: 8, height: 8, radius: 4),
          SizedBox(width: 12),
          Skeleton(width: 180, height: 16, radius: 6),
          Spacer(),
          Skeleton(width: 40, height: 14, radius: 6),
        ],
      ),
    );
  }
}

/// Dashboard loading state (profile cards, POTD, two contest rows).
class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(left: 24),
            child: Skeleton(width: 120, height: 14, radius: 4),
          ),
          SizedBox(height: 16),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              children: [
                ProfileCardSkeleton(),
                SizedBox(width: 16),
                ProfileCardSkeleton(),
              ],
            ),
          ),
          SizedBox(height: 40),
          Padding(
            padding: EdgeInsets.only(left: 24),
            child: Skeleton(width: 140, height: 14, radius: 4),
          ),
          SizedBox(height: 16),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Skeleton(height: 70, radius: 14),
          ),
          SizedBox(height: 40),
          Padding(
            padding: EdgeInsets.only(left: 24),
            child: Skeleton(width: 100, height: 14, radius: 4),
          ),
          SizedBox(height: 16),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [ContestItemSkeleton(), ContestItemSkeleton()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Contests tab loading state.
class ContestsSkeleton extends StatelessWidget {
  const ContestsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Skeleton(width: 50, height: 32, radius: 16),
                SizedBox(width: 8),
                Skeleton(width: 80, height: 32, radius: 16),
                SizedBox(width: 8),
                Skeleton(width: 70, height: 32, radius: 16),
                SizedBox(width: 8),
                Skeleton(width: 65, height: 32, radius: 16),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.only(left: 16, top: 8, bottom: 12),
            child: Skeleton(width: 60, height: 14),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                ContestItemSkeleton(),
                ContestItemSkeleton(),
                ContestItemSkeleton(),
                ContestItemSkeleton(),
                ContestItemSkeleton(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
