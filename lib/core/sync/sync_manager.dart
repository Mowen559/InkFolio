import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import '../device/tv_edition_profile.dart';
import '../market/rule_import_service.dart';
import 'sync_models.dart';
import 'cloud_account_sync_service.dart';
import 'cloud_sync_doc_models.dart';
import 'cloud_sync_doc_service.dart';
import 'secret_vault_bundle_adapter.dart';
import 'webdav_domain_sync_service.dart';
import 'webdav_network_guard.dart';
import 'webdav_sync_service.dart';
import 'webdav_sync_state.dart';
import 'lan_sync_service.dart';

/// 全端数据同步与备份调度统一中枢 (SyncManager)
///
/// 核心策略：
/// - 云端仅托管加密后的 WebDAV 连接配置，不存储用户浏览历史/收藏/规则等个人业务数据；
/// - 登录云端并配置 WebDAV 后，本地历史变更异步推送至用户私有 WebDAV；
/// - 换新设备登录云端账号后，自动从云端拉取 WebDAV 配置并静默拉取历史记录。
class SyncManager extends ChangeNotifier {
  static final SyncManager instance = SyncManager._init();

  WebDavConfig _webDavConfig = const WebDavConfig();
  WebDavSyncState _syncState = const WebDavSyncState();
  SyncResult? _lastSyncResult;
  SyncResult? _lastCloudSyncResult;
  bool _isSyncing = false;
  Timer? _pushDebounceTimer;
  Timer? _cloudDebounceTimer;
  bool _pendingUrgentPush = false;
  bool _pendingPushAfterSync = false;
  bool _ruleListenerAttached = false;
  bool _suppressRuleChangeLoop = false;
  @visibleForTesting
  Duration asyncPushDebounce = const Duration(seconds: 3);
  @visibleForTesting
  Duration nonUrgentPushDebounce = const Duration(seconds: 30);

  SyncManager._init();

  WebDavConfig get webDavConfig => _webDavConfig;
  WebDavSyncState get syncState => _syncState;
  SyncResult? get lastSyncResult => _lastSyncResult;
  SyncResult? get lastCloudSyncResult => _lastCloudSyncResult;
  bool get isSyncing => _isSyncing;

  /// 初始化并加载配置（遵循用户自动拉取/Wi-Fi/频率策略，绝不在每次启动盲目全量下载）
  Future<void> init() async {
    AppDatabase.instance.onUserDataChanged = () => _handleUserDataChanged(urgent: false);
    AppDatabase.instance.onUrgentUserDataChanged = () => _handleUserDataChanged(urgent: true);
    final rawConfig = await AppDatabase.instance.getVar('sys_webdav_config');
    if (rawConfig != null && rawConfig.isNotEmpty) {
      try {
        final map = jsonDecode(rawConfig) as Map<String, dynamic>;
        _webDavConfig = WebDavConfig.fromMap(map);
      } catch (_) {}
    }
    _syncState = await WebDavSyncState.load();
    if (!_ruleListenerAttached) {
      _ruleListenerAttached = true;
      RuleImportService.changeNotifier.addListener(_handleLocalRulesChanged);
    }
    notifyListeners();

    if (!TvEditionProfile.enableStartupAutoPullSync) {
      return;
    }
    if (CloudAuthService.instance.isLoggedIn) {
      unawaited(syncCloudAccount());
      unawaited(syncWebDavFromCloudAndPull(triggerDataSync: false).then((_) => maybeAutoPullOnStartup()));
    } else if (_webDavConfig.autoSyncOnStartup && _webDavConfig.url.isNotEmpty) {
      unawaited(maybeAutoPullOnStartup());
    }
  }

  void _handleUserDataChanged({required bool urgent}) {
    scheduleAsyncWebDavPush(urgent: urgent);
    scheduleCloudAccountSync(urgent: urgent);
  }

  void _handleLocalRulesChanged() {
    if (_suppressRuleChangeLoop || !CloudAuthService.instance.isLoggedIn) return;
    CloudSyncDocService.instance.scheduleSync(
      onExecute: () => _syncLightweightDocsQuietly(),
    );
  }

