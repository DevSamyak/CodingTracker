import 'package:flutter/material.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/widgets/scale_pressable.dart';
import '../../data/models/platform.dart';

/// Horizontal filter chips (PlatformSelector.tsx). [selected] == null means "All".
class PlatformSelector extends StatelessWidget {
  const PlatformSelector({
    super.key,
    required this.platforms,
    required this.selected,
    required this.onSelect,
    this.showAll = true,
  });

  final List<PlatformId> platforms;
  final PlatformId? selected;
  final ValueChanged<PlatformId?> onSelect;
  final bool showAll;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;

    Widget chip({
      required bool isSelected,
      required Widget leading,
      required String label,
      required VoidCallback onTap,
    }) {
      return ScalePressable(
        scale: 0.96,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: isSelected ? pal.primary : pal.cardBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isSelected ? Colors.transparent : pal.outline,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              leading,
              Text(
                label,
                style: AppText.ui(
                  size: 13,
                  weight: FontWeight.w700,
                  letterSpacing: 0.1,
                  color: isSelected ? pal.onAccent : pal.onSurface,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final chips = <Widget>[
      if (showAll)
        chip(
          isSelected: selected == null,
          leading: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Icon(
              Icons.apps_rounded,
              size: 16,
              color: selected == null ? pal.onAccent : pal.onSurfaceVariant,
            ),
          ),
          label: 'All',
          onTap: () => onSelect(null),
        ),
      for (final id in platforms)
        chip(
          isSelected: selected == id,
          leading: Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected == id
                  ? pal.onAccent
                  : Platforms.of(id).color,
            ),
          ),
          label: Platforms.of(id).name,
          onTap: () => onSelect(id),
        ),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
      child: Row(
        children: [
          for (var i = 0; i < chips.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            chips[i],
          ],
        ],
      ),
    );
  }
}
