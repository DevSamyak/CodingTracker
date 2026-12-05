import 'package:flutter/material.dart';

import 'accent_palette.dart';
import 'app_palette.dart';
import 'app_text.dart';

/// Builds the [ThemeData] for a given brightness + accent, equivalent to `getTheme()`
/// in md3-theme.ts. The Krono-specific tokens live in the [AppPalette] extension.
ThemeData buildTheme({required bool isDark, required AccentName accent}) {
  final pal = AppPalette.build(isDark: isDark, accent: accent);

  final scheme = ColorScheme(
    brightness: isDark ? Brightness.dark : Brightness.light,
    primary: pal.primary,
    onPrimary: pal.onAccent,
    primaryContainer: pal.primaryContainer,
    onPrimaryContainer: pal.onPrimaryContainer,
    secondary: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
    onSecondary: isDark ? const Color(0xFF0F172A) : Colors.white,
    secondaryContainer:
        isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
    onSecondaryContainer:
        isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
    tertiary: isDark ? const Color(0xFF60A5FA) : const Color(0xFF3B82F6),
    onTertiary: isDark ? const Color(0xFF0F172A) : Colors.white,
    tertiaryContainer:
        isDark ? const Color(0xFF1E3A8A) : const Color(0xFFDBEAFE),
    onTertiaryContainer:
        isDark ? const Color(0xFFBFDBFE) : const Color(0xFF1E40AF),
    error: pal.error,
    onError: isDark ? const Color(0xFF0F172A) : Colors.white,
    errorContainer: isDark ? const Color(0xFF7F1D1D) : const Color(0xFFFEE2E2),
    onErrorContainer:
        isDark ? const Color(0xFFFECACA) : const Color(0xFF991B1B),
    surface: pal.surface,
    onSurface: pal.onSurface,
    onSurfaceVariant: pal.onSurfaceVariant,
    outline: pal.outline,
    outlineVariant: pal.outlineVariant,
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: isDark ? const Color(0xFF0A0B0E) : Colors.white,
    surfaceContainerLow: pal.surfaceLow,
    surfaceContainer: pal.surfaceContainer,
    surfaceContainerHigh: pal.surfaceVariant,
    surfaceContainerHighest: pal.surfaceHighest,
    shadow: Colors.black,
    scrim: Colors.black,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: scheme.brightness,
    colorScheme: scheme,
    fontFamily: AppText.inter,
    scaffoldBackgroundColor: pal.background,
    canvasColor: pal.background,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    textTheme: AppText.textTheme(pal.onSurface),
    extensions: <ThemeExtension<dynamic>>[pal],
  );

  return base.copyWith(
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return pal.onAccent;
        return pal.isDark ? pal.onSurfaceVariant : Colors.white;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return pal.primary;
        return pal.isDark ? const Color(0x33FFFFFF) : const Color(0x33000000);
      }),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: pal.isDark ? pal.background : pal.surface,
      labelStyle: AppText.ui(size: 14, color: pal.onSurfaceVariant),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: pal.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: pal.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: pal.primary, width: 2),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(cursorColor: pal.primary),
    bottomSheetTheme: const BottomSheetThemeData(
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
  );
}
