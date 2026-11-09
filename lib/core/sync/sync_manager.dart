import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'sync_models.dart';
import 'webdav_sync_service.dart';
import 'lan_sync_service.dart';

/// 全端数据同步与备份调度统一中枢 (SyncManager)
class SyncManager extends ChangeNotifier {
  static final SyncManager instance = SyncManager._init();

  WebDavConfig _webDavConfig = const WebDavConfig();
  SyncResult? _lastSyncResult;
  bool _isSyncing = false;

  SyncManager._init();

  WebDavConfig get webDavConfig => _webDavConfig;
  SyncResult? get lastSyncResult => _lastSyncResult;
  bool get isSyncing => _isSyncing;

  /// 初始化并加载配置
  Future<void> init() async {
    final rawConfig = await AppDatabase.instance.getVar('sys_webdav_config');
    if (rawConfig != null && rawConfig.isNotEmpty) {
      try {
        final map = jsonDecode(rawConfig) as Map<String, dynamic>;
        _webDavConfig = WebDavConfig.fromMap(map);
      } catch (_) {}
    }

    // 若配置了启动自动从 WebDAV 静默同步
    if (_webDavConfig.autoSyncOnStartup && _webDavConfig.url.isNotEmpty) {
      pullFromWebDav();
    }
  }

  /// 保存 WebDAV 配置
  Future<void> saveWebDavConfig(WebDavConfig config) async {
    _webDavConfig = config;
    await AppDatabase.instance.putVar('sys_webdav_config', jsonEncode(config.toMap()));
    notifyListeners();
  }

  /// 推送至 WebDAV
  Future<SyncResult> pushToWebDav() async {
    _isSyncing = true;
    notifyListeners();

    final result = await WebDavSyncService.instance.pushBackup(_webDavConfig);
    _lastSyncResult = result;
    _isSyncing = false;
    notifyListeners();
    return result;
  }

  /// 从 WebDAV 拉取
  Future<SyncResult> pullFromWebDav() async {
    _isSyncing = true;
    notifyListeners();

    final result = await WebDavSyncService.instance.pullBackup(_webDavConfig);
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
