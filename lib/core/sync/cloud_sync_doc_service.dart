import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import 'cloud_sync_doc_models.dart';
import 'cloud_sync_index_helper.dart';
import 'e2ee_sync_key_service.dart';
import 'sync_shortcut_classifier.dart';

export 'cloud_shortcut_recovery_service.dart' show CloudShortcutRecoveryService;
export 'cloud_sync_doc_models.dart' show CloudSyncHealthSummary, SyncDocRequestFn;
export 'cloud_sync_doc_vault.dart' show CloudSyncDocVault;
export 'cloud_sync_index_helper.dart' show CloudSyncIndexHelper;
export 'e2ee_sync_key_service.dart'
    show E2eeSyncKeyService, E2eeDecryptException, E2eeKvReader, E2eeKvWriter;

/// 轻量云文档同步服务（基于 /api/v1/media/sync/docs）：
/// - 正确透传 If-None-Match 请求头；GET 304 且本地未变时零 PUT 短路；
/// - 本地有变但 GET 304 时，先读取本地缓存远端快照或补全量 GET，绝不以空列表覆盖云端；
/// - 确定性载荷哈希（不含墙上时钟 updatedAt）、CAS 409 自动拉取合并重试 1 次；
/// - 持久化 evictedKeys 与远端淘汰传播，绝不删除本地规则。
class CloudSyncDocService {
  CloudSyncDocService._();
  static final CloudSyncDocService instance = CloudSyncDocService._();

  static const String docShortcuts = 'rule_shortcuts_v1';
  static const String docHistory = 'recent_history_v1';
  static const String docVault = 'secret_vault_v1';
  static const int defaultQuotaBytes = 1024 * 1024;
  static const Duration debounceDuration = Duration(seconds: 20);

  static String _indexKey(String uid) => 'cloud_sync_doc_index_$uid';
  static String _metaKey(String uid, String doc) => 'cloud_sync_doc_meta_${uid}_$doc';
  static String _cacheKey(String uid, String doc) => 'cloud_sync_doc_cache_${uid}_$doc';

  final Random _random = Random();
  Timer? _debounceTimer;
  bool _isSyncing = false;
  bool _dirty = false;

  bool get isSyncing => _isSyncing;

  static CloudSyncHealthSummary buildHealthSummary(
    List<SyncShortcutEntry> entries, {
    int usedGzipBytes = 0,
    int quotaBytes = defaultQuotaBytes,
    int historyCount = 0,
  }) =>
      CloudSyncHealthSummary.fromEntries(
        entries,
        usedGzipBytes: usedGzipBytes,
        quotaBytes: quotaBytes,
        historyCount: historyCount,
      );

  /// 记录用户实际打开/使用了某条规则，刷新 lastUsedAt 以防被 LRU 误淘汰
  Future<void> markRuleUsed(
    String ruleKey, {
    String? userIdOverride,
    Future<String?> Function(String)? kvReadOverride,
    Future<void> Function(String, String)? kvWriteOverride,
    int? nowMsOverride,
  }) async {
    final cleanKey = ruleKey.trim();
    final uid = (userIdOverride ?? CloudAuthService.instance.userId ?? '').trim();
    if (cleanKey.isEmpty || uid.isEmpty) return;
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    final now = nowMsOverride ?? DateTime.now().millisecondsSinceEpoch;
    final entries = await _loadIndex(uid, readKv);
    var changed = false;
    final next = entries.map((e) {
      if (e.key == cleanKey) {
        changed = true;
        return e.copyWith(lastUsedAt: now);
      }
      return e;
    }).toList();
    if (changed) await _saveIndex(uid, next, writeKv);
  }

  /// WebDAV 同步成功后，将所有 `OVERSIZED` 条目标记为 `webdavBackedUp = true`
  Future<int> markOversizedWebDavBackedUp({
    String? userIdOverride,
    Future<String?> Function(String)? kvReadOverride,
    Future<void> Function(String, String)? kvWriteOverride,
  }) =>
      CloudSyncIndexHelper.markOversizedWebDavBackedUp(
        uid: userIdOverride ?? CloudAuthService.instance.userId ?? '',
        kvReadOverride: kvReadOverride,
        kvWriteOverride: kvWriteOverride,
      );