  void _notifyRulesChangedFromSync() {
    _suppressRuleChangeLoop = true;
    try {
      RuleImportService.changeNotifier.notifyRuleChanged();
    } finally {
      _suppressRuleChangeLoop = false;
    }
  }

  /// 按 Wi-Fi 守卫、自启动开关与频率冷却决定是否在启动时增量同步（优先使用 V2 分域树）
  Future<SyncResult?> maybeAutoPullOnStartup() async {
    if (_isSyncing || !_webDavConfig.autoSyncOnStartup || _webDavConfig.url.trim().isEmpty) {
      return null;
    }
    final netCheck = await WebDavNetworkGuard.canAutoSync(_webDavConfig);
    if (!netCheck.allowed) {
      _lastSyncResult = SyncResult(success: true, skipped: true, message: netCheck.reason);
      notifyListeners();
      return _lastSyncResult;
    }
    final state = await WebDavSyncState.load();
    final now = DateTime.now().millisecondsSinceEpoch;
    final cooldownMs = _webDavConfig.syncIntervalMinutes * 60 * 1000;
    if (cooldownMs > 0 && state.lastAutoPullAt > 0 && (now - state.lastAutoPullAt) < cooldownMs) {
      return null;
    }
    await WebDavSyncState.save(state.copyWith(lastAutoPullAt: now));
    return await syncDomainWebDav();
  }

  /// 保存 WebDAV 配置（已登录且 syncToCloud=true 时同步加密托管至云端，不触发盲目并发上传）
  Future<void> saveWebDavConfig(WebDavConfig config, {bool syncToCloud = true}) async {
    _webDavConfig = config;
    await AppDatabase.instance.runWithoutChangeNotification(
      () => AppDatabase.instance.putVar('sys_webdav_config', jsonEncode(config.toMap())),
    );
    notifyListeners();

    final auth = CloudAuthService.instance;
    if (syncToCloud && auth.isLoggedIn && auth.token != null && config.url.isNotEmpty) {
      unawaited(_pushWebDavConfigToCloud(config));
    }
  }

  /// 重置同步游标与远端云盘状态记录（保留本地全部规则、历史与收藏）
  Future<void> resetSyncState() async {
    await WebDavSyncState.resetAllCursorsAndState(remoteDir: _webDavConfig.remoteDir);
    _syncState = await WebDavSyncState.load();
    _lastSyncResult = SyncResult(success: true, message: '已重置同步游标（本地规则与数据已完整保留）');
    notifyListeners();
  }

  /// 清除本机 WebDAV 凭据与同步游标（退出云端登录时调用，不删本地规则与历史）
  Future<void> clearLocalWebDavConfig() async {
    _pushDebounceTimer?.cancel();
    _pushDebounceTimer = null;
    _pendingUrgentPush = false;
    _pendingPushAfterSync = false;
    _isSyncing = false;
    _webDavConfig = const WebDavConfig();
    _lastSyncResult = null;
    await WebDavSyncState.resetAllCursorsAndState();
    _syncState = await WebDavSyncState.load();
    await AppDatabase.instance.runWithoutChangeNotification(() async {
      await AppDatabase.instance.putVar('sys_webdav_config', '');
      await AppDatabase.instance.putVar(WebDavSyncState.legacyCursorKey, '');
    });
    notifyListeners();
  }

  Future<void> _pushWebDavConfigToCloud(WebDavConfig config) async {
    await CloudAuthService.instance.pushWebDavConfigToCloud(config);
  }

