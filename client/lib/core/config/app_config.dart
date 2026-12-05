/// Build-time configuration.
///
/// Point the app at your backend with:
///   flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000
///
/// Defaults to the Android emulator's alias for the host machine's localhost.
class AppConfig {
  const AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://codlybackend.onrender.com',
  );

  /// Free-tier hosts can take a while to wake up, so the read timeout is generous.
  static const Duration connectTimeout = Duration(seconds: 20);
  static const Duration receiveTimeout = Duration(seconds: 60);

  /// Profiles are not re-fetched more often than this unless the user pulls to refresh.
  static const Duration profileCacheTtl = Duration(minutes: 15);

  /// Contest syncs triggered by app resume are throttled to this interval.
  static const Duration resumeSyncInterval = Duration(minutes: 15);
}
