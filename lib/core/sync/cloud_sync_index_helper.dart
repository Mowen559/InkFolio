import 'dart:convert';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import 'sync_shortcut_classifier.dart';

/// 短口令本地索引维护辅助器（与 `CloudSyncDocService` 解耦，保持单文件精简）
class CloudSyncIndexHelper {
  CloudSyncIndexHelper._();

  static const int maxProtectedKeys = 50;

  /// 根据本地 `hk_rules` 重建/增量刷新 `cloud_sync_doc_index_<uid>`
  /// - 保留既有 `originKind`/`originCode`/`pinned`/`lastUsedAt`/`evictedAt`；
  /// - 已删除规则转为 `DELETED` 墓碑（不直接消失以防它端复活）；
  /// - 无来源、超 64KB、本地文件依赖或含敏感查询参数的订阅 URL 均留本地。
  static Future<List<SyncShortcutEntry>> rebuildFromLocalRules({
    required String uid,
    required List<SyncShortcutEntry> existing,
    List<HikerRule>? rulesOverride,
    bool hasWebDav = false,
    bool hasQuotaHeadroom = true,
    int? nowMsOverride,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return existing;
    final now = nowMsOverride ?? DateTime.now().millisecondsSinceEpoch;
    final rules = rulesOverride ?? await _loadAllLocalRules();
    final prevByKey = <String, SyncShortcutEntry>{
      for (final e in existing)
        if (e.key.isNotEmpty) e.key: e,
    };
    final activeKeys = <String>{};
    final next = <SyncShortcutEntry>[];

    for (final rule in rules) {
      final key = rule.id.trim().isNotEmpty ? rule.id.trim() : rule.title.trim();
      if (key.isEmpty) continue;
      activeKeys.add(key);
      final prev = prevByKey[key];
      final entry = SyncShortcutClassifier.classifyRule(
        rule: rule,
        previous: prev,
        hasWebDav: hasWebDav,
        hasQuotaHeadroom: hasQuotaHeadroom,
        nowMs: now,
      );
      next.add(entry);
    }

    // 保留已有 DELETED 墓碑；此前为 SYNCED_REF 且本次已从本地移除的规则转 DELETED
    for (final prev in existing) {
      if (prev.key.isEmpty || activeKeys.contains(prev.key)) continue;
      if (prev.state == RuleSyncState.deleted) {
        if (prev.updatedAt <= 0 || now - prev.updatedAt <= SyncShortcutClassifier.tombstoneRetentionMs) {
          next.add(prev);
        }
      } else if (prev.state == RuleSyncState.syncedRef || prev.state == RuleSyncState.expiredNeedsFix) {
        next.add(prev.copyWith(state: RuleSyncState.deleted, updatedAt: now));
      }
    }
    return next;
  }

  /// 从本机历史推导不透明 `protectedKeys`（仅含规则 `key`，零片名/URL 泄露），
  /// 解决开启 E2EE 后服务端无法读取密文历史而导致历史引用规则被误淘汰的问题。
  static List<String> computeProtectedKeys({
    required List<SyncShortcutEntry> entries,
    required List<Map<String, dynamic>> localHistory,
    int limit = maxProtectedKeys,
  }) {
    if (entries.isEmpty || localHistory.isEmpty) return const [];
    final keyByTitle = <String, String>{};
    for (final e in entries) {
      final t = e.title.trim();
      if (t.isNotEmpty && e.key.isNotEmpty && e.state == RuleSyncState.syncedRef) {
        keyByTitle.putIfAbsent(t, () => e.key);
      }
    }
    final seen = <String>{};
    final out = <String>[];
    for (final h in localHistory) {
      final title = '${h['ruleTitle'] ?? ''}'.trim();
      final key = keyByTitle[title];
      if (key != null && seen.add(key)) {
        out.add(key);
        if (out.length >= limit) break;
      }
    }
    return out;
  }

  static Future<List<HikerRule>> _loadAllLocalRules() async {
    try {
      return await AppDatabase.instance.getAllRules();
    } catch (_) {
      return const [];
    }
  }

  static List<SyncShortcutEntry> decodeIndex(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => SyncShortcutEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {}
    return const [];
  }
}
