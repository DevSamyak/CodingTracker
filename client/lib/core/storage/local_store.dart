import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../data/models/contest.dart';
import '../../data/models/unified_profile.dart';

/// Offline persistence on top of Hive.
///
/// Krono used SQLite (profiles, rivals, contests) plus AsyncStorage (everything
/// else). Here each entity lives in its own Hive box as a JSON string keyed by id,
/// so no adapters or code generation are needed. Small settings share the `kv` box.
class LocalStore {
  LocalStore._(this._profiles, this._rivals, this._contests, this._kv);

  final Box<String> _profiles;
  final Box<String> _rivals;
  final Box<String> _contests;
  final Box<dynamic> _kv;

  static Future<LocalStore> open() async {
    await Hive.initFlutter();
    return _openBoxes();
  }

  @visibleForTesting
  static Future<LocalStore> openInDirectory(String directoryPath) async {
    Hive.init(directoryPath);
    return _openBoxes();
  }

  static Future<LocalStore> _openBoxes() async {
    final profiles = await Hive.openBox<String>('profiles');
    final rivals = await Hive.openBox<String>('rivals');
    final contests = await Hive.openBox<String>('contests');
    final kv = await Hive.openBox<dynamic>('kv');
    return LocalStore._(profiles, rivals, contests, kv);
  }

  // ---------------------------------------------------------------- profiles

  List<UnifiedProfile> getProfiles() => _readProfiles(_profiles);

  Future<void> saveProfile(UnifiedProfile p) =>
      _profiles.put(p.id, jsonEncode(p.toJson()));

  Future<void> deleteProfile(String id) => _profiles.delete(id);

  Future<void> clearProfiles() => _profiles.clear();

  // ------------------------------------------------------------------ rivals

  List<UnifiedProfile> getRivals() => _readProfiles(_rivals);

  Future<void> saveRival(UnifiedProfile p) =>
      _rivals.put(p.id, jsonEncode(p.toJson()));

  Future<void> deleteRival(String id) => _rivals.delete(id);

  List<UnifiedProfile> _readProfiles(Box<String> box) {
    final out = <UnifiedProfile>[];
    for (final raw in box.values) {
      try {
        out.add(UnifiedProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {
        // Skip rows written by an incompatible older version.
      }
    }
    return out;
  }

  // ---------------------------------------------------------------- contests

  /// Contests that have not ended yet, soonest first. Mirrors
  /// `getUpcomingContests()` including the forecast/job filter.
  List<Contest> getUpcomingContests() {
    final now = DateTime.now();
    final out = <Contest>[];
    for (final raw in _contests.values) {
      try {
        final c = Contest.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        if (!c.endTime.isAfter(now)) continue;
        final title = c.name.toLowerCase();
        if (title.contains('forecast') || title.contains('job')) continue;
        out.add(c);
      } catch (_) {}
    }
    out.sort((a, b) => a.startTime.compareTo(b.startTime));
    return out;
  }

  Future<void> saveContest(Contest c) =>
      _contests.put(c.id, jsonEncode(c.toJson()));

  /// Upserts server contests while keeping the user's local reminder flag
  /// (the "ON CONFLICT DO UPDATE" fix from Krono's changelog), and prunes
  /// contests that ended more than three days ago.
  Future<void> upsertContests(List<Contest> incoming) async {
    final writes = <String, String>{};
    for (final c in incoming) {
      final existingRaw = _contests.get(c.id);
      var reminder = false;
      if (existingRaw != null) {
        try {
          reminder = Contest.fromJson(
            jsonDecode(existingRaw) as Map<String, dynamic>,
          ).reminderSet;
        } catch (_) {}
      }
      writes[c.id] = jsonEncode(c.copyWith(reminderSet: reminder).toJson());
    }
    await _contests.putAll(writes);

    final cutoff = DateTime.now().subtract(const Duration(days: 3));
    final stale = <String>[];
    for (final key in _contests.keys) {
      final raw = _contests.get(key);
      if (raw == null) continue;
      try {
        final c = Contest.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        if (c.endTime.isBefore(cutoff)) stale.add(key as String);
      } catch (_) {
        stale.add(key as String);
      }
    }
    if (stale.isNotEmpty) await _contests.deleteAll(stale);
  }

  // ---------------------------------------------------------------- key/value

  bool getBool(String key, {bool fallback = false}) {
    final v = _kv.get(key);
    return v is bool ? v : fallback;
  }

  Future<void> setBool(String key, bool value) => _kv.put(key, value);

  String? getString(String key) {
    final v = _kv.get(key);
    return v is String ? v : null;
  }

  Future<void> setString(String key, String value) => _kv.put(key, value);

  int getInt(String key, {int fallback = 0}) {
    final v = _kv.get(key);
    return v is int ? v : fallback;
  }

  Future<void> setInt(String key, int value) => _kv.put(key, value);

  List<String> getStringList(String key) {
    final v = _kv.get(key);
    if (v is List) return v.map((e) => e.toString()).toList();
    return const [];
  }

  Future<void> setStringList(String key, List<String> value) =>
      _kv.put(key, value);

  Map<String, dynamic>? getJson(String key) {
    final raw = getString(key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> setJson(String key, Map<String, dynamic> value) =>
      setString(key, jsonEncode(value));

  DateTime? getDateTime(String key) {
    final raw = getString(key);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setDateTime(String key, DateTime value) =>
      setString(key, value.toUtc().toIso8601String());
}

/// Overridden in `main()` once the boxes are open.
final localStoreProvider = Provider<LocalStore>((ref) {
  throw UnimplementedError('localStoreProvider must be overridden in main()');
});