  /// 登录后同步云端托管的 WebDAV 配置（默认尊重本机策略，不再每次强制全量拉取）
  Future<bool> syncWebDavFromCloudAndPull({bool triggerDataSync = true}) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn || auth.token == null) return false;

    final pulled = await auth.pullWebDavConfigFromCloud(triggerDataSync: triggerDataSync);
    if (pulled) return true;

    if (_webDavConfig.url.isNotEmpty) {
      unawaited(auth.pushWebDavConfigToCloud(_webDavConfig));
      if (triggerDataSync && _webDavConfig.autoSyncOnStartup) {
        await maybeAutoPullOnStartup();
      }
    }
    return false;
  }

  /// 数据变动后异步防抖增量推送（受 autoPushEnabled 与 wifiOnly 守护；本地已发生真实写入时不再被 15 分钟拉取冷却延后丢推）
  void scheduleAsyncWebDavPush({bool urgent = false}) {
    if (!_webDavConfig.autoPushEnabled || _webDavConfig.url.trim().isEmpty) {
      return;
    }
    final recentUrgent =
        DateTime.now().millisecondsSinceEpoch - AppDatabase.instance.lastUrgentMutationAt < 5000;
    if (urgent || recentUrgent) _pendingUrgentPush = true;
    if (_isSyncing) {
      _pendingPushAfterSync = true;
      return;
    }
    final delay = _pendingUrgentPush ? asyncPushDebounce : nonUrgentPushDebounce;
    _pushDebounceTimer?.cancel();
    _pushDebounceTimer = Timer(delay, () {
      unawaited(_executeScheduledPush());
    });
  }

  void scheduleCloudAccountSync({bool urgent = false}) {
    if (!CloudAuthService.instance.isLoggedIn) return;
    _cloudDebounceTimer?.cancel();
    _cloudDebounceTimer = Timer(Duration(seconds: urgent ? 2 : 5), () {
      unawaited(syncCloudAccount());
    });
  }

  void _flushPendingPushAfterSync() {
    if (!_pendingPushAfterSync) return;
    final urgent = _pendingUrgentPush;
    _pendingPushAfterSync = false;
    scheduleAsyncWebDavPush(urgent: urgent);
  }

  Future<void> _executeScheduledPush() async {
    _pendingUrgentPush = false;
    if (_isSyncing || !_webDavConfig.autoPushEnabled || _webDavConfig.url.trim().isEmpty) {
      return;
    }
    final netCheck = await WebDavNetworkGuard.canAutoSync(_webDavConfig);
    if (!netCheck.allowed) {
      return;
    }
    // 单一主写路径走 WebDAV V2.1 分域增量同步（避免同时双写 V1 + V2 造成双倍流量与游标冲突）
    await syncDomainWebDav();
  }

  /// 执行一次 WebDAV V2 分域文件树双向同步（参照我的听书/Legado 按域增量合并）
  Future<SyncResult> syncDomainWebDav({bool migrateLegacyIfAbsent = true}) async {
    if (_isSyncing) {
      return SyncResult(success: true, skipped: true, message: '同步正在执行中');
    }
    _isSyncing = true;
    notifyListeners();
    try {
      final result = await WebDavDomainSyncService.instance.sync(
        _webDavConfig,
        migrateLegacyIfAbsent: migrateLegacyIfAbsent,
      );
      _syncState = await WebDavSyncState.load();
      _lastSyncResult = result;
      if (result.success && !result.cloudDeleted && !result.skipped && result.ruleCount > 0) {
        _notifyRulesChangedFromSync();
      }
      return result;
    } finally {
      _isSyncing = false;
      notifyListeners();
      _flushPendingPushAfterSync();
    }
  }

  /// 执行一次云端账号超轻漫游同步（偏好、收藏、短口令索引与最近 200 条历史文档）
  Future<SyncResult> syncCloudAccount() async {
    final result = await CloudAccountSyncService.instance.syncForCurrentUser();
    if (CloudAuthService.instance.isLoggedIn && AppDatabase.instance.isDatabaseOpen) {
      unawaited(_syncLightweightDocsQuietly());
    }
    _lastCloudSyncResult = result;
    notifyListeners();
    return result;
  }

  Future<void> _syncLightweightDocsQuietly() async {
    try {
      final rows = await AppDatabase.instance.getHistoryList(limit: 200);
      final localHistory = rows
          .map((r) => <String, dynamic>{
                'ruleTitle': '${r['rule_title'] ?? ''}',
                'title': '${r['series_title'] ?? r['title'] ?? ''}',
                'episodeTitle': '${r['episode_title'] ?? ''}',
                'detailUrl': '${r['detail_url'] ?? ''}',
                'picUrl': '${r['pic_url'] ?? ''}',
                'mediaType': '${r['media_type'] ?? 'video'}',
                'progressMs': CloudSyncDocCodec.asInt(r['progress']) * 1000,
                'durationMs': CloudSyncDocCodec.asInt(r['duration']) * 1000,
                'updatedAt': CloudSyncDocCodec.asInt(r['update_time']),
              })
          .toList();
      final uid = (CloudAuthService.instance.userId ?? '').trim();
      final hasWebDav = _webDavConfig.url.trim().isNotEmpty;
      if (uid.isNotEmpty) {
        final activeRuleId = (await AppDatabase.instance.getActiveRuleId() ?? '').trim();
        await CloudSyncDocService.instance.refreshLocalIndex(hasWebDav: hasWebDav);
        if (activeRuleId.isNotEmpty) {
          await CloudSyncDocService.instance.markRuleUsed(activeRuleId);
        }
      }
      final e2eeActive = uid.isNotEmpty &&
          await E2eeSyncKeyService.instance.isEnabled(uid) &&
          await E2eeSyncKeyService.instance.loadLocalKey(uid) != null;
      final docRes = await CloudSyncDocService.instance.syncShortcutsAndHistory(
        localHistory: localHistory,
        hasWebDav: hasWebDav,
        e2eeEnabledOverride: e2eeActive,
      );
      // 仅在 E2EE 开启且确实同步了云端历史时回写本地，避免短口令更新误触发本地历史全量重导入
      if (e2eeActive && docRes.ok && !docRes.notModified && docRes.mergedHistory.isNotEmpty) {
        final snapshotRows = docRes.mergedHistory
            .map((h) => <String, dynamic>{
                  'rule_title': h['ruleTitle'] ?? '',
                  'series_title': h['title'] ?? '',
                  'episode_title': h['episodeTitle'] ?? '',
                  'detail_url': h['detailUrl'] ?? '',
                  'pic_url': h['picUrl'] ?? '',
                  'media_type': h['mediaType'] ?? 'video',
                  'progress': CloudSyncDocCodec.asInt(h['progressMs']) ~/ 1000,
                  'duration': CloudSyncDocCodec.asInt(h['durationMs']) ~/ 1000,
                  'update_time': CloudSyncDocCodec.asInt(h['updatedAt']),
                })
            .toList();
        await AppDatabase.instance.runWithoutChangeNotification(
          () => AppDatabase.instance.importSnapshot({'history': snapshotRows}),
        );
      }
      // 若用户已开启 E2EE 开关且本机已有派生密钥，同步加密私密金库（内部按 plainDigest 去重）
      if (e2eeActive) {
        try {
          final pulled = await CloudSyncDocVault.pullAndDecrypt(
            uid: uid,
            keyService: E2eeSyncKeyService.instance,
          );
          if (pulled.ok && pulled.secrets != null && pulled.secrets!.isNotEmpty) {
            await SecretVaultBundleAdapter.mergeDecryptedSecrets(pulled.secrets!);
          }
          final mergedSecrets = await SecretVaultBundleAdapter.exportLocalSecrets();
          if (mergedSecrets.length > 1) {
            await CloudSyncDocVault.encryptAndPush(
              uid: uid,
              secrets: mergedSecrets,
              keyService: E2eeSyncKeyService.instance,
            );
          }
        } catch (e) {
          debugPrint('[SyncManager] E2EE vault sync skipped: $e');
        }
      }
    } catch (e) {
      debugPrint('[SyncManager] lightweight doc sync skipped: $e');
    }
  }

  /// 双通道一键协同：云端账号超轻同步 + WebDAV V2 分域同步
  Future<SyncResult> syncAll() async {
    if (CloudAuthService.instance.isLoggedIn) {
      await syncCloudAccount();
    }
    if (_webDavConfig.url.trim().isNotEmpty) {
      return await syncDomainWebDav();
    }
    return _lastCloudSyncResult ?? SyncResult(success: true, skipped: true, message: '已同步云端轻量状态，建议配置 WebDAV 以同步全部源与历史');
  }

  /// 推送至 WebDAV (默认仅推送轻量增量补丁，forceFull=true 执行全量快照推送)
  Future<SyncResult> pushToWebDav({bool forceFull = false, bool? compactSnapshot}) async {
    if (_isSyncing) return SyncResult(success: true, skipped: true, message: '同步正在执行中');
    _isSyncing = true;
    notifyListeners();

    try {
      final result = forceFull
          ? await WebDavSyncService.instance.pushBackup(_webDavConfig)
          : await WebDavSyncService.instance.pushDelta(_webDavConfig, compactSnapshot: compactSnapshot);
      _syncState = await WebDavSyncState.load();
      _lastSyncResult = result;
      if (result.success && !result.cloudDeleted && !result.skipped && result.ruleCount > 0) {
        _notifyRulesChangedFromSync();
      }
      return result;
    } finally {
      _isSyncing = false;
      notifyListeners();
      _flushPendingPushAfterSync();
    }
  }

  /// 从 WebDAV 拉取 (默认增量合流优先，forceFull=true 执行全量快照+增量重放)
  Future<SyncResult> pullFromWebDav({bool forceFull = false, bool? includeHikerIngest}) async {
    if (_isSyncing) return SyncResult(success: true, skipped: true, message: '同步正在执行中');
    _isSyncing = true;
    notifyListeners();

    try {
      var result = forceFull
          ? await WebDavSyncService.instance.pullBackup(_webDavConfig)
          : await WebDavSyncService.instance.pullDelta(_webDavConfig);
      final shouldIngestHiker = (includeHikerIngest ?? forceFull) && result.success && !result.cloudDeleted;
      if (shouldIngestHiker) {
        final hikerIngest = await WebDavSyncService.instance.ingestOriginalHikerFromWebDav(_webDavConfig);
        if (hikerIngest != null && hikerIngest.success) {
          result = SyncResult(
            success: true,
            message: '${result.message}；同时单向迁入旧版备份 (${hikerIngest.ruleCount} 条规则)',
            ruleCount: result.ruleCount + hikerIngest.ruleCount,
            historyCount: result.historyCount + hikerIngest.historyCount,
            favoriteCount: result.favoriteCount + hikerIngest.favoriteCount,
          );
        }
      }
      _syncState = await WebDavSyncState.load();
      _lastSyncResult = result;
      if (result.success && !result.cloudDeleted && !result.skipped && result.ruleCount > 0) {
        _notifyRulesChangedFromSync();
      }
      return result;
    } finally {
      _isSyncing = false;
      notifyListeners();
      _flushPendingPushAfterSync();
    }
  }

  /// 启动局域网接收服务 (专为 TV 或接收端准备)
  Future<String?> startLanReceiver({Function(SyncResult result)? onReceived}) async {
    return await LanSyncService.instance.startServer(
      onSyncReceived: (result) {
        _lastSyncResult = result;
        notifyListeners();
        if (onReceived != null) onReceived(result);
      },
    );
  }

  /// 停止局域网接收服务
  Future<void> stopLanReceiver() async {
    await LanSyncService.instance.stopServer();
    notifyListeners();
  }

  /// 发送给局域网目标设备 (如将手机/PC 数据推送到 TV)
  Future<SyncResult> sendToLanDevice(String targetIpWithPort) async {
    if (_isSyncing) return SyncResult(success: true, skipped: true, message: '同步正在执行中');
    _isSyncing = true;
    notifyListeners();

    try {
      final result = await LanSyncService.instance.sendToTarget(targetIpWithPort);
      _lastSyncResult = result;
      return result;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }
}
