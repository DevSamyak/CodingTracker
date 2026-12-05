import 'dart:async';
import 'dart:math';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../data/api/krono_api.dart';
import '../../data/models/platform.dart';
import 'notification_service.dart';

const List<PlatformId> topicAlertPlatforms = [
  PlatformId.codeforces,
  PlatformId.leetcode,
  PlatformId.codechef,
  PlatformId.atcoder,
];

String resolveDeviceIanaTimezone([DateTime? now]) {
  final tzName = (now ?? DateTime.now()).timeZoneName.toUpperCase();
  const map = <String, String>{
    'IST': 'Asia/Kolkata',
    'EST': 'America/New_York',
    'EDT': 'America/New_York',
    'CST': 'America/Chicago',
    'CDT': 'America/Chicago',
    'MST': 'America/Denver',
    'MDT': 'America/Denver',
    'PST': 'America/Los_Angeles',
    'PDT': 'America/Los_Angeles',
    'BST': 'Europe/London',
    'GMT': 'UTC',
    'UTC': 'UTC',
    'CET': 'Europe/Berlin',
    'CEST': 'Europe/Berlin',
    'JST': 'Asia/Tokyo',
    'KST': 'Asia/Seoul',
    'SGT': 'Asia/Singapore',
  };
  return map[tzName] ?? 'UTC';
}

String topicNameForPlatform(PlatformId p) => 'alerts_${p.name}';

String sanitizePushRoute(String? rawRoute) {
  switch (rawRoute) {
    case '/':
    case '/contests':
    case '/rivals':
    case '/settings':
      return rawRoute!;
    default:
      return '/contests';
  }
}

class IncomingPushMessage {
  const IncomingPushMessage({
    this.title,
    this.body,
    this.data = const {},
    this.messageId,
  });

  final String? title;
  final String? body;
  final Map<String, dynamic> data;
  final String? messageId;

  String get route => sanitizePushRoute(data['route']?.toString());
}

abstract class PushMessagingDriver {
  Future<bool> initialize();
  Future<String?> getToken();
  Stream<String> get onTokenRefresh;
  Stream<IncomingPushMessage> get onForegroundMessage;
  Stream<IncomingPushMessage> get onMessageOpenedApp;
  Future<IncomingPushMessage?> getInitialMessage();
  Future<void> subscribeToTopic(String topic);
  Future<void> unsubscribeFromTopic(String topic);
}

