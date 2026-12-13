import 'package:flutter/material.dart';

import '../../../data/models/unified_profile.dart';
import '../../profile/profile_detail_sheet.dart';
import 'profile_card.dart';

class ProfileCarousel extends StatefulWidget {
  const ProfileCarousel({
    super.key,
    required this.profiles,
    required this.initialIndex,
    required this.onChanged,
  });

  final List<UnifiedProfile> profiles;
  final int initialIndex;
  final ValueChanged<int> onChanged;

  @override
  State<ProfileCarousel> createState() => _ProfileCarouselState();
}

class _ProfileCarouselState extends State<ProfileCarousel> {
  late final PageController _pages = PageController(
    initialPage: widget.initialIndex,
    keepPage: false,
    viewportFraction: 0.86,
  );

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: ProfileCard.height + 40,
      child: PageView.builder(
        controller: _pages,
        onPageChanged: widget.onChanged,
        itemCount: widget.profiles.length,
        itemBuilder: (context, index) {
          final profile = widget.profiles[index];
          return Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 30),
            child: Center(
              child: ProfileCard(
                key: ValueKey(profile.id),
                profile: profile,
                onTap: () => showProfileDetailSheet(context, profile),
              ),
            ),
          );
        },
      ),
    );
  }
}
