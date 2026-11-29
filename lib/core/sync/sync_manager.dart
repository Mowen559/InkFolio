import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import 'sync_models.dart';
import 'webdav_sync_service.dart';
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
  SyncResult? _lastSyncResult;
  bool _isSyncing = false;
  Timer? _pushDebounceTimer;
  @visibleForTesting
  Duration asyncPushDebounce = const Duration(seconds: 3);

  SyncManager._init();

  WebDavConfig get webDavConfig => _webDavConfig;
  SyncResult? get lastSyncResult => _lastSyncResult;
  bool get isSyncing => _isSyncing;

  /// 初始化并加载配置
  Future<void> init() async {
    AppDatabase.instance.onUserDataChanged = scheduleAsyncWebDavPush;
    final rawConfig = await AppDatabase.instance.getVar('sys_webdav_config');
    if (rawConfig != null && rawConfig.isNotEmpty) {
      try {
        final map = jsonDecode(rawConfig) as Map<String, dynamic>;
        _webDavConfig = WebDavConfig.fromMap(map);
      } catch (_) {}
    }

    if (CloudAuthService.instance.isLoggedIn) {
      // 已登录云端：静默拉取云端托管的 WebDAV 配置并自动同步历史
      unawaited(syncWebDavFromCloudAndPull());
    } else if (_webDavConfig.autoSyncOnStartup && _webDavConfig.url.isNotEmpty) {
      // 未登录云端但开启了本地启动自动同步
      unawaited(pullFromWebDav());
    }
  }

  /// 保存 WebDAV 配置（已登录且 syncToCloud=true 时同步加密托管至云端，不触发盲目并发上传）
  Future<void> saveWebDavConfig(WebDavConfig config, {bool syncToCloud = true}) async {
    _webDavConfig = config;
    await AppDatabase.instance.putVar('sys_webdav_config', jsonEncode(config.toMap()));
    notifyListeners();

    final auth = CloudAuthService.instance;
    if (syncToCloud && auth.isLoggedIn && auth.token != null && config.url.isNotEmpty) {
      unawaited(_pushWebDavConfigToCloud(config));
    }
  }

  /// 清除本机 WebDAV 凭据与同步游标（退出云端登录时调用，不删本地规则与历史）
  Future<void> clearLocalWebDavConfig() async {
    _pushDebounceTimer?.cancel();
    _pushDebounceTimer = null;
    _isSyncing = false;
    _webDavConfig = const WebDavConfig();
    _lastSyncResult = null;
    await AppDatabase.instance.putVar('sys_webdav_config', '');
    await AppDatabase.instance.putVar('sys_last_sync_timestamp', '');
    notifyListeners();
  }

  Future<void> _pushWebDavConfigToCloud(WebDavConfig config) async {
    await CloudAuthService.instance.pushWebDavConfigToCloud(config);
  }

  /// 登录后自动从云端拉取 WebDAV 配置，并自动登录 WebDAV 同步其它端的历史记录
  Future<bool> syncWebDavFromCloudAndPull() async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn || auth.token == null) return false;

    final pulled = await auth.pullWebDavConfigFromCloud();
    if (pulled) return true;

    // 若云端暂无配置但本地已有（例如老设备刚登录），补推一次到云端并同步
    if (_webDavConfig.url.isNotEmpty) {
      unawaited(auth.pushWebDavConfigToCloud(_webDavConfig));
      if (_webDavConfig.autoSyncOnStartup) {
        await pullFromWebDav();
      }
    }
    return false;
  }

  /// 历史/收藏/规则变动后异步防抖同步到 WebDAV（只要配置了 WebDAV 地址即触发，不再强绑云端登录）
  void scheduleAsyncWebDavPush() {
    if (_isSyncing || _webDavConfig.url.trim().isEmpty) {
      return;
    }
    _pushDebounceTimer?.cancel();
    _pushDebounceTimer = Timer(asyncPushDebounce, () {
      if (!_isSyncing && _webDavConfig.url.trim().isNotEmpty) {
        unawaited(pushToWebDav());
      }
    });
  }

  /// 推送至 WebDAV (默认增量补丁优先，forceFull=true 执行全量快照推送)
  Future<SyncResult> pushToWebDav({bool forceFull = false}) async {
    _isSyncing = true;
    notifyListeners();

    final result = forceFull
        ? await WebDavSyncService.instance.pushBackup(_webDavConfig)
        : await WebDavSyncService.instance.pushDelta(_webDavConfig);
    _lastSyncResult = result;
    _isSyncing = false;
    notifyListeners();
    return result;
  }

  /// 从 WebDAV 拉取 (默认增量合流优先，forceFull=true 执行全量快照拉取后追加增量删除补丁，并探测原海阔 /hiker/ 备份单向迁入)
  Future<SyncResult> pullFromWebDav({bool forceFull = false}) async {
    _isSyncing = true;
    notifyListeners();

    final prevTs = int.tryParse(await AppDatabase.instance.getVar('sys_last_sync_timestamp') ?? '0') ?? 0;
    var result = forceFull
        ? await WebDavSyncService.instance.pullBackup(_webDavConfig)
        : await WebDavSyncService.instance.pullDelta(_webDavConfig);
    if (forceFull && result.success && prevTs > 0) {
      await WebDavSyncService.instance.pullDelta(_webDavConfig, sinceTimestamp: prevTs, skipSnapshotFallback: true);
    }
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
    _lastSyncResult = result;
    _isSyncing = false;
    notifyListeners();
    return result;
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

    final result = await LanSyncService.instance.sendToTarget(targetIpWithPort);
    _lastSyncResult = result;
    _isSyncing = false;
    notifyListeners();
    return result;
  }
}
