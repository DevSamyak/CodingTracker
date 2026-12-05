import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Safe crash-reporting & error-boundary abstraction.
///
/// Acts as a safe no-op when Firebase Crashlytics / remote telemetry is not
/// configured, so local builds and tests never fail.
abstract class CrashSink {
  void recordError(Object error, StackTrace stack, {String? context});
  void recordFlutterError(FlutterErrorDetails details);
}

class NoopCrashSink implements CrashSink {
  const NoopCrashSink();

  @override
  void recordError(Object error, StackTrace stack, {String? context}) {
    if (kDebugMode) {
      debugPrint('[ErrorReporter]${context != null ? ' [$context]' : ''} $error');
    }
  }

  @override
  void recordFlutterError(FlutterErrorDetails details) {
    if (kDebugMode) {
      FlutterError.presentError(details);
    }
  }
}

class ErrorReporter {
  ErrorReporter._();

  static CrashSink _sink = const NoopCrashSink();

  static CrashSink get sink => _sink;

  static void configure(CrashSink sink) {
    _sink = sink;
  }

  static void record(Object error, StackTrace stack, {String? context}) {
    try {
      _sink.recordError(error, stack, context: context);
    } catch (_) {}
  }

  static void attachGlobalHandlers() {
    FlutterError.onError = (FlutterErrorDetails details) {
      try {
        _sink.recordFlutterError(details);
      } catch (_) {}
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      record(error, stack, context: 'PlatformDispatcher');
      return true;
    };
  }
}

class AppProviderObserver extends ProviderObserver {
  const AppProviderObserver();

  @override
  void providerDidFail(
    ProviderBase<Object?> provider,
    Object error,
    StackTrace stackTrace,
    ProviderContainer container,
  ) {
    ErrorReporter.record(
      error,
      stackTrace,
      context: 'Provider:${provider.name ?? provider.runtimeType}',
    );
  }
}
