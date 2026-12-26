import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../dsl/dsl_host_bridge.dart';
import '../engine/audio_script_source_runner.dart';
import 'dsl_resource_source_store.dart';
import 'source_grant_models.dart';
import 'toolkit_models.dart';
import 'unified_source_domain.dart';

/// 全应用统一公共源池授权矩阵持久化仓储（兼容既有影客/枕音平滑迁移，新第三方默认 deny）
class SourceGrantStore {
  SourceGrantStore._();

  static const String storageKey = 'dsl_source_grant_policies_v1';
  static final ValueNotifier<int> changeEpoch = ValueNotifier<int>(0);

  /// 存量兼容内置应用默认整域自动授权（升级零破坏）
  static const Map<String, Set<String>> _legacyAllowAllDomains = {
    'biecuile-shell-template': {UnifiedSourceDomain.video, UnifiedSourceDomain.tool},
    'zhenyin-music': {UnifiedSourceDomain.audio},
  };

  @visibleForTesting
  static Map<String, String>? memoryOverrideForTest;

  static Future<String?> _readRaw() async {
    if (memoryOverrideForTest != null) return memoryOverrideForTest![storageKey];
    if (!AppDatabase.isInitialized || !AppDatabase.instance.isDatabaseOpen) return null;
    return AppDatabase.instance.getVar(storageKey);
  }

  static Future<void> _writeRaw(String json) async {
    if (memoryOverrideForTest != null) {
      memoryOverrideForTest![storageKey] = json;
      changeEpoch.value++;
      return;
    }
    if (!AppDatabase.isInitialized || !AppDatabase.instance.isDatabaseOpen) return;
    await AppDatabase.instance.putVar(storageKey, json);
    changeEpoch.value++;
  }

