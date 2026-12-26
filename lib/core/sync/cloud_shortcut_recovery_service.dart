import 'dart:convert';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import '../market/rule_import_service.dart';
import 'cloud_sync_index_helper.dart';
import 'sync_shortcut_classifier.dart';

typedef RuleRecoverImportFn = Future<({bool success, String message})> Function(
  SyncShortcutEntry entry,
);

/// 云端短口令缺失规则恢复执行器：
/// - 扫描本地 `cloud_sync_doc_index_<uid>` 中 `SYNCED_REF` 且本机缺失的规则；
/// - 逐条通过 `originCode` 安全回拉正文，成功标 `recoveredOnce = true`，404/失效标 `EXPIRED_NEEDS_FIX`（绝不死循环）。
class CloudShortcutRecoveryService {
  CloudShortcutRecoveryService._();
  static final CloudShortcutRecoveryService instance = CloudShortcutRecoveryService._();

  static String _indexKey(String uid) => 'cloud_sync_doc_index_${uid.trim()}';

  /// 查找本机缺失但可从云端短口令恢复的条目
  Future<List<SyncShortcutEntry>> findPendingRecoverable({
    String? userIdOverride,
    Future<String?> Function(String key)? kvReadOverride,
    Set<String>? localIdsOverride,
    Set<String>? localTitlesOverride,
  }) async {
    final uid = (userIdOverride ?? CloudAuthService.instance.userId ?? '').trim();
    if (uid.isEmpty) return const [];
    if (kvReadOverride == null && !AppDatabase.instance.isDatabaseOpen) return const [];
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final entries = CloudSyncIndexHelper.decodeIndex(await readKv(_indexKey(uid)));
    if (entries.isEmpty) return const [];

    final Set<String> localIds;
    final Set<String> localTitles;
    if (localIdsOverride != null && localTitlesOverride != null) {
      localIds = localIdsOverride;
      localTitles = localTitlesOverride;
    } else {
      final rules = await AppDatabase.instance.getAllRuleMetadata();
      localIds = rules.map((r) => r.id.trim()).where((s) => s.isNotEmpty).toSet();
      localTitles = rules.map((r) => r.title.trim()).where((s) => s.isNotEmpty).toSet();
    }

    return entries.where((e) {
      if (!e.isCloudRecoverable || e.recoveredOnce) return false;
      if (localIds.contains(e.key.trim())) return false;
      if (e.title.trim().isNotEmpty && localTitles.contains(e.title.trim())) return false;
      return true;
    }).toList();
  }

  /// 逐条恢复缺失规则（单条异常隔离，失效条目置 `EXPIRED_NEEDS_FIX` 防反复重试）
  Future<({int recovered, int expired, int failed})> recoverMissingRules({
    String? userIdOverride,
    Future<String?> Function(String key)? kvReadOverride,
    Future<void> Function(String key, String value)? kvWriteOverride,
    Set<String>? localIdsOverride,
    Set<String>? localTitlesOverride,
    RuleRecoverImportFn? importerOverride,
    int maxPerRun = 30,
  }) async {
    final uid = (userIdOverride ?? CloudAuthService.instance.userId ?? '').trim();
    if (uid.isEmpty) return (recovered: 0, expired: 0, failed: 0);
    if (kvReadOverride == null && !AppDatabase.instance.isDatabaseOpen) {
      return (recovered: 0, expired: 0, failed: 0);
    }
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    final pending = await findPendingRecoverable(
      userIdOverride: uid,
      kvReadOverride: readKv,
      localIdsOverride: localIdsOverride,
      localTitlesOverride: localTitlesOverride,
    );
    if (pending.isEmpty) return (recovered: 0, expired: 0, failed: 0);

    final importer = importerOverride ??
        (entry) async {
          final res = await RuleImportService.instance.parseAndImport(
            entry.originCode,
            originKind: entry.originKind,
            originCode: entry.originCode,
            activateImported: false,
          );
          return (success: res.success, message: res.message);
        };

    final all = CloudSyncIndexHelper.decodeIndex(await readKv(_indexKey(uid)));
    final byKey = <String, SyncShortcutEntry>{for (final e in all) e.key: e};
    final now = DateTime.now().millisecondsSinceEpoch;
    var recovered = 0;
    var expired = 0;
    var failed = 0;

    for (final entry in pending.take(maxPerRun)) {
      try {
        final outcome = await importer(entry);
        if (outcome.success) {
          byKey[entry.key] = entry.copyWith(recoveredOnce: true, updatedAt: now);
          recovered++;
        } else if (_looksExpired(outcome.message)) {
          byKey[entry.key] = entry.copyWith(
            state: RuleSyncState.expiredNeedsFix,
            reason: RuleSyncReason.remote404,
            updatedAt: now,
          );
          expired++;
        } else {
          failed++;
        }
      } catch (e) {
        if (_looksExpired('$e')) {
          byKey[entry.key] = entry.copyWith(
            state: RuleSyncState.expiredNeedsFix,
            reason: RuleSyncReason.remote404,
            updatedAt: now,
          );
          expired++;
        } else {
          failed++;
        }
      }
    }

    await writeKv(
      _indexKey(uid),
      jsonEncode(byKey.values.map((e) => e.toLocalJson()).toList()),
    );
    return (recovered: recovered, expired: expired, failed: failed);
  }

  static bool _looksExpired(String msg) {
    final lower = msg.toLowerCase();
    return lower.contains('404') ||
        lower.contains('不存在') ||
        lower.contains('已过期') ||
        lower.contains('失效') ||
        lower.contains('not found');
  }
}
