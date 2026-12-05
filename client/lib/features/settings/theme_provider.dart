import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../core/theme/accent_palette.dart';

class ThemeState {
  const ThemeState({required this.isDark, required this.accent});

  final bool isDark;
  final AccentName accent;

  ThemeState copyWith({bool? isDark, AccentName? accent}) => ThemeState(
        isDark: isDark ?? this.isDark,
        accent: accent ?? this.accent,
      );
}

/// Port of useThemeStore. Krono defaults to the light theme.
class ThemeNotifier extends Notifier<ThemeState> {
  static const _darkKey = 'theme_is_dark';
  static const _accentKey = 'theme_accent';

  @override
  ThemeState build() {
    final store = ref.read(localStoreProvider);
    final saved = store.getString(_accentKey);
    final accent = AccentName.values.firstWhere(
      (a) => a.name == saved,
      orElse: () => AccentName.monochrome,
    );
    return ThemeState(isDark: store.getBool(_darkKey), accent: accent);
  }

  void toggle() => setDark(!state.isDark);

  void setDark(bool value) {
    state = state.copyWith(isDark: value);
    ref.read(localStoreProvider).setBool(_darkKey, value);
  }

  void setAccent(AccentName accent) {
    state = state.copyWith(accent: accent);
    ref.read(localStoreProvider).setString(_accentKey, accent.name);
  }
}

final themeProvider =
    NotifierProvider<ThemeNotifier, ThemeState>(ThemeNotifier.new);
