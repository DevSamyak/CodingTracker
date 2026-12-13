import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_palette.dart';
import '../theme/app_text.dart';

class _Tab {
  const _Tab(this.label, this.icon, this.activeIcon);

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// Scaffold with Krono's bottom tab bar (app/(tabs)/_layout.tsx): pill-shaped
/// active indicator, 11/700 labels, hairline top border and soft shadow.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    const tabs = <_Tab>[
      _Tab('Home', Icons.dashboard_outlined, Icons.dashboard_rounded),
      _Tab('Contests', Icons.emoji_events_outlined, Icons.emoji_events_rounded),
      _Tab('Rivals', Icons.sports_martial_arts_outlined, Icons.sports_martial_arts_rounded),
      _Tab('Analysis', Icons.insights_outlined, Icons.insights_rounded),
    ];
    final pal = context.pal;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: Container(
        height: 70 + bottomInset,
        padding: EdgeInsets.only(
          top: 6,
          bottom: bottomInset > 0 ? bottomInset : 6,
        ),
        decoration: BoxDecoration(
          color: pal.tabBarBg,
          border: Border(top: BorderSide(color: pal.outline)),
          boxShadow: [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, pal.isDark ? 0.3 : 0.05),
              blurRadius: 16,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: Row(
          children: [
            for (var i = 0; i < tabs.length; i++)
              Expanded(
                child: _TabButton(
                  tab: tabs[i],
                  selected: navigationShell.currentIndex == i,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    navigationShell.goBranch(
                      i,
                      initialLocation: i == navigationShell.currentIndex,
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final _Tab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final iconColor = selected
        ? (pal.isDark ? pal.primary : pal.onPrimaryContainer)
        : pal.textMuted;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 56,
            height: 32,
            decoration: BoxDecoration(
              color: selected ? pal.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(selected ? tab.activeIcon : tab.icon,
                size: 22, color: iconColor),
          ),
          const SizedBox(height: 4),
          Text(
            tab.label,
            style: AppText.ui(
              size: 11,
              weight: FontWeight.w700,
              letterSpacing: 0.2,
              color: selected ? pal.primary : pal.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
