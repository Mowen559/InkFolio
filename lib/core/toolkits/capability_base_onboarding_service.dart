import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'capability_base_models.dart';
import 'runtime_env_detector_service.dart';

/// 能力底座向导的版本化提示状态与运行时探测入口。
class CapabilityBaseOnboardingService {
  CapabilityBaseOnboardingService._();
  static final CapabilityBaseOnboardingService instance =
      CapabilityBaseOnboardingService._();

  static const String storageKey = 'sys_capability_base_onboarded_v2';
  static const String legacyStorageKey = 'sys_capability_base_onboarded_v1';

  final Map<String, Set<int>> _completed = {};
  final Map<String, Set<int>> _skipped = {};
  final Set<String> _legacyCompleted = {};
  final Set<String> _legacySkipped = {};
  bool _loaded = false;
  Future<String?> Function(String key)? _readStorage;
  Future<void> Function(String key, String value)? _writeStorage;

  @visibleForTesting
  void bindPersistenceForTesting({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
  }) {
    _readStorage = read;
    _writeStorage = write;
  }

  @visibleForTesting
  void resetForTesting() {
    _completed.clear();
    _skipped.clear();
    _legacyCompleted.clear();
    _legacySkipped.clear();
    _loaded = false;
    _readStorage = null;
    _writeStorage = null;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      _readVersioned(jsonDecode((await _read(storageKey)) ?? ''));
    } catch (_) {}
    try {
      _readLegacy(jsonDecode((await _read(legacyStorageKey)) ?? ''));
    } catch (_) {}
    if (_legacyCompleted.isNotEmpty || _legacySkipped.isNotEmpty) {
      await _persist();
    }
  }

  Future<bool> shouldPromptAfterInstall(String rawKey,
      {int guideVersion = 1}) async {
    await ensureLoaded();
    final key = normalizeCapabilityKey(rawKey);
    if (key.isEmpty) return false;
    if (guideVersion <= 0) {
      return !_legacyCompleted.contains(key) &&
          !_legacySkipped.contains(key) &&
          !_hasVersion(_completed, key, guideVersion) &&
          !_hasVersion(_skipped, key, guideVersion);
    }
    return !_hasVersion(_completed, key, guideVersion) &&
        !_hasVersion(_skipped, key, guideVersion);
  }

  bool isSkippedSync(String rawKey, {int guideVersion = 1}) {
    final key = normalizeCapabilityKey(rawKey);
    return (guideVersion <= 0 && _legacySkipped.contains(key)) ||
        _hasVersion(_skipped, key, guideVersion);
  }

  bool isCompletedSync(String rawKey, {int guideVersion = 1}) {
    final key = normalizeCapabilityKey(rawKey);
    return (guideVersion <= 0 && _legacyCompleted.contains(key)) ||
        _hasVersion(_completed, key, guideVersion);
  }

  Future<void> markOnboarded(String rawKey,
      {bool skipped = false, int guideVersion = 1}) async {
    await ensureLoaded();
    final key = normalizeCapabilityKey(rawKey);
    if (key.isEmpty) return;
    final target = skipped ? _skipped : _completed;
    final other = skipped ? _completed : _skipped;
    target.putIfAbsent(key, () => <int>{}).add(guideVersion);
    other[key]?.remove(guideVersion);
    _legacyCompleted.remove(key);
    _legacySkipped.remove(key);
    await _persist();
  }

  Future<void> clearKey(String rawKey) async {
    await ensureLoaded();
    final key = normalizeCapabilityKey(rawKey);
    if (key.isEmpty) return;
    _completed.remove(key);
    _skipped.remove(key);
    _legacyCompleted.remove(key);
    _legacySkipped.remove(key);
    await _persist();
  }

  Future<String?> _read(String key) => _readStorage != null
      ? _readStorage!(key)
      : AppDatabase.instance.getVar(key);

  void _readVersioned(dynamic raw) {
    if (raw is! Map) return;
    _readVersionMap(raw['completedVersions'], _completed);
    _readVersionMap(raw['skippedVersions'], _skipped);
    _readLegacyList(raw['legacyCompletedKeys'], _legacyCompleted);
    _readLegacyList(raw['legacySkippedKeys'], _legacySkipped);
  }

  void _readLegacy(dynamic raw) {
    if (raw is! Map) return;
    _readLegacyList(raw['completedKeys'], _legacyCompleted);
    _readLegacyList(raw['skippedKeys'], _legacySkipped);
  }

  void _readVersionMap(dynamic raw, Map<String, Set<int>> target) {
    if (raw is! Map) return;
    raw.forEach((key, versions) {
      final normalized = normalizeCapabilityKey('$key');
      if (normalized.isEmpty || versions is! List) return;
      final parsed =
          versions.whereType<num>().map((value) => value.toInt()).toSet();
      if (parsed.isNotEmpty) target[normalized] = parsed;
    });
  }

  void _readLegacyList(dynamic raw, Set<String> target) {
    if (raw is! List) return;
    for (final value in raw) {
      final key = normalizeCapabilityKey('$value');
      if (key.isNotEmpty) target.add(key);
    }
  }

  bool _hasVersion(Map<String, Set<int>> map, String key, int version) =>
      map[key]?.contains(version) ?? false;

  Future<void> _persist() async {
    final payload = jsonEncode({
      'completedVersions': _serializeVersions(_completed),
      'skippedVersions': _serializeVersions(_skipped),
      'legacyCompletedKeys': _legacyCompleted.toList()..sort(),
      'legacySkippedKeys': _legacySkipped.toList()..sort(),
    });
    try {
      if (_writeStorage != null) {
        await _writeStorage!(storageKey, payload);
      } else {
        await AppDatabase.instance.putVar(storageKey, payload);
      }
    } catch (_) {}
  }

  Map<String, List<int>> _serializeVersions(Map<String, Set<int>> source) => {
        for (final entry in source.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value.toList()..sort(),
      };

  /// 探测运行时环境（由当前向导步骤显式触发）。
  Future<RuntimeEnvReport> probeRuntimeSummary({
    Future<RuntimeEnvReport> Function()? overrideProbe,
  }) async =>
      overrideProbe != null
          ? overrideProbe()
          : RuntimeEnvDetectorService.probeAll();
}