  static Future<Map<String, SourceGrantPolicy>> loadAll() async {
    final raw = await _readRaw();
    if (raw == null || raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, SourceGrantPolicy>{};
      decoded.forEach((k, v) {
        if (v is Map) {
          out['$k'] = SourceGrantPolicy.fromJson('$k', Map<String, dynamic>.from(v));
        }
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveAll(Map<String, SourceGrantPolicy> map) async {
    final encoded = jsonEncode(map.map((k, v) => MapEntry(k, v.toJson())));
    await _writeRaw(encoded);
  }

  static Future<SourceGrantPolicy> loadForApp(
    String appId, {
    Set<String> declaredDomains = const {},
  }) async {
    final cleanId = appId.trim();
    final all = await loadAll();
    final existing = all[cleanId];
    if (existing != null) return existing;

    final legacyDomains = _legacyAllowAllDomains[cleanId];
    if (legacyDomains != null) {
      final migrated = SourceGrantPolicy(
        appId: cleanId,
        mode: SourceGrantMode.allowAll,
        allowedDomains: {...legacyDomains, ...declaredDomains},
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      all[cleanId] = migrated;
      await _saveAll(all);
      return migrated;
    }

    return SourceGrantPolicy(
      appId: cleanId,
      mode: SourceGrantMode.deny,
      allowedDomains: declaredDomains,
    );
  }

  static Future<void> saveForApp(SourceGrantPolicy policy) async {
    final all = await loadAll();
    all[policy.appId.trim()] = policy.copyWith(updatedAtMs: DateTime.now().millisecondsSinceEpoch);
    await _saveAll(all);
  }

  /// 单源与全局唯一真值判定：`entry.enabled && (私有自带归属本应用 || 授权矩阵放行)`
  static bool isEntryAllowedForApp(SourceGrantPolicy policy, ToolkitResourceEntry entry) {
    if (!entry.enabled) return false;
    if (entry.isAppContributed && !entry.sharedToPool) {
      return entry.ownerAppId.trim() == policy.appId.trim();
    }
    return policy.isExternalAllowed(
      sourceId: entry.id,
      domain: entry.effectiveDomain,
      packId: entry.packId,
    );
  }

  /// 在指定小程序中撤销某外部源（仅影响该应用，绝不修改公共源池，并失效内存缓存）
  static Future<void> revokeSourceForApp(String appId, String sourceId, {Set<String> declaredDomains = const {}}) async {
    final policy = await loadForApp(appId, declaredDomains: declaredDomains);
    final nextAllowed = Set<String>.from(policy.allowedSourceIds)..remove(sourceId);
    final nextDenied = Set<String>.from(policy.deniedSourceIds)..add(sourceId);
    await saveForApp(policy.copyWith(allowedSourceIds: nextAllowed, deniedSourceIds: nextDenied));
    AudioScriptSourceRunner.invalidateBySourceId(sourceId);
  }

  /// 在指定小程序中授权某个外部源（若此前为 deny，自动切为 custom）
  static Future<void> grantSourceForApp(String appId, String sourceId, {Set<String> declaredDomains = const {}}) async {
    final policy = await loadForApp(appId, declaredDomains: declaredDomains);
    final nextAllowed = Set<String>.from(policy.allowedSourceIds)..add(sourceId);
    final nextDenied = Set<String>.from(policy.deniedSourceIds)..remove(sourceId);
    final nextMode = policy.mode == SourceGrantMode.deny ? SourceGrantMode.custom : policy.mode;
    await saveForApp(policy.copyWith(mode: nextMode, allowedSourceIds: nextAllowed, deniedSourceIds: nextDenied));
  }

  /// 卸载小程序级联清理：仅移除其自带注册项与授权策略，绝不删除用户公共源池资产
  static Future<void> onAppUninstalled(String appId) async {
    final cleanId = appId.trim();
    if (cleanId.isEmpty) return;
    final all = await loadAll();
    if (all.remove(cleanId) != null) {
      await _saveAll(all);
    }
    if (memoryOverrideForTest == null && AppDatabase.isInitialized && AppDatabase.instance.isDatabaseOpen) {
      final entries = await DslResourceSourceStore.loadAll();
      final ownIds = entries
          .where((e) => e.ownerAppId == cleanId && e.originType != UnifiedSourceDomain.originUserImported)
          .map((e) => e.id)
          .toSet();
      if (ownIds.isNotEmpty) {
        await DslResourceSourceStore.removeMany(ownIds);
      }
    }
  }

  /// 公共源池彻底删除单源/整包级联清理：清除幽灵 ID、悬空 `activeSourceId` 与直链缓存
  static Future<void> onSourcesRemoved(Set<String> sourceIds, {Set<String> removedPackIds = const {}}) async {
    if (sourceIds.isEmpty && removedPackIds.isEmpty) return;
    for (final sid in sourceIds) {
      AudioScriptSourceRunner.invalidateBySourceId(sid);
    }
    final all = await loadAll();
    var changed = false;
    final nextMap = <String, SourceGrantPolicy>{};
    for (final e in all.entries) {
      final p = e.value;
      final aSrc = Set<String>.from(p.allowedSourceIds)..removeAll(sourceIds);
      final dSrc = Set<String>.from(p.deniedSourceIds)..removeAll(sourceIds);
      final aPack = Set<String>.from(p.allowedPackIds)..removeAll(removedPackIds);
      final dPack = Set<String>.from(p.deniedPackIds)..removeAll(removedPackIds);
      final order = Map<String, int>.from(p.perAppSortOrder)..removeWhere((k, _) => sourceIds.contains(k));
      if (aSrc.length != p.allowedSourceIds.length ||
          dSrc.length != p.deniedSourceIds.length ||
          aPack.length != p.allowedPackIds.length ||
          dPack.length != p.deniedPackIds.length ||
          order.length != p.perAppSortOrder.length) {
        changed = true;
      }
      nextMap[e.key] = p.copyWith(
        allowedSourceIds: aSrc,
        deniedSourceIds: dSrc,
        allowedPackIds: aPack,
        deniedPackIds: dPack,
        perAppSortOrder: order,
      );
      if (memoryOverrideForTest == null && AppDatabase.isInitialized && AppDatabase.instance.isDatabaseOpen) {
        final prefs = await DslHostBridge.loadAppPrefs(e.key);
        final activeId = '${prefs['activeSourceId'] ?? ''}'.trim();
        if (activeId.isNotEmpty && sourceIds.contains(activeId)) {
          await DslHostBridge.saveAppPref(e.key, 'activeSourceId', '');
        }
      }
    }
    if (changed) await _saveAll(nextMap);
  }
}
