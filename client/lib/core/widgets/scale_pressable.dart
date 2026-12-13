import 'package:flutter/material.dart';
import 'package:flutter/services.dart';


enum HapticKind { none, light, medium }

/// The "press shrinks the card" interaction used by nearly every Krono control
/// (`transform: [{ scale: pressed ? 0.97 : 1 }]` + light haptic).
class ScalePressable extends StatefulWidget {
  const ScalePressable({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.97,
    this.haptic = HapticKind.light,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final HapticKind haptic;

  @override
  State<ScalePressable> createState() => _ScalePressableState();
}

class _ScalePressableState extends State<ScalePressable> {
  bool _down = false;

  void _set(bool value) {
    if (_down != value && mounted) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: enabled
          ? () {
              switch (widget.haptic) {
                case HapticKind.light:
                  HapticFeedback.lightImpact();
                case HapticKind.medium:
                  HapticFeedback.mediumImpact();
                case HapticKind.none:
                  break;
              }
              widget.onTap!();
            }
          : null,
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: _down ? 0.95 : 1,
          duration: const Duration(milliseconds: 110),
          child: widget.child,
        ),
      ),
    );
  }
}
