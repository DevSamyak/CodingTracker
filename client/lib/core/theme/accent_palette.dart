import 'dart:ui';

/// The six accent choices from Krono's settings screen (md3-theme.ts `themePalettes`).
enum AccentName { monochrome, blue, emerald, violet, rose, amber }

class AccentPalette {
  const AccentPalette({
    required this.label,
    required this.light,
    required this.dark,
    required this.lightContainer,
    required this.darkContainer,
    required this.onLightContainer,
    required this.onDarkContainer,
  });

  final String label;
  final Color light;
  final Color dark;
  final Color lightContainer;
  final Color darkContainer;
  final Color onLightContainer;
  final Color onDarkContainer;

  static AccentPalette of(AccentName name) => _palettes[name]!;

  static const Map<AccentName, AccentPalette> _palettes = {
    AccentName.monochrome: AccentPalette(
      label: 'Default',
      light: Color(0xFF181A20),
      dark: Color(0xFFF8FAFC),
      lightContainer: Color(0xFFE6E8EF),
      darkContainer: Color(0xFF20232E),
      onLightContainer: Color(0xFF181A20),
      onDarkContainer: Color(0xFFF1F5F9),
    ),
    AccentName.blue: AccentPalette(
      label: 'Cobalt',
      light: Color(0xFF2563EB),
      dark: Color(0xFF60A5FA),
      lightContainer: Color(0xFFDBEAFE),
      darkContainer: Color(0xFF1E3A8A),
      onLightContainer: Color(0xFF1E40AF),
      onDarkContainer: Color(0xFFDBEAFE),
    ),
    AccentName.emerald: AccentPalette(
      label: 'Emerald',
      light: Color(0xFF059669),
      dark: Color(0xFF34D399),
      lightContainer: Color(0xFFD1FAE5),
      darkContainer: Color(0xFF064E3B),
      onLightContainer: Color(0xFF065F46),
      onDarkContainer: Color(0xFFD1FAE5),
    ),
    AccentName.violet: AccentPalette(
      label: 'Violet',
      light: Color(0xFF7C3AED),
      dark: Color(0xFFA78BFA),
      lightContainer: Color(0xFFEDE9FE),
      darkContainer: Color(0xFF4C1D95),
      onLightContainer: Color(0xFF5B21B6),
      onDarkContainer: Color(0xFFEDE9FE),
    ),
    AccentName.rose: AccentPalette(
      label: 'Rose',
      light: Color(0xFFE11D48),
      dark: Color(0xFFFB7185),
      lightContainer: Color(0xFFFFE4E6),
      darkContainer: Color(0xFF881337),
      onLightContainer: Color(0xFF9F1239),
      onDarkContainer: Color(0xFFFFE4E6),
    ),
    AccentName.amber: AccentPalette(
      label: 'Amber',
      light: Color(0xFFD97706),
      dark: Color(0xFFFBBF24),
      lightContainer: Color(0xFFFEF3C7),
      darkContainer: Color(0xFF78350F),
      onLightContainer: Color(0xFF92400E),
      onDarkContainer: Color(0xFFFEF3C7),
    ),
  };
}
