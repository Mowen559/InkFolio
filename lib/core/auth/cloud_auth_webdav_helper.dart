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
          final webDavConfig = WebDavConfig.fromMap(Map<String, dynamic>.from(rawData));
          if (webDavConfig.url.isNotEmpty) {
            await SyncManager.instance.saveWebDavConfig(webDavConfig, syncToCloud: false);
            unawaited(SyncManager.instance.pullFromWebDav(forceFull: true));
            return (pulled: true, status: '已自动同步云端 WebDAV 配置并全量合流');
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
