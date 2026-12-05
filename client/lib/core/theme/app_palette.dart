import 'package:flutter/material.dart';

import 'accent_palette.dart';

/// Krono's colour tokens (src/theme/colors.ts + the dynamic accent from md3-theme.ts),
/// exposed as a [ThemeExtension] so widgets can read `context.pal.cardBg` etc.
///
/// Names mirror the React Native Paper tokens used all over the original screens:
///   colors.surface          -> [surface]
///   colors.surfaceVariant   -> [surfaceVariant]   (surfaceContainerHigh)
///   colors.onSurface        -> [onSurface]
///   colors.onSurfaceVariant -> [onSurfaceVariant]
///   colors.outline          -> [outline]
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceLow,
    required this.surfaceContainer,
    required this.surfaceVariant,
    required this.surfaceHighest,
    required this.outline,
    required this.outlineVariant,
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.textMuted,
    required this.primary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.error,
    required this.success,
    required this.warning,
    required this.info,
  });

  final bool isDark;
  final Color background;
  final Color surface;
  final Color surfaceLow;
  final Color surfaceContainer;
  final Color surfaceVariant;
  final Color surfaceHighest;
  final Color outline;
  final Color outlineVariant;
  final Color onSurface;
  final Color onSurfaceVariant;
  final Color textMuted;
  final Color primary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color error;
  final Color success;
  final Color warning;
  final Color info;

  // ---- Frequently repeated derived values from the RN styles --------------

  /// `dark ? colors.surfaceVariant : colors.surface` - the standard card background.
  Color get cardBg => isDark ? surfaceVariant : surface;

  /// `rgba(255,255,255,0.06)` / `rgba(0,0,0,0.04)` - chips, pills, icon buttons.
  Color get subtleFill =>
      isDark ? const Color(0x0FFFFFFF) : const Color(0x0A000000);

  /// `rgba(255,255,255,0.05)` / `rgba(0,0,0,0.03)` - meta pills.
  Color get faintFill =>
      isDark ? const Color(0x0DFFFFFF) : const Color(0x08000000);

  /// `rgba(255,255,255,0.12)` / `rgba(0,0,0,0.08)` - active icon-button background.
  Color get strongFill =>
      isDark ? const Color(0x1FFFFFFF) : const Color(0x14000000);

  /// Hairline dividers inside cards.
  Color get divider =>
      isDark ? const Color(0x0FFFFFFF) : const Color(0x0F000000);

  /// Progress-bar tracks: `rgba(255,255,255,0.08)` / `rgba(0,0,0,0.06)`.
  Color get track =>
      isDark ? const Color(0x14FFFFFF) : const Color(0x0F000000);

  /// Text/icon colour on top of [primary] buttons: `dark ? #0F172A : #FFFFFF`.
  Color get onAccent => isDark ? const Color(0xFF0F172A) : Colors.white;

  /// Tab bar background.
  Color get tabBarBg => isDark ? surfaceLow : surface;

  // ---- Factory ------------------------------------------------------------

  factory AppPalette.build({
    required bool isDark,
    required AccentName accent,
  }) {
    final a = AccentPalette.of(accent);
    if (isDark) {
      return AppPalette(
        isDark: true,
        background: const Color(0xFF0D0E12),
        surface: const Color(0xFF16181F),
        surfaceLow: const Color(0xFF12141A),
        surfaceContainer: const Color(0xFF181B23),
        surfaceVariant: const Color(0xFF20232E),
        surfaceHighest: const Color(0xFF282C3A),
        outline: const Color.fromRGBO(255, 255, 255, 0.14),
        outlineVariant: const Color.fromRGBO(255, 255, 255, 0.05),
        onSurface: const Color(0xFFF8FAFC),
        onSurfaceVariant: const Color(0xFF94A3B8),
        textMuted: const Color(0xFF64748B),
        primary: a.dark,
        primaryContainer: a.darkContainer,
        onPrimaryContainer: a.onDarkContainer,
        error: const Color(0xFFF87171),
        success: const Color(0xFF34D399),
        warning: const Color(0xFFFBBF24),
        info: const Color(0xFF60A5FA),
      );
    }
    return AppPalette(
      isDark: false,
      background: const Color(0xFFF8F9FC),
      surface: Colors.white,
      surfaceLow: const Color(0xFFF3F4F8),
      surfaceContainer: const Color(0xFFECEEF4),
      surfaceVariant: const Color(0xFFE6E8EF),
      surfaceHighest: const Color(0xFFDFE2EA),
      outline: const Color.fromRGBO(0, 0, 0, 0.12),
      outlineVariant: const Color.fromRGBO(0, 0, 0, 0.05),
      onSurface: const Color(0xFF0F172A),
      onSurfaceVariant: const Color(0xFF475569),
      textMuted: const Color(0xFF94A3B8),
      primary: a.light,
      primaryContainer: a.lightContainer,
      onPrimaryContainer: a.onLightContainer,
      error: const Color(0xFFEF4444),
      success: const Color(0xFF10B981),
      warning: const Color(0xFFF59E0B),
      info: const Color(0xFF3B82F6),
    );
  }

  @override
  AppPalette copyWith({Color? primary}) => AppPalette(
        isDark: isDark,
        background: background,
        surface: surface,
        surfaceLow: surfaceLow,
        surfaceContainer: surfaceContainer,
        surfaceVariant: surfaceVariant,
        surfaceHighest: surfaceHighest,
        outline: outline,
        outlineVariant: outlineVariant,
        onSurface: onSurface,
        onSurfaceVariant: onSurfaceVariant,
        textMuted: textMuted,
        primary: primary ?? this.primary,
        primaryContainer: primaryContainer,
        onPrimaryContainer: onPrimaryContainer,
        error: error,
        success: success,
        warning: warning,
        info: info,
      );

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return t < 0.5 ? this : other;
  }
}

extension AppPaletteContext on BuildContext {
  /// Krono design tokens for the current theme.
  AppPalette get pal => Theme.of(this).extension<AppPalette>()!;
}
