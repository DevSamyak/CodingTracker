import 'package:flutter/material.dart';

import '../../../data/models/unified_profile.dart';
import '../../profile/profile_detail_sheet.dart';
import 'profile_card.dart';

/// Horizontally scrolling row of [ProfileCard]s; tapping one opens its detail sheet.
class ProfileCarousel extends StatelessWidget {
  const ProfileCarousel({super.key, required this.profiles});

  final List<UnifiedProfile> profiles;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: ProfileCard.height + 40, // room for the card's drop shadow
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 30),
        itemCount: profiles.length,
        separatorBuilder: (_, __) => const SizedBox(width: 20),
        itemBuilder: (context, i) => ProfileCard(
          key: ValueKey(profiles[i].id),
          profile: profiles[i],
          onTap: () => showProfileDetailSheet(context, profiles[i]),
        ),
      ),
    );
  }
}
