import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_text.dart';
import 'scale_pressable.dart';

/// Bordered rounded surface (react-native-paper `Surface elevation={0}` + border).
class KCard extends StatelessWidget {
  const KCard({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding,
    this.color,
    this.borderColor,
    this.borderWidth = 1,
    this.elevated = false,
    this.clip = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;

  /// Soft drop shadow used by settings/profile-detail cards.
  final bool elevated;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      padding: padding,
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        color: color ?? pal.cardBg,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? pal.outline, width: borderWidth),
        boxShadow: elevated
            ? [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, pal.isDark ? 0.15 : 0.04),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ]
            : null,
      ),
      child: child,
    );
  }
}

/// Uppercase 11/900 label above sections ("PROFILES", "DAILY CHALLENGE"...).
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: AppText.ui(
        size: 11,
        weight: FontWeight.w900,
        letterSpacing: 1.2,
        color: context.pal.onSurfaceVariant,
      ),
    );
  }
}

/// Round bordered icon button (settings gear, back, close).
class CircleIconButton extends StatelessWidget {
  const CircleIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 44,
    this.iconSize = 22,
  });

  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return ScalePressable(
      scale: 0.94,
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: pal.cardBg,
          shape: BoxShape.circle,
          border: Border.all(color: pal.outline),
        ),
        child: Icon(icon, size: iconSize, color: pal.onSurface),
      ),
    );
  }
}

/// Small rounded label: the date capsule, "N rounds scheduled", "Reorder", etc.
class PillTag extends StatelessWidget {
  const PillTag({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    this.color,
    this.radius = 999,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? context.pal.subtleFill,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
  }
}

/// Filled accent pill button ("Open", "Solve", "Done").
class AccentPillButton extends StatelessWidget {
  const AccentPillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.fontSize = 12,
    this.haptic = HapticKind.light,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final EdgeInsetsGeometry padding;
  final double fontSize;
  final HapticKind haptic;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return ScalePressable(
      scale: 0.94,
      haptic: haptic,
      onTap: onTap,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: pal.primary,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AppText.ui(
                size: fontSize,
                weight: FontWeight.w800,
                color: pal.onAccent,
              ),
            ),
            if (icon != null) ...[
              const SizedBox(width: 4),
              Icon(icon, size: fontSize + 1, color: pal.onAccent),
            ],
          ],
        ),
      ),
    );
  }
}

/// Pulsing red dot used for "LIVE" indicators.
class LiveDot extends StatefulWidget {
  const LiveDot({super.key, this.size = 6});

  final double size;

  @override
  State<LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<LiveDot> with SingleTickerProviderStateMixin {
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
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1).animate(_c),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: const BoxDecoration(
          color: Color(0xFFEF4444),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
