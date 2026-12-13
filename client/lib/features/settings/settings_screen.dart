import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/accent_palette.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/widgets/dialog_shell.dart';
import '../../core/widgets/k_widgets.dart';
import '../../core/widgets/scale_pressable.dart';
import '../../data/models/platform.dart';
import '../../data/models/unified_profile.dart';
import '../notifications/fcm_bridge.dart';
import '../profile/profiles_provider.dart';
import '../shared/toast_provider.dart';
import 'settings_provider.dart';
import 'theme_provider.dart';

final RegExp _handlePattern = RegExp(r'^[A-Za-z0-9_.\-]{1,64}$');

/// Settings (app/(tabs)/settings.tsx): theme, notifications, accounts, link platform.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final theme = ref.watch(themeProvider);
    final settings = ref.watch(settingsProvider);
    final profiles = ref.watch(profilesProvider).profiles;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final headerTop = math.max(MediaQuery.paddingOf(context).top, 20.0) + 8;

    final linkable = Platforms.all
        .where((p) => !profiles.any((x) => x.platformId == p.id))
        .toList();

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(20, headerTop, 20, 14),
            child: Row(
              children: [
                CircleIconButton(
                  icon: Icons.arrow_back_rounded,
                  size: 38,
                  iconSize: 20,
                  onTap: () => context.pop(),
                ),
                const SizedBox(width: 12),
                Text(
                  'Settings',
                  style: AppText.ui(
                    size: 28,
                    weight: FontWeight.w700,
                    letterSpacing: -0.8,
                    color: pal.onSurface,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(20, 8, 20, bottom + 40),
              children: [
                // ------------------------------------------------ appearance
                _Section(
                  title: 'Appearance & Theme',
                  child: KCard(
                    radius: 24,
                    elevated: true,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SettingRow(
                          icon: Icons.nightlight_round,
                          title: 'Dark Theme',
                          description: 'High contrast OLED-friendly surfaces',
                          value: theme.isDark,
                          onChanged: (v) {
                            HapticFeedback.lightImpact();
                            ref.read(themeProvider.notifier).setDark(v);
                          },
                        ),
                        const _FadedDivider(),
                        Text(
                          'Accent Color Palette',
                          style: AppText.ui(
                            size: 13,
                            weight: FontWeight.w700,
                            color: pal.onSurface,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (final accent in AccentName.values)
                              _Swatch(
                                accent: accent,
                                selected: theme.accent == accent,
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  ref.read(themeProvider.notifier).setAccent(accent);
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                // ---------------------------------------------- notifications
                _Section(
                  title: 'Notifications & Background',
                  child: KCard(
                    radius: 24,
                    elevated: true,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SettingRow(
                          icon: Icons.notifications_none_rounded,
                          title: 'Contest Alerts',
                          description: 'Push notifications before contest start',
                          value: settings.notificationsEnabled,
                          onChanged: (v) {
                            HapticFeedback.lightImpact();
                            ref
                                .read(settingsProvider.notifier)
                                .toggleNotifications(v);
                          },
                        ),
                        const _FadedDivider(),
                        Text(
                          'Platform Alert Channels',
                          style: AppText.ui(
                            size: 13,
                            weight: FontWeight.w700,
                            color: pal.onSurface,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final p in topicAlertPlatforms)
                              FilterChip(
                                label: Text(
                                  Platforms.of(p).name,
                                  style: AppText.ui(
                                    size: 12,
                                    weight: FontWeight.w700,
                                    color: settings.alertPlatforms.contains(p)
                                        ? pal.primary
                                        : pal.onSurfaceVariant,
                                  ),
                                ),
                                selected: settings.notificationsEnabled &&
                                    settings.alertPlatforms.contains(p),
                                onSelected: settings.notificationsEnabled
                                    ? (v) {
                                        HapticFeedback.lightImpact();
                                        ref
                                            .read(settingsProvider.notifier)
                                            .toggleAlertPlatform(p, v);
                                      }
                                    : null,
                              ),
                          ],
                        ),
                        const _FadedDivider(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Alert Tone',
                              style: AppText.ui(
                                size: 13,
                                weight: FontWeight.w700,
                                color: pal.onSurface,
                              ),
                            ),
                            Row(
                              children: [
                                for (final tone in AlertTone.values) ...[
                                  ChoiceChip(
                                    label: Text(
                                      tone == AlertTone.spicy
                                          ? 'Spicy'
                                          : 'Professional',
                                      style: AppText.ui(
                                        size: 12,
                                        weight: FontWeight.w700,
                                        color: settings.alertTone == tone
                                            ? pal.primary
                                            : pal.onSurfaceVariant,
                                      ),
                                    ),
                                    selected: settings.alertTone == tone,
                                    onSelected: (_) {
                                      HapticFeedback.lightImpact();
                                      ref
                                          .read(settingsProvider.notifier)
                                          .setAlertTone(tone);
                                    },
                                  ),
                                  if (tone == AlertTone.spicy)
                                    const SizedBox(width: 6),
                                ],
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: pal.subtleFill,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'PREVIEW · ${settings.alertTone.name.toUpperCase()}',
                                style: AppText.ui(
                                  size: 10,
                                  weight: FontWeight.w700,
                                  letterSpacing: 0.7,
                                  color: pal.primary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                settings.previewCopy.title,
                                style: AppText.ui(
                                  size: 13,
                                  weight: FontWeight.w700,
                                  color: pal.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                settings.previewCopy.body,
                                style: AppText.ui(
                                  size: 12,
                                  weight: FontWeight.w500,
                                  color: pal.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const _FadedDivider(),
                        _SettingRow(
                          icon: Icons.bedtime_outlined,
                          title: 'Quiet Hours',
                          description: settings.quietHoursEnabled
                              ? 'Silence personal alerts ${settings.quietStart} → ${settings.quietEnd}'
                              : 'Mute non-critical alerts overnight',
                          value: settings.quietHoursEnabled,
                          onChanged: (v) {
                            HapticFeedback.lightImpact();
                            ref
                                .read(settingsProvider.notifier)
                                .setQuietHours(enabled: v);
                          },
                        ),
                        if (settings.quietHoursEnabled) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.schedule, size: 16),
                                  label: Text('From ${settings.quietStart}'),
                                  onPressed: () async {
                                    final picked = await _pickQuietTime(
                                        context, settings.quietStart);
                                    if (picked != null) {
                                      ref
                                          .read(settingsProvider.notifier)
                                          .setQuietHours(start: picked);
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.wb_sunny_outlined,
                                      size: 16),
                                  label: Text('Until ${settings.quietEnd}'),
                                  onPressed: () async {
                                    final picked = await _pickQuietTime(
                                        context, settings.quietEnd);
                                    if (picked != null) {
                                      ref
                                          .read(settingsProvider.notifier)
                                          .setQuietHours(end: picked);
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],
                        const _FadedDivider(),
                        _SettingRow(
                          icon: Icons.sync,
                          title: 'Background Sync',
                          description:
                              'Refresh contests when you return to the app',
                          value: settings.backgroundSyncEnabled,
                          onChanged: (v) {
                            HapticFeedback.lightImpact();
                            ref
                                .read(settingsProvider.notifier)
                                .toggleBackgroundSync(v);
                          },
                        ),
                      ],
                    ),
                  ),
                ),

                // ------------------------------------------------- accounts
                _Section(
                  title: 'Connected Accounts',
                  child: profiles.isEmpty
                      ? KCard(
                          radius: 24,
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: SizedBox(
                            width: double.infinity,
                            child: Column(
                              children: [
                                Icon(
                                  Icons.person_off_outlined,
                                  size: 32,
                                  color: pal.onSurfaceVariant.withAlpha(102),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'No profiles connected yet.',
                                  style: AppText.ui(
                                    size: 14,
                                    weight: FontWeight.w700,
                                    color: pal.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : KCard(
                          radius: 24,
                          padding: const EdgeInsets.symmetric(
                              vertical: 6, horizontal: 16),
                          child: Column(
                            children: [
                              for (var i = 0; i < profiles.length; i++) ...[
                                if (i > 0) const _FadedDivider(opacity: 0.2, margin: 4),
                                _AccountRow(
                                  profile: profiles[i],
                                  onRemove: () {
                                    HapticFeedback.lightImpact();
                                    ref
                                        .read(profilesProvider.notifier)
                                        .removeProfile(profiles[i].id);
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                ),

                // ------------------------------------------------ link new
                if (linkable.isNotEmpty)
                  _Section(
                    title: 'Link New Platform',
                    child: LayoutBuilder(
                      builder: (context, c) {
                        final tileWidth = (c.maxWidth - 12) / 2;
                        return Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            for (final p in linkable)
                              SizedBox(
                                width: tileWidth,
                                child: ScalePressable(
                                  onTap: () => _showAddDialog(context, p.id),
                                  child: KCard(
                                    radius: 24,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 18),
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: Column(
                                        children: [
                                          Container(
                                            width: 48,
                                            height: 48,
                                            decoration: BoxDecoration(
                                              color: pal.subtleFill,
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(p.icon,
                                                size: 22, color: pal.onSurface),
                                          ),
                                          const SizedBox(height: 10),
                                          Text(
                                            p.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppText.ui(
                                              size: 13,
                                              weight: FontWeight.w700,
                                              color: pal.onSurface,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showAddDialog(BuildContext context, PlatformId platform) {
    HapticFeedback.lightImpact();
    showKronoDialog<void>(
      context: context,
      builder: (_) => _AddProfileDialog(platform: platform),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 10),
            child: Text(
              title.toUpperCase(),
              style: AppText.ui(
                size: 11,
                weight: FontWeight.w700,
                letterSpacing: 1.2,
                color: context.pal.onSurfaceVariant,
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _FadedDivider extends StatelessWidget {
  const _FadedDivider({this.opacity = 0.3, this.margin = 14});

  final double opacity;
  final double margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: margin),
      child: Opacity(
        opacity: opacity,
        child: Divider(height: 1, thickness: 1, color: context.pal.onSurfaceVariant),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: pal.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 20, color: pal.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppText.ui(
                    size: 15,
                    weight: FontWeight.w700,
                    color: pal.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: AppText.ui(
                    size: 12,
                    weight: FontWeight.w500,
                    color: pal.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final AccentName accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final palette = AccentPalette.of(accent);
    final swatch = pal.isDark ? palette.dark : palette.light;
    return ScalePressable(
      scale: 0.92,
      haptic: HapticKind.none,
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: swatch,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? pal.onSurface : Colors.transparent,
                width: selected ? 3 : 0,
              ),
            ),
            child: selected
                ? Icon(Icons.check_rounded, size: 16, color: pal.onAccent)
                : null,
          ),
          const SizedBox(height: 4),
          Text(
            palette.label,
            style: AppText.ui(
              size: 10,
              weight: FontWeight.w700,
              color: selected ? pal.primary : pal.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({required this.profile, required this.onRemove});

  final UnifiedProfile profile;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final platform = Platforms.of(profile.platformId);
    final int rating = profile.rating;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration:
                BoxDecoration(color: pal.subtleFill, shape: BoxShape.circle),
            child: Icon(platform.icon, size: 18, color: pal.onSurface),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '@${profile.username}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.ui(
                    size: 15,
                    weight: FontWeight.w700,
                    color: pal.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(
                    style: AppText.ui(
                      size: 12,
                      weight: FontWeight.w600,
                      color: pal.onSurfaceVariant,
                    ),
                    children: [
                      TextSpan(text: '${platform.name} · '),
                      TextSpan(
                        text: rating > 0 ? '$rating' : 'Active',
                        style: AppText.monoStyle(size: 12, color: pal.onSurface),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onRemove,
            icon: Icon(Icons.delete_outline_rounded, size: 20, color: pal.error),
          ),
        ],
      ),
    );
  }
}

class _AddProfileDialog extends ConsumerStatefulWidget {
  const _AddProfileDialog({required this.platform});

  final PlatformId platform;

  @override
  ConsumerState<_AddProfileDialog> createState() => _AddProfileDialogState();
}

class _AddProfileDialogState extends ConsumerState<_AddProfileDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final handle = _controller.text.trim();
    if (!_handlePattern.hasMatch(handle)) {
      setState(() => _error = "Use letters, digits, '_', '-' or '.' only");
      return;
    }
    setState(() => _error = null);
    HapticFeedback.mediumImpact();

    final err = await ref
        .read(profilesProvider.notifier)
        .addProfile(widget.platform, handle);
    if (!mounted) return;
    final toast = ref.read(toastProvider.notifier);
    if (err == null) {
      Navigator.of(context).pop();
      toast.show('Connected @$handle', type: ToastType.success);
    } else {
      toast.show(err, type: ToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final loading = ref.watch(profilesProvider.select((s) => s.isLoading));
    final canSubmit = !loading && _controller.text.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Add ${Platforms.of(widget.platform).name}',
            style: AppText.ui(
              size: 20,
              weight: FontWeight.w700,
              color: pal.onSurface,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Enter your competitive programming handle to pull ratings and contest submissions.',
            style: AppText.ui(
              size: 14,
              weight: FontWeight.w500,
              height: 20 / 14,
              color: pal.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => canSubmit ? _connect() : null,
            style: AppText.ui(size: 15, color: pal.onSurface),
            decoration: InputDecoration(
              labelText: 'Username / Handle',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  'Cancel',
                  style: AppText.ui(
                    size: 14,
                    weight: FontWeight.w700,
                    color: pal.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Opacity(
                opacity: canSubmit ? 1 : 0.5,
                child: AccentPillButton(
                  label: loading ? 'Connecting...' : 'Connect',
                  fontSize: 14,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  onTap: canSubmit ? _connect : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<String?> _pickQuietTime(BuildContext context, String initialHhmm) async {
  final parts = initialHhmm.split(':');
  final initial = TimeOfDay(
    hour: int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 23,
    minute: int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0,
  );
  final picked = await showTimePicker(context: context, initialTime: initial);
  if (picked == null) return null;
  final hh = picked.hour.toString().padLeft(2, '0');
  final mm = picked.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}