class FirebasePushDriver implements PushMessagingDriver {
  bool _initialized = false;

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  @override
  Future<bool> initialize() async {
    if (_initialized) return true;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _initialized = true;
      return true;
    } catch (e) {
      debugPrint('[FCM] Firebase unavailable cleanly falling back: $e');
      return false;
    }
  }

  IncomingPushMessage _convert(RemoteMessage m) => IncomingPushMessage(
        title: m.notification?.title ?? m.data['title']?.toString(),
        body: m.notification?.body ?? m.data['body']?.toString(),
        data: m.data,
        messageId: m.messageId,
      );

  @override
  Future<String?> getToken() async {
    if (!_initialized) return null;
    try {
      return await _messaging.getToken();
    } catch (e) {
      debugPrint('[FCM] getToken failed: $e');
      return null;
    }
  }

  @override
  Stream<String> get onTokenRefresh =>
      _initialized ? _messaging.onTokenRefresh : const Stream.empty();

  @override
  Stream<IncomingPushMessage> get onForegroundMessage => _initialized
      ? FirebaseMessaging.onMessage.map(_convert)
      : const Stream.empty();

  @override
  Stream<IncomingPushMessage> get onMessageOpenedApp => _initialized
      ? FirebaseMessaging.onMessageOpenedApp.map(_convert)
      : const Stream.empty();

  @override
  Future<IncomingPushMessage?> getInitialMessage() async {
    if (!_initialized) return null;
    try {
      final msg = await _messaging.getInitialMessage();
      return msg != null ? _convert(msg) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> subscribeToTopic(String topic) async {
    if (!_initialized) return;
    try {
      await _messaging.subscribeToTopic(topic);
    } catch (e) {
      debugPrint('[FCM] subscribeToTopic($topic) failed: $e');
    }
  }

  @override
  Future<void> unsubscribeFromTopic(String topic) async {
    if (!_initialized) return;
    try {
      await _messaging.unsubscribeFromTopic(topic);
    } catch (e) {
      debugPrint('[FCM] unsubscribeFromTopic($topic) failed: $e');
    }
  }
}

/// Bridges Firebase Cloud Messaging with local heads-up alerts, deep links,
/// topic subscriptions, and backend device preference synchronization.
class FcmBridge {
  FcmBridge({
    required NotificationService localNotifications,
    required LocalStore store,
    required KronoApi api,
    PushMessagingDriver? driver,
  })  : _local = localNotifications,
        _store = store,
        _api = api,
        _driver = driver ?? FirebasePushDriver();

  static const _fcmTokenKey = 'push_fcm_token';
  static const _deviceIdKey = 'push_device_install_id';
  static const _lastTopicsKey = 'push_subscribed_topics';

  final NotificationService _local;
  final LocalStore _store;
  final KronoApi _api;
  final PushMessagingDriver _driver;

  final List<StreamSubscription<dynamic>> _subs = [];
  void Function(String route)? _onNavigate;
  bool _started = false;
  bool _fcmAvailable = false;

  bool get isPushAvailable => _fcmAvailable;
  String? get cachedToken => _store.getString(_fcmTokenKey);

  String getOrCreateDeviceId() {
    final existing = _store.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final rng = Random.secure();
    final id = List.generate(16, (_) => rng.nextInt(16).toRadixString(16)).join();
    _store.setString(_deviceIdKey, id);
    return id;
  }

  Future<void> start({
    required void Function(String route) onNavigate,
    required List<PlatformId> initialPlatforms,
    required bool notificationsEnabled,
    required String tone,
    String? quietStart,
    String? quietEnd,
    List<({PlatformId platform, String handle})>? handles,
    List<({PlatformId platform, String handle, int? lastRating})>? rivals,
    bool? streakActiveToday,
  }) async {
    _onNavigate = onNavigate;
    _local.attachNavigationHandler(onNavigate);
    if (_started) return;
    _started = true;

    _fcmAvailable = await _driver.initialize();
    if (!_fcmAvailable) return;

    _subs.add(
      _driver.onForegroundMessage.listen((msg) {
        final title = msg.title;
        final body = msg.body;
        if (title == null || body == null) return;
        _local.showRemoteAlert(
          title: title,
          body: body,
          route: msg.route,
          dedupeTag: msg.messageId,
        );
      }),
    );

    _subs.add(
      _driver.onMessageOpenedApp.listen((msg) {
        _onNavigate?.call(msg.route);
      }),
    );

    _subs.add(
      _driver.onTokenRefresh.listen((token) {
        _store.setString(_fcmTokenKey, token);
        unawaited(
          syncRegistration(
            platforms: initialPlatforms,
            notificationsEnabled: notificationsEnabled,
            tone: tone,
            quietStart: quietStart,
            quietEnd: quietEnd,
            handles: handles,
            rivals: rivals,
            streakActiveToday: streakActiveToday,
          ),
        );
      }),
    );

    final initial = await _driver.getInitialMessage();
    if (initial != null) {
      _onNavigate?.call(initial.route);
    }

    final token = await _driver.getToken();
    if (token != null && token.isNotEmpty) {
      await _store.setString(_fcmTokenKey, token);
    }

    await syncTopics(initialPlatforms, enabled: notificationsEnabled);
    await syncRegistration(
      platforms: initialPlatforms,
      notificationsEnabled: notificationsEnabled,
      tone: tone,
      quietStart: quietStart,
      quietEnd: quietEnd,
      handles: handles,
      rivals: rivals,
      streakActiveToday: streakActiveToday,
    );
  }

  Future<void> syncTopics(
    List<PlatformId> enabledPlatforms, {
    required bool enabled,
  }) async {
    final desired = enabled
        ? {
            for (final p in enabledPlatforms)
              if (topicAlertPlatforms.contains(p)) topicNameForPlatform(p),
          }
        : <String>{};

    final previous = _store.getStringList(_lastTopicsKey).toSet();
    await _store.setStringList(_lastTopicsKey, desired.toList()..sort());

    if (!_fcmAvailable) return;
    for (final p in topicAlertPlatforms) {
      final topic = topicNameForPlatform(p);
      if (desired.contains(topic) && !previous.contains(topic)) {
        await _driver.subscribeToTopic(topic);
      } else if (!desired.contains(topic) && previous.contains(topic)) {
        await _driver.unsubscribeFromTopic(topic);
      }
    }
  }

  Future<void> syncRegistration({
    required List<PlatformId> platforms,
    required bool notificationsEnabled,
    required String tone,
    String? quietStart,
    String? quietEnd,
    List<({PlatformId platform, String handle})>? handles,
    List<({PlatformId platform, String handle, int? lastRating})>? rivals,
    bool? streakActiveToday,
  }) async {
    final token = cachedToken;
    if (token == null || token.isEmpty) return;
    final activePlatforms =
        notificationsEnabled ? platforms : const <PlatformId>[];
    try {
      await _api.registerNotificationDevice(
        token: token,
        deviceId: getOrCreateDeviceId(),
        timezone: resolveDeviceIanaTimezone(),
        platforms: activePlatforms,
        quietStart: quietStart,
        quietEnd: quietEnd,
        tone: tone,
        handles: handles,
        rivals: rivals,
        streakActiveToday: streakActiveToday,
      );
    } catch (e) {
      debugPrint('[FCM] Backend sync skipped cleanly: $e');
    }
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }
}

final fcmBridgeProvider = Provider<FcmBridge>((ref) {
  final bridge = FcmBridge(
    localNotifications: ref.watch(notificationServiceProvider),
    store: ref.watch(localStoreProvider),
    api: ref.watch(apiProvider),
  );
  ref.onDispose(() => bridge.dispose());
  return bridge;
});
