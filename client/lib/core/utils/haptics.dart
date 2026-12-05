import 'package:flutter/services.dart';

/// Thin wrapper over expo-haptics' impact styles.
class Haptics {
  const Haptics._();

  static void light() => HapticFeedback.lightImpact();
  static void medium() => HapticFeedback.mediumImpact();
}
