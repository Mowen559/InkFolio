import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'capability_base_models.dart';
import 'runtime_env_detector_service.dart';

/// 能力底座「环境确认 → 外部源导入 → 进入工作台」三步引导状态存储服务
class CapabilityBaseOnboardingService {
  CapabilityBaseOnboardingService._();
  static final CapabilityBaseOnboardingService instance = CapabilityBaseOnboardingService._();

  static const String storageKey = 'sys_capability_base_onboarded_v1';

  final Set<String> _completedKeys = {};
  final Set<String> _skippedKeys = {};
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
    _completedKeys.clear();
    _skippedKeys.clear();
    _loaded = false;
    _readStorage = null;
    _writeStorage = null;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await (_readStorage != null ? _readStorage!(storageKey) : AppDatabase.instance.getVar(storageKey));
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (decoded['completedKeys'] is List) {
        for (final k in decoded['completedKeys'] as List) {
          final norm = normalizeCapabilityKey('$k');
          if (norm.isNotEmpty) _completedKeys.add(norm);
        }
      }
      if (decoded['skippedKeys'] is List) {
        for (final k in decoded['skippedKeys'] as List) {
          final norm = normalizeCapabilityKey('$k');
          if (norm.isNotEmpty) _skippedKeys.add(norm);
        }
      }
    } catch (_) {}
  }

  Future<bool> shouldPromptAfterInstall(String rawKey) async {
    await ensureLoaded();
    final key = normalizeCapabilityKey(rawKey);
    if (key.isEmpty) return false;
    return !_completedKeys.contains(key) && !_skippedKeys.contains(key);
  }

  bool isSkippedSync(String rawKey) => _skippedKeys.contains(normalizeCapabilityKey(rawKey));
  bool isCompletedSync(String rawKey) => _completedKeys.contains(normalizeCapabilityKey(rawKey));

  Future<void> markOnboarded(String rawKey, {bool skipped = false}) async {
    await ensureLoaded();
    final key = normalizeCapabilityKey(rawKey);
    if (key.isEmpty) return;
    if (skipped) {
      _skippedKeys.add(key);
    } else {
      _completedKeys.add(key);
      _skippedKeys.remove(key);
    }
    await _persist();
  }

  Future<void> clearKey(String rawKey) async {
    await ensureLoaded();
    final key = normalizeCapabilityKey(rawKey);
    if (key.isEmpty) return;
    _completedKeys.remove(key);
    _skippedKeys.remove(key);
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final payload = jsonEncode({
        'completedKeys': _completedKeys.toList()..sort(),
        'skippedKeys': _skippedKeys.toList()..sort(),
      });
      if (_writeStorage != null) {
        await _writeStorage!(storageKey, payload);
      } else {
        await AppDatabase.instance.putVar(storageKey, payload);
      }
    } catch (_) {}
  }

  /// 探测运行时环境（供向导第一步展示）
  Future<RuntimeEnvReport> probeRuntimeSummary({
    Future<RuntimeEnvReport> Function()? overrideProbe,
  }) async {
    if (overrideProbe != null) return overrideProbe();
    return RuntimeEnvDetectorService.probeAll();
  }
}
