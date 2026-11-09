import 'dart:convert';
import 'package:dio/dio.dart';
import '../network/http_client.dart';
import '../database/app_database.dart';
import 'sync_models.dart';

/// 跨端 WebDAV 同步中枢 (对齐 PC 端 HikerWebDavSyncManager)
class WebDavSyncService {
  static final WebDavSyncService instance = WebDavSyncService._init();

  WebDavSyncService._init();

  String _getAuthHeader(String user, String pass) {
    final credentials = '$user:$pass';
    return 'Basic ${base64Encode(utf8.encode(credentials))}';
  }

  String _formatUrl(String baseUrl, String remoteDir, String file) {
    var base = baseUrl.trim();
    if (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    var dir = remoteDir.trim();
    if (!dir.startsWith('/')) dir = '/$dir';
    if (dir.endsWith('/')) dir = dir.substring(0, dir.length - 1);

    return '$base$dir/$file';
  }

  /// 测试 WebDAV 连接
  Future<bool> testConnection(WebDavConfig config) async {
    if (config.url.isEmpty) return false;

    try {
      final dio = AppHttpClient.instance.dio;
      final response = await dio.request(
        config.url,
        options: Options(
          method: 'PROPFIND',
          headers: {
            'Authorization': _getAuthHeader(config.username, config.password),
            'Depth': '0',
          },
          sendTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
        ),
      );

      return response.statusCode == 200 || response.statusCode == 207;
    } catch (_) {
      // 部分 WebDAV 服务器在根目录不支持 PROPFIND 时尝试 GET
      try {
        final dio = AppHttpClient.instance.dio;
        final res = await dio.get(
          config.url,
          options: Options(
            headers: {
              'Authorization': _getAuthHeader(config.username, config.password),
            },
          ),
        );
        return res.statusCode == 200;
      } catch (_) {
        return false;
      }
    }
  }

  /// 确保远端同步目录存在 (MKCOL)
  Future<void> _ensureRemoteDir(WebDavConfig config) async {
    try {
      final dio = AppHttpClient.instance.dio;
      var base = config.url.trim();
      if (base.endsWith('/')) base = base.substring(0, base.length - 1);
      var dir = config.remoteDir.trim();
      if (!dir.startsWith('/')) dir = '/$dir';

      await dio.request(
        '$base$dir',
        options: Options(
          method: 'MKCOL',
          headers: {
            'Authorization': _getAuthHeader(config.username, config.password),
          },
        ),
      );
    } catch (_) {
      // 目录已存在时通常返回 405 Method Not Allowed，忽略即可
    }
  }

  /// 上传全量快照至 WebDAV
  Future<SyncResult> pushBackup(WebDavConfig config) async {
    try {
      await _ensureRemoteDir(config);

      final snapshot = await AppDatabase.instance.exportSnapshot();
      final jsonString = jsonEncode(snapshot);
      final targetUrl = _formatUrl(config.url, config.remoteDir, 'deepcloud_sync_latest.json');

      final dio = AppHttpClient.instance.dio;
      final response = await dio.put(
        targetUrl,
        data: jsonString,
        options: Options(
          headers: {
            'Authorization': _getAuthHeader(config.username, config.password),
            'Content-Type': 'application/json; charset=utf-8',
          },
        ),
      );

      final success = response.statusCode == 200 ||
          response.statusCode == 201 ||
          response.statusCode == 204;

      if (success) {
        return SyncResult(
          success: true,
          message: '快照已成功推送到 WebDAV 云端',
          ruleCount: (snapshot['rules'] as List?)?.length ?? 0,
          historyCount: (snapshot['history'] as List?)?.length ?? 0,
          favoriteCount: (snapshot['favorites'] as List?)?.length ?? 0,
        );
      } else {
        return SyncResult(
          success: false,
          message: 'WebDAV 响应状态异常: ${response.statusCode}',
        );
      }
    } catch (e) {
      return SyncResult(
        success: false,
        message: '上传备份失败: $e',
      );
    }
  }

  /// 从 WebDAV 拉取最新快照并合流至本地数据库
  Future<SyncResult> pullBackup(WebDavConfig config) async {
    try {
      final targetUrl = _formatUrl(config.url, config.remoteDir, 'deepcloud_sync_latest.json');
      final dio = AppHttpClient.instance.dio;

      final response = await dio.get<String>(
        targetUrl,
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'Authorization': _getAuthHeader(config.username, config.password),
          },
        ),
      );

      if (response.data == null || response.data!.isEmpty) {
        return SyncResult(success: false, message: '远端同步快照为空');
      }

      final dynamic decoded = jsonDecode(response.data!);
      if (decoded is! Map<String, dynamic>) {
        return SyncResult(success: false, message: '快照数据格式不合法');
      }

      await AppDatabase.instance.importSnapshot(decoded);

      return SyncResult(
        success: true,
        message: '已成功从 WebDAV 同步合流',
        ruleCount: (decoded['rules'] as List?)?.length ?? 0,
        historyCount: (decoded['history'] as List?)?.length ?? 0,
        favoriteCount: (decoded['favorites'] as List?)?.length ?? 0,
      );
    } catch (e) {
      return SyncResult(
        success: false,
        message: '拉取备份失败: $e',
      );
    }
  }
}
