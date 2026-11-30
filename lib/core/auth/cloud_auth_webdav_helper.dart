import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import '../sync/sync_manager.dart';
import '../sync/sync_models.dart';

/// 云端 WebDAV 凭据双向同步辅助工具
class CloudAuthWebDavHelper {
  const CloudAuthWebDavHelper._();

  static Future<({bool pulled, String? status})> pull({
    required Future<Response<dynamic>?> Function(String method, String path, {dynamic data}) executeRequest,
    bool triggerDataSync = true,
    bool forceFull = false,
  }) async {
    const path = '/api/v1/media/sync/webdav';
    try {
      final response = await executeRequest('GET', path);
      if (response == null) {
        return (pulled: false, status: '云端会话已失效，请重新登录');
      }
      if (response.data is Map && (response.data['code'] == 200 || response.data['code'] == '200')) {
        final rawData = response.data['data'];
        if (rawData is Map && rawData.isNotEmpty) {
          final remoteMap = Map<String, dynamic>.from(rawData);
          final local = SyncManager.instance.webDavConfig;
          final mergedMap = <String, dynamic>{
            ...local.toMap(),
            ...remoteMap,
          };
          // 保留本机流量/频率防护策略，除非云端显式下发了对应策略字段
          if (!remoteMap.containsKey('wifiOnly')) mergedMap['wifiOnly'] = local.wifiOnly;
          if (!remoteMap.containsKey('autoPushEnabled')) mergedMap['autoPushEnabled'] = local.autoPushEnabled;
          if (!remoteMap.containsKey('syncIntervalMinutes')) mergedMap['syncIntervalMinutes'] = local.syncIntervalMinutes;
          if (!remoteMap.containsKey('snapshotIntervalHours')) mergedMap['snapshotIntervalHours'] = local.snapshotIntervalHours;
          if (!remoteMap.containsKey('autoSyncOnStartup') && local.url.isNotEmpty) {
            mergedMap['autoSyncOnStartup'] = local.autoSyncOnStartup;
          }
          final webDavConfig = WebDavConfig.fromMap(mergedMap);
          if (webDavConfig.url.isNotEmpty) {
            await SyncManager.instance.saveWebDavConfig(webDavConfig, syncToCloud: false);
            if (triggerDataSync && (forceFull || webDavConfig.autoSyncOnStartup)) {
              unawaited(SyncManager.instance.pullFromWebDav(forceFull: forceFull));
              return (pulled: true, status: forceFull ? '已同步云端 WebDAV 配置并拉取快照' : '已同步云端 WebDAV 配置并触发增量合流');
            }
            return (pulled: true, status: '已同步云端 WebDAV 配置（未触发自动下载）');
          }
        }
        return (pulled: false, status: '云端暂未保存 WebDAV 配置');
      }
      if (response.data is Map) {
        return (pulled: false, status: (response.data['message'] ?? '云端拉取 WebDAV 失败').toString());
      }
    } catch (e) {
      debugPrint('[CloudAuthWebDavHelper] 拉取云端 WebDAV 凭据遇到降级: $e');
      return (pulled: false, status: '拉取云端 WebDAV 配置失败');
    }
    return (pulled: false, status: null);
  }

  static Future<bool> push({
    required WebDavConfig config,
    required Future<Response<dynamic>?> Function(String method, String path, {dynamic data}) executeRequest,
  }) async {
    const path = '/api/v1/media/sync/webdav';
    try {
      final payload = Map<String, dynamic>.from(config.toMap());
      payload['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
      final response = await executeRequest('POST', path, data: payload);
      return response != null &&
          response.data is Map &&
          (response.data['code'] == 200 || response.data['code'] == '200');
    } catch (e) {
      debugPrint('[CloudAuthWebDavHelper] 上报 WebDAV 凭据到云端异常: $e');
      return false;
    }
  }
}
