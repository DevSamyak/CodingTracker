import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/widgets/k_widgets.dart';
import '../../../core/widgets/scale_pressable.dart';
import '../../../data/models/platform.dart';
import '../../../data/models/unified_profile.dart';
import '../../profile/profiles_provider.dart';

Future<void> showReorderProfilesSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.pal.background,
    builder: (_) => const _ReorderSheet(),
  );
}

/// Move-up / move-down reorder list (ReorderProfilesModal.tsx).
class _ReorderSheet extends ConsumerStatefulWidget {
  const _ReorderSheet();

  @override
  ConsumerState<_ReorderSheet> createState() => _ReorderSheetState();
}

class _ReorderSheetState extends ConsumerState<_ReorderSheet> {
  late List<UnifiedProfile> _items;

  @override
  void initState() {
    super.initState();
    _items = [...ref.read(profilesProvider).profiles];
  }

  void _swap(int a, int b) {
    if (b < 0 || b >= _items.length) return;
    HapticFeedback.lightImpact();
    setState(() {
      final tmp = _items[a];
      _items[a] = _items[b];
      _items[b] = tmp;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CircleIconButton(
                  icon: Icons.close_rounded,
                  size: 38,
                  iconSize: 20,
                  onTap: () => Navigator.of(context).pop(),
                ),
                Text(
                  'Reorder Cards',
                  style: AppText.ui(
                    size: 17,
                    weight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: pal.onSurface,
                  ),
                ),
                AccentPillButton(
                  label: 'Done',
                  fontSize: 13,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  onTap: () {
                    ref
                        .read(profilesProvider.notifier)
                        .reorder(_items.map((p) => p.id).toList());
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(20),
              itemCount: _items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, i) {
                final p = _items[i];
                final platform = Platforms.of(p.platformId);
                final color = Platforms.visibleColor(p.platformId, pal.isDark);
                return KCard(
                  radius: 20,
                  elevated: true,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color.withAlpha(24),
                        ),
                        child: Icon(platform.icon, size: 20, color: color),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '@${p.username}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.ui(
                                size: 15,
                                weight: FontWeight.w700,
                                color: pal.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              platform.name,
                              style: AppText.ui(
                                size: 12,
                                weight: FontWeight.w600,
                                color: pal.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _ArrowButton(
                        icon: Icons.keyboard_arrow_up_rounded,
                        enabled: i > 0,
                        onTap: () => _swap(i, i - 1),
                      ),
                      const SizedBox(width: 8),
                      _ArrowButton(
                        icon: Icons.keyboard_arrow_down_rounded,
                        enabled: i < _items.length - 1,
                        onTap: () => _swap(i, i + 1),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ArrowButton extends StatelessWidget {
  const _ArrowButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Opacity(
      opacity: enabled ? 1 : 0.2,
      child: ScalePressable(
        haptic: HapticKind.none,
        onTap: enabled ? onTap : null,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: pal.subtleFill, shape: BoxShape.circle),
          child: Icon(icon, size: 22, color: pal.onSurface),
        ),
      ),
    );
  }
}
