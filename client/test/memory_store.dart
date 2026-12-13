import 'dart:convert';

import 'package:cpclient/core/storage/local_store.dart';
import 'package:cpclient/data/models/contest.dart';
import 'package:cpclient/data/models/unified_profile.dart';

class MemoryStore implements LocalStore {
  MemoryStore({bool onboarded = true}) {
    _kv['krono_onboarding_completed'] = onboarded;
  }

  final Map<String, UnifiedProfile> _profiles = {};
  final Map<String, UnifiedProfile> _rivals = {};
  final Map<String, Contest> _contests = {};
  final Map<String, Object?> _kv = {};

  @override
  Future<void> clearProfiles() async => _profiles.clear();

  @override
  Future<void> deleteProfile(String id) async => _profiles.remove(id);

  @override
  Future<void> deleteRival(String id) async => _rivals.remove(id);

  @override
  bool getBool(String key, {bool fallback = false}) =>
      _kv[key] is bool ? _kv[key]! as bool : fallback;

  @override
  DateTime? getDateTime(String key) {
    final raw = getString(key);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  @override
  int getInt(String key, {int fallback = 0}) =>
      _kv[key] is int ? _kv[key]! as int : fallback;

  @override
  Map<String, dynamic>? getJson(String key) {
    final raw = getString(key);
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  @override
  List<UnifiedProfile> getProfiles() => _profiles.values.toList();

  @override
  List<UnifiedProfile> getRivals() => _rivals.values.toList();

  @override
  String? getString(String key) => _kv[key] as String?;

  @override
  List<String> getStringList(String key) {
    final v = _kv[key];
    return v is List ? v.map((e) => e.toString()).toList() : const [];
  }

  @override
  List<Contest> getUpcomingContests() => _contests.values.toList();

  @override
  Future<void> saveContest(Contest c) async => _contests[c.id] = c;

  @override
  Future<void> saveProfile(UnifiedProfile p) async => _profiles[p.id] = p;

  @override
  Future<void> saveRival(UnifiedProfile p) async => _rivals[p.id] = p;

  @override
  Future<void> setBool(String key, bool value) async => _kv[key] = value;

  @override
  Future<void> setDateTime(String key, DateTime value) async =>
      setString(key, value.toUtc().toIso8601String());

  @override
  Future<void> setInt(String key, int value) async => _kv[key] = value;

  @override
  Future<void> setJson(String key, Map<String, dynamic> value) =>
      setString(key, jsonEncode(value));

  @override
  Future<void> setString(String key, String value) async => _kv[key] = value;

  @override
  Future<void> setStringList(String key, List<String> value) async =>
      _kv[key] = List<String>.from(value);

  @override
  Future<void> upsertContests(List<Contest> incoming) async {
    for (final c in incoming) {
      _contests[c.id] = c;
    }
  }
}
