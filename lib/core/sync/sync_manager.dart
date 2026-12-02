import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import '../market/rule_import_service.dart';
import 'sync_models.dart';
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
  bool _isSyncing = false;
  Timer? _pushDebounceTimer;
  bool _pendingUrgentPush = false;
  bool _pendingPushAfterSync = false;
  @visibleForTesting
  Duration asyncPushDebounce = const Duration(seconds: 3);
  @visibleForTesting
  Duration nonUrgentPushDebounce = const Duration(seconds: 30);

  SyncManager._init();

  WebDavConfig get webDavConfig => _webDavConfig;
  WebDavSyncState get syncState => _syncState;
  SyncResult? get lastSyncResult => _lastSyncResult;
  bool get isSyncing => _isSyncing;

  /// 初始化并加载配置（遵循用户自动拉取/Wi-Fi/频率策略，绝不在每次启动盲目全量下载）
  Future<void> init() async {
    AppDatabase.instance.onUserDataChanged = () => scheduleAsyncWebDavPush(urgent: false);
    AppDatabase.instance.onUrgentUserDataChanged = () => scheduleAsyncWebDavPush(urgent: true);
    final rawConfig = await AppDatabase.instance.getVar('sys_webdav_config');
    if (rawConfig != null && rawConfig.isNotEmpty) {
      try {
        final map = jsonDecode(rawConfig) as Map<String, dynamic>;
        _webDavConfig = WebDavConfig.fromMap(map);
      } catch (_) {}
    }
    _syncState = await WebDavSyncState.load();
    notifyListeners();

    if (CloudAuthService.instance.isLoggedIn) {
      unawaited(syncWebDavFromCloudAndPull(triggerDataSync: false).then((_) => maybeAutoPullOnStartup()));
    } else if (_webDavConfig.autoSyncOnStartup && _webDavConfig.url.isNotEmpty) {
      unawaited(maybeAutoPullOnStartup());
    }
  }

  /// 按 Wi-Fi 守卫、自启动开关与频率冷却决定是否在启动时增量拉取 WebDAV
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
    return await pullFromWebDav(forceFull: false, includeHikerIngest: state.lastSnapshotAt == 0);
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
    await AppDatabase.instance.runWithoutChangeNotification(
      () => AppDatabase.instance.putVar('sys_webdav_config', ''),
    );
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

  /// 数据变动后异步防抖增量推送（受 autoPushEnabled、wifiOnly、syncIntervalMinutes 严格守护）
  void scheduleAsyncWebDavPush({bool urgent = false}) {
    if (!_webDavConfig.autoPushEnabled || _webDavConfig.url.trim().isEmpty) {
      return;
    }
    if (urgent) _pendingUrgentPush = true;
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

  void _flushPendingPushAfterSync() {
    if (!_pendingPushAfterSync) return;
    final urgent = _pendingUrgentPush;
    _pendingPushAfterSync = false;
    scheduleAsyncWebDavPush(urgent: urgent);
  }

  Future<void> _executeScheduledPush() async {
    final isUrgent = _pendingUrgentPush;
    _pendingUrgentPush = false;
    if (_isSyncing || !_webDavConfig.autoPushEnabled || _webDavConfig.url.trim().isEmpty) {
      return;
    }
    final netCheck = await WebDavNetworkGuard.canAutoSync(_webDavConfig);
    if (!netCheck.allowed) {
      return;
    }
    final state = await WebDavSyncState.load();
    final hasUnpushedUrgent = AppDatabase.instance.lastUrgentMutationAt > state.lastAutoPushAt;
    if (!isUrgent && !hasUnpushedUrgent && _webDavConfig.syncIntervalMinutes > 0) {
      final elapsedMs = DateTime.now().millisecondsSinceEpoch - state.lastAutoPushAt;
      final intervalMs = _webDavConfig.syncIntervalMinutes * 60 * 1000;
      if (state.lastAutoPushAt > 0 && elapsedMs < intervalMs) {
        final remaining = Duration(milliseconds: (intervalMs - elapsedMs).clamp(1000, intervalMs));
        _pushDebounceTimer?.cancel();
        _pushDebounceTimer = Timer(remaining, () => unawaited(_executeScheduledPush()));
        return;
      }
    }
    await pushToWebDav(forceFull: false);
  }

  /// 推送至 WebDAV (默认仅推送轻量增量补丁，forceFull=true 执行全量快照推送)
  Future<SyncResult> pushToWebDav({bool forceFull = false, bool? compactSnapshot}) async {
    _isSyncing = true;
    notifyListeners();

    try {
      final result = forceFull
          ? await WebDavSyncService.instance.pushBackup(_webDavConfig)
          : await WebDavSyncService.instance.pushDelta(_webDavConfig, compactSnapshot: compactSnapshot);
      _syncState = await WebDavSyncState.load();
      _lastSyncResult = result;
      if (result.success && !result.cloudDeleted && !result.skipped && result.ruleCount > 0) {
        RuleImportService.changeNotifier.notifyRuleChanged();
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
            message: '${result.message}；同时单向迁入原海阔备份 (${hikerIngest.ruleCount} 条规则)',
            ruleCount: result.ruleCount + hikerIngest.ruleCount,
            historyCount: result.historyCount + hikerIngest.historyCount,
            favoriteCount: result.favoriteCount + hikerIngest.favoriteCount,
          );
        }
      }
      _syncState = await WebDavSyncState.load();
      _lastSyncResult = result;
      if (result.success && !result.cloudDeleted && !result.skipped && result.ruleCount > 0) {
        RuleImportService.changeNotifier.notifyRuleChanged();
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
