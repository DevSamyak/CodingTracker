import 'package:flutter/material.dart';

/// Font families bundled in assets/fonts (Inter for UI, JetBrains Mono for numbers),
/// matching src/theme/typography.ts.
class AppText {
  const AppText._();

  static const String inter = 'Inter';
  static const String mono = 'JetBrainsMono';

  /// JetBrains Mono Bold, used for ratings, counts and dates throughout Krono.
  static TextStyle monoStyle({
    double size = 14,
    Color? color,
    double? letterSpacing,
    double? height,
    FontWeight weight = FontWeight.w700,
  }) {
    return TextStyle(
      fontFamily: mono,
      fontSize: size,
      fontWeight: weight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  /// Inter with an explicit weight. Handy because most Krono labels are 800/900.
  static TextStyle ui({
    required double size,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? letterSpacing,
    double? height,
  }) {
    return TextStyle(
      fontFamily: inter,
      fontSize: size,
      fontWeight: weight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  /// Material 3 text theme using Krono's type scale (typography.ts `fontConfig`).
  static TextTheme textTheme(Color color) {
    TextStyle s(double size, FontWeight w, double ls, double lineHeight) =>
        TextStyle(
          fontFamily: inter,
          fontSize: size,
          fontWeight: w,
          letterSpacing: ls,
          height: lineHeight / size,
          color: color,
        );
    return TextTheme(
      displayLarge: s(57, FontWeight.w900, -0.25, 64),
      displayMedium: s(45, FontWeight.w900, 0, 52),
      displaySmall: s(36, FontWeight.w900, 0, 44),
      headlineLarge: s(32, FontWeight.w700, -0.5, 40),
      headlineMedium: s(28, FontWeight.w700, -0.25, 36),
      headlineSmall: s(24, FontWeight.w700, 0, 32),
      titleLarge: s(22, FontWeight.w700, 0, 28),
      titleMedium: s(16, FontWeight.w600, 0.15, 24),
      titleSmall: s(14, FontWeight.w600, 0.1, 20),
      labelLarge: s(14, FontWeight.w700, 0.1, 20),
      labelMedium: s(12, FontWeight.w600, 0.5, 16),
      labelSmall: s(11, FontWeight.w700, 0.5, 16),
      bodyLarge: s(16, FontWeight.w400, 0.15, 24),
      bodyMedium: s(14, FontWeight.w400, 0.25, 20),
      bodySmall: s(12, FontWeight.w400, 0.4, 16),
    );
  }
}
