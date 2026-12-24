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

  /// 从原始导入文本推断可复用的轻量来源引用（仅针对单条引用口令，绝不记录整段 JSON 正文或带密钥 URL）
  static ({String kind, String code})? detectOriginFromInput(String rawInput) {
    final t = rawInput.trim();
    if (t.isEmpty || t.length > 1024) return null;
    if (t.contains('\n')) return null;
    if (t.toLowerCase().startsWith('dccloud://')) {
      return (kind: 'dccloud', code: t);
    }
    if (t.startsWith('http://') || t.startsWith('https://')) {
      if (SyncShortcutClassifier.hasSensitiveQueryParam(t)) return null;
      return (kind: 'sub_url', code: t);
    }
    if (t.length <= 256 && (t.contains('云口令') || t.contains('云6'))) {
      return (kind: 'cloud_paste', code: t);
    }
    return null;
  }

  /// 将单条规则及其有效来源增量写入本地索引（遵守 64KB/本地依赖/私密参数门禁）
  static List<SyncShortcutEntry> upsertRuleOrigin({
    required List<SyncShortcutEntry> existing,
    required HikerRule rule,
    required String originKind,
    required String originCode,
    bool hasWebDav = false,
    int? nowMsOverride,
  }) {
    final key = rule.id.trim().isNotEmpty ? rule.id.trim() : rule.title.trim();
    if (key.isEmpty) return existing;
    final now = nowMsOverride ?? DateTime.now().millisecondsSinceEpoch;
    final prev = existing.cast<SyncShortcutEntry?>().firstWhere(
          (e) => e?.key == key,
          orElse: () => null,
        );
    final updated = SyncShortcutClassifier.classifyRule(
      rule: rule,
      previous: prev,
      originKind: originKind,
      originCode: originCode,
      hasWebDav: hasWebDav,
      nowMs: now,
    );
    final out = existing.where((e) => e.key != key).toList()..add(updated);
    return out;
  }

  /// 读写并持久化指定用户的索引（供 `CloudSyncDocService` 委托，保持单文件精简）
  static Future<bool> recordRuleOrigin({
    required String uid,
    required HikerRule rule,
    required String originKind,
    required String originCode,
    bool hasWebDav = false,
    Future<String?> Function(String)? kvReadOverride,
    Future<void> Function(String, String)? kvWriteOverride,
    int? nowMsOverride,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty || originKind.trim().isEmpty || originCode.trim().isEmpty) return false;
    if (kvReadOverride == null && !AppDatabase.instance.isDatabaseOpen) return false;
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    final key = 'cloud_sync_doc_index_$cleanUid';
    final next = upsertRuleOrigin(
      existing: decodeIndex(await readKv(key)),
      rule: rule,
      originKind: originKind.trim(),
      originCode: originCode.trim(),
      hasWebDav: hasWebDav,
      nowMsOverride: nowMsOverride,
    );
    await writeKv(key, jsonEncode(next.map((e) => e.toLocalJson()).toList()));
    return true;
  }

  static Future<void> refreshLocalIndex({
    required String uid,
    bool hasWebDav = false,
    Future<String?> Function(String)? kvReadOverride,
    Future<void> Function(String, String)? kvWriteOverride,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;
    if (kvReadOverride == null && !AppDatabase.instance.isDatabaseOpen) return;
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    final key = 'cloud_sync_doc_index_$cleanUid';
    final next = await rebuildFromLocalRules(
      uid: cleanUid,
      existing: decodeIndex(await readKv(key)),
      hasWebDav: hasWebDav,
    );
    await writeKv(key, jsonEncode(next.map((e) => e.toLocalJson()).toList()));
  }

  static Future<int> markOversizedWebDavBackedUp({
    required String uid,
    Future<String?> Function(String)? kvReadOverride,
    Future<void> Function(String, String)? kvWriteOverride,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return 0;
    if (kvReadOverride == null && !AppDatabase.instance.isDatabaseOpen) return 0;
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    final key = 'cloud_sync_doc_index_$cleanUid';
    var count = 0;
    final next = decodeIndex(await readKv(key)).map((e) {
      if (e.state == RuleSyncState.oversized && !e.webdavBackedUp) {
        count++;
        return e.copyWith(webdavBackedUp: true);
      }
      return e;
    }).toList();
    if (count > 0) await writeKv(key, jsonEncode(next.map((e) => e.toLocalJson()).toList()));
    return count;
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