  /// 本地规则或历史变更后调用：20s 防抖合并为单次同步，不阻塞 UI
  void scheduleSync({Duration? delay, Future<void> Function()? onExecute}) {
    _dirty = true;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay ?? debounceDuration, () {
      if (!_dirty) return;
      _dirty = false;
      (onExecute ?? () => syncShortcutsAndHistory(localHistory: const [], hasWebDav: false))();
    });
  }

  /// 冷启动同步加 1~5s 随机抖动，打散高峰并发
  Future<void> syncOnStartupWithJitter({required Future<void> Function() task, int maxJitterMs = 5000}) async {
    final waitMs = maxJitterMs > 1000 ? 1000 + _random.nextInt(maxJitterMs - 1000) : 0;
    if (waitMs > 0) await Future<void>.delayed(Duration(milliseconds: waitMs));
    await task();
  }

  void cancelScheduled() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  /// 执行一次完整的 rule_shortcuts_v1 + recent_history_v1 双向增量同步
  Future<({
    bool ok,
    bool notModified,
    List<String> evictedKeys,
    List<Map<String, dynamic>> mergedHistory,
    int usedBytes,
    int quotaBytes,
    bool needsWebDavBackup,
  })> syncShortcutsAndHistory({
    String? userIdOverride,
    bool? loggedInOverride,
    SyncDocRequestFn? requestOverride,
    Future<String?> Function(String key)? kvReadOverride,
    Future<void> Function(String key, String value)? kvWriteOverride,
    List<SyncShortcutEntry>? localEntriesOverride,
    List<Map<String, dynamic>> localHistory = const [],
    bool hasWebDav = false,
    bool? e2eeEnabledOverride,
    E2eeSyncKeyService? keyServiceOverride,
  }) async {
    final auth = CloudAuthService.instance;
    final loggedIn = loggedInOverride ?? (auth.isLoggedIn && (auth.token?.isNotEmpty ?? false));
    final uid = (userIdOverride ?? auth.userId ?? '').trim();
    if (!loggedIn || uid.isEmpty || _isSyncing) {
      return (
        ok: false, notModified: false, evictedKeys: const <String>[],
        mergedHistory: localHistory, usedBytes: 0, quotaBytes: defaultQuotaBytes, needsWebDavBackup: false,
      );
    }
    _isSyncing = true;
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    final req = requestOverride ??
        (method, path, {data, headers}) => auth.executeAuthorizedRequest(
              method, path, data: data, extraHeaders: headers,
            );

    try {
      final localEntries = localEntriesOverride ?? await _loadIndex(uid, readKv);
      final protectedKeys = CloudSyncIndexHelper.computeProtectedKeys(
        entries: localEntries,
        localHistory: localHistory,
      );
      final shortcutOut = await _syncSingleDoc(
        uid: uid, docKey: docShortcuts, req: req, readKv: readKv, writeKv: writeKv,
        isLocalEmpty: localEntries.where(CloudSyncDocCodec.isCloudShortcut).isEmpty,
        buildLocalDigest: () => CloudSyncDocCodec.itemsHash(
          localEntries.where(CloudSyncDocCodec.isCloudShortcut).map((e) => e.toCloudJson()).toList(),
        ),
        mergeAndBuild: (remoteJson) {
          final remoteItems = CloudSyncDocCodec.extractList(remoteJson, 'items')
              .map(SyncShortcutEntry.fromJson).toList();
          final remoteEvicted = CloudSyncDocCodec.extractStringList(remoteJson, 'evictedKeys').toSet();
          final merged = SyncShortcutClassifier.mergeShortcutEntries(localEntries, remoteItems)
              .map((e) => remoteEvicted.contains(e.key) && e.state != RuleSyncState.deleted
                  ? e.copyWith(state: RuleSyncState.evicted, reason: RuleSyncReason.quota)
                  : e)
              .toList();
          final cloudItems = merged.where(CloudSyncDocCodec.isCloudShortcut).map((e) => e.toCloudJson()).toList()
            ..sort((a, b) => '${a['key']}'.compareTo('${b['key']}'));
          return (
            mergedEntries: merged,
            mergedHistory: null,
            payload: <String, dynamic>{
              'schemaVersion': 1,
              'items': cloudItems,
              if (protectedKeys.isNotEmpty) 'protectedKeys': protectedKeys,
              if (remoteEvicted.isNotEmpty) 'evictedKeys': remoteEvicted.toList()..sort(),
            },
            evictedFromRemote: remoteEvicted.toList(),
          );
        },
      );

      final allEvicted = <String>{...shortcutOut.evictedKeys, ...shortcutOut.evictedFromRemote};
      final mergedEntries = shortcutOut.mergedEntries ?? localEntries;
      if (shortcutOut.mergedEntries != null || allEvicted.isNotEmpty) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final updated = mergedEntries.map((e) {
          if (allEvicted.contains(e.key) && e.state != RuleSyncState.deleted) {
            return e.copyWith(
              state: RuleSyncState.evicted, reason: RuleSyncReason.quota,
              evictedAt: e.evictedAt > 0 ? e.evictedAt : now, updatedAt: now,
            );
          }
          return e;
        }).toList();
        await _saveIndex(uid, updated, writeKv);
      }

      final keySvc = keyServiceOverride ?? E2eeSyncKeyService.instance;
      final e2eeEnabled = e2eeEnabledOverride ?? await keySvc.isEnabled(uid, kvReadOverride: readKv);
      final localKey = e2eeEnabled ? await keySvc.loadLocalKey(uid, kvReadOverride: readKv) : null;

      // 默认关闭开关时，绝不向云端读写 recent_history_v1
      var historyOk = true;
      var historyNotMod = true;
      var historyGzip = 0;
      List<Map<String, dynamic>>? mergedHistoryResult = localHistory;
      if (e2eeEnabled && localKey != null) {
        final historyOut = await _syncSingleDoc(
          uid: uid, docKey: docHistory, req: req, readKv: readKv, writeKv: writeKv,
          buildLocalDigest: () => CloudSyncDocCodec.itemsHash(
            SyncShortcutClassifier.mergeRecentHistory(localHistory, const []),
          ),
          decodeRemote: (rawRemote) {
            if (E2eeSyncKeyService.isEncryptedEnvelope(rawRemote)) {
              return E2eeSyncKeyService.decryptEnvelope(rawRemote!, key: localKey.key);
            }
            return rawRemote;
          },
          mergeAndBuild: (remoteJson) {
            final merged = SyncShortcutClassifier.mergeRecentHistory(
              localHistory, CloudSyncDocCodec.extractList(remoteJson, 'items'),
            );
            final sealed = E2eeSyncKeyService.encryptJson(
              <String, dynamic>{'schemaVersion': 1, 'items': merged},
              key: localKey.key,
              salt: localKey.salt,
              iterations: localKey.iterations,
            );
            return (
              mergedEntries: null, mergedHistory: merged,
              payload: sealed,
              evictedFromRemote: const <String>[],
            );
          },
        );
        historyOk = historyOut.ok;
        historyNotMod = historyOut.notModified;
        historyGzip = historyOut.gzipBytes;
        mergedHistoryResult = historyOut.mergedHistory ?? localHistory;
      }

      final needsWebDav = !hasWebDav &&
          mergedEntries.any((e) => e.state == RuleSyncState.oversized && !e.webdavBackedUp);
      return (
        ok: shortcutOut.ok && historyOk,
        notModified: shortcutOut.notModified && historyNotMod,
        evictedKeys: allEvicted.toList(),
        mergedHistory: mergedHistoryResult,
        usedBytes: shortcutOut.gzipBytes + historyGzip,
        quotaBytes: defaultQuotaBytes,
        needsWebDavBackup: needsWebDav,
      );
    } catch (e) {
      debugPrint('[CloudSyncDocService] sync degraded silently: $e');
      return (
        ok: false, notModified: false, evictedKeys: const <String>[],
        mergedHistory: localHistory, usedBytes: 0, quotaBytes: defaultQuotaBytes, needsWebDavBackup: false,
      );
    } finally {
      _isSyncing = false;
    }
  }

  /// 一键物理清空云端最近 200 条历史文档与本地缓存元数据
  Future<bool> clearCloudHistory({
    String? userIdOverride,
    SyncDocRequestFn? requestOverride,
    Future<void> Function(String key, String value)? kvWriteOverride,
  }) async {
    final auth = CloudAuthService.instance;
    final uid = (userIdOverride ?? auth.userId ?? '').trim();
    final req = requestOverride ??
        (method, path, {data, headers}) =>
            auth.executeAuthorizedRequest(method, path, data: data, extraHeaders: headers);
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    try {
      final res = await req('DELETE', '/api/v1/media/sync/docs/$docHistory');
      final ok = res != null && (res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300;
      if (ok && uid.isNotEmpty) {
        await writeKv(_metaKey(uid, docHistory), '');
        await writeKv(_cacheKey(uid, docHistory), '');
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<({
    bool ok,
    bool notModified,
    List<String> evictedKeys,
    List<String> evictedFromRemote,
    int gzipBytes,
    List<SyncShortcutEntry>? mergedEntries,
    List<Map<String, dynamic>>? mergedHistory,
  })> _syncSingleDoc({
    required String uid,
    required String docKey,
    required SyncDocRequestFn req,
    required Future<String?> Function(String key) readKv,
    required Future<void> Function(String key, String value) writeKv,
    required String Function() buildLocalDigest,
    bool isLocalEmpty = false,
    Map<String, dynamic>? Function(Map<String, dynamic>? rawRemote)? decodeRemote,
    required ({
      List<SyncShortcutEntry>? mergedEntries,
      List<Map<String, dynamic>>? mergedHistory,
      Map<String, dynamic> payload,
      List<String> evictedFromRemote,
    }) Function(Map<String, dynamic>? remoteJson) mergeAndBuild,
  }) async {
    final path = '/api/v1/media/sync/docs/$docKey';
    final meta = CloudSyncDocCodec.parseMeta(await readKv(_metaKey(uid, docKey)));
    final localDigest = buildLocalDigest();
    final headers = meta.hash.isNotEmpty ? {'If-None-Match': '"${meta.hash}"'} : null;

    var version = meta.version;
    var lastHash = meta.hash;
    var gzipBytes = meta.gzipBytes;
    var remoteExists = meta.version > 0;
    Map<String, dynamic>? remoteJson;
    var getNotModified = false;

    final getRes = await req('GET', path, headers: headers);
    final status = getRes?.statusCode ?? 0;
    if (status == 304) {
      remoteExists = true;
      getNotModified = true;
      if (localDigest == meta.localDigest) {
        return (
          ok: true, notModified: true, evictedKeys: const <String>[],
          evictedFromRemote: const <String>[], gzipBytes: gzipBytes,
          mergedEntries: null, mergedHistory: null,
        );
      }
      remoteJson = CloudSyncDocCodec.decodeJsonMap(await readKv(_cacheKey(uid, docKey)));
      if (remoteJson == null) {
        final fullGet = await req('GET', path);
        if (fullGet != null && (fullGet.statusCode ?? 0) >= 200 && (fullGet.statusCode ?? 0) < 300) {
          final vo = CloudSyncDocCodec.unwrapData(fullGet.data);
          if (vo is Map) {
            remoteExists = vo['exists'] == true;
            version = CloudSyncDocCodec.asInt(vo['version'], version);
            lastHash = '${vo['contentHash'] ?? lastHash}';
            gzipBytes = CloudSyncDocCodec.asInt(vo['gzipBytes'], gzipBytes);
            remoteJson = CloudSyncDocCodec.decodeJsonMap(vo['payload']);
          }
        }
      }
    } else if (status >= 200 && status < 300) {
      final vo = CloudSyncDocCodec.unwrapData(getRes?.data);
      if (vo is Map) {
        remoteExists = vo['exists'] == true;
        version = CloudSyncDocCodec.asInt(vo['version'], 0);
        lastHash = '${vo['contentHash'] ?? ''}';
        gzipBytes = CloudSyncDocCodec.asInt(vo['gzipBytes'], gzipBytes);
        remoteJson = CloudSyncDocCodec.decodeJsonMap(vo['payload']);
        if (remoteJson != null) await writeKv(_cacheKey(uid, docKey), jsonEncode(remoteJson));
      }
    } else {
      return (
        ok: false, notModified: false, evictedKeys: const <String>[],
        evictedFromRemote: const <String>[], gzipBytes: gzipBytes,
        mergedEntries: null, mergedHistory: null,
      );
    }

    // 远端尚无文档且本地也无有效待同步条目 -> 零空 PUT 短路
    if (!remoteExists && remoteJson == null && isLocalEmpty) {
      return (
        ok: true, notModified: true, evictedKeys: const <String>[],
        evictedFromRemote: const <String>[], gzipBytes: 0,
        mergedEntries: null, mergedHistory: null,
      );
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      final decodedRemote = decodeRemote != null ? decodeRemote(remoteJson) : remoteJson;
      final built = mergeAndBuild(decodedRemote);
      final res = await req('PUT', path, data: {'payload': built.payload, 'expectedVersion': version});
      final putStatus = res?.statusCode ?? 0;
      if (putStatus >= 200 && putStatus < 300) {
        final vo = CloudSyncDocCodec.unwrapData(res?.data);
        final nextVersion = vo is Map ? CloudSyncDocCodec.asInt(vo['version'], version) : version;
        final nextHash = vo is Map ? '${vo['contentHash'] ?? lastHash}' : lastHash;
        final nextGzip = vo is Map ? CloudSyncDocCodec.asInt(vo['gzipBytes'], gzipBytes) : gzipBytes;
        final evicted = vo is Map ? CloudSyncDocCodec.extractStringList(Map<String, dynamic>.from(vo), 'evictedKeys') : const <String>[];
        await writeKv(_cacheKey(uid, docKey), jsonEncode(built.payload));
        await writeKv(_metaKey(uid, docKey), jsonEncode({
          'version': nextVersion, 'hash': nextHash, 'gzipBytes': nextGzip, 'localDigest': localDigest,
        }));
        return (
          ok: true, notModified: getNotModified && nextHash == meta.hash,
          evictedKeys: evicted, evictedFromRemote: built.evictedFromRemote,
          gzipBytes: nextGzip, mergedEntries: built.mergedEntries, mergedHistory: built.mergedHistory,
        );
      }
      if (putStatus == 409 && attempt == 0) {
        final freshGet = await req('GET', path);
        if (freshGet != null && (freshGet.statusCode ?? 0) >= 200 && (freshGet.statusCode ?? 0) < 300) {
          final vo = CloudSyncDocCodec.unwrapData(freshGet.data);
          if (vo is Map) {
            version = CloudSyncDocCodec.asInt(vo['version'], version);
            remoteJson = CloudSyncDocCodec.decodeJsonMap(vo['payload']);
            continue;
          }
        }
      }
      return (
        ok: false, notModified: false, evictedKeys: const <String>[],
        evictedFromRemote: built.evictedFromRemote, gzipBytes: gzipBytes,
        mergedEntries: built.mergedEntries, mergedHistory: built.mergedHistory,
      );
    }
    return (
      ok: false, notModified: false, evictedKeys: const <String>[],
      evictedFromRemote: const <String>[], gzipBytes: gzipBytes,
      mergedEntries: null, mergedHistory: null,
    );
  }

  /// 导入规则时即时记录有效来源引用（dccloud / market / sub_url / cloud_paste）
  Future<bool> recordRuleOrigin(
    HikerRule rule, {
    required String originKind,
    required String originCode,
    bool hasWebDav = false,
    String? userIdOverride,
    Future<String?> Function(String)? kvReadOverride,
    Future<void> Function(String, String)? kvWriteOverride,
    int? nowMsOverride,
  }) =>
      CloudSyncIndexHelper.recordRuleOrigin(
        uid: userIdOverride ?? CloudAuthService.instance.userId ?? '',
        rule: rule,
        originKind: originKind,
        originCode: originCode,
        hasWebDav: hasWebDav,
        kvReadOverride: kvReadOverride,
        kvWriteOverride: kvWriteOverride,
        nowMsOverride: nowMsOverride,
      );

  /// 公开读写本地索引供 `SyncManager` 在规则变更后增量刷新
  Future<void> refreshLocalIndex({
    String? userIdOverride,
    bool hasWebDav = false,
    Future<String?> Function(String)? kvReadOverride,
    Future<void> Function(String, String)? kvWriteOverride,
  }) =>
      CloudSyncIndexHelper.refreshLocalIndex(
        uid: userIdOverride ?? CloudAuthService.instance.userId ?? '',
        hasWebDav: hasWebDav,
        kvReadOverride: kvReadOverride,
        kvWriteOverride: kvWriteOverride,
      );

  Future<List<SyncShortcutEntry>> _loadIndex(String uid, Future<String?> Function(String) readKv) async =>
      CloudSyncIndexHelper.decodeIndex(await readKv(_indexKey(uid)));

  Future<void> _saveIndex(
    String uid, List<SyncShortcutEntry> entries, Future<void> Function(String, String) writeKv,
  ) =>
      writeKv(_indexKey(uid), jsonEncode(entries.map((e) => e.toLocalJson()).toList()));
}
