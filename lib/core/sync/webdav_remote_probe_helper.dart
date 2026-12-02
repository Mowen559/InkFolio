import 'package:dio/dio.dart';
import 'sync_models.dart';
import 'webdav_restore_helper.dart';
import 'webdav_sync_state.dart';

class RemoteWebDavPresence {
  final bool dirExists;
  final int statusCode;
  final List<WebDavFileEntry> backupFiles;
  final List<({String fileName, int timestamp, String deviceId})> deltaEntries;

  const RemoteWebDavPresence({
    required this.dirExists,
    required this.statusCode,
    required this.backupFiles,
    required this.deltaEntries,
  });
}

/// WebDAV 远端目录探测、云端删除识别与增量清单解析助手
class WebDavRemoteProbeHelper {
  WebDavRemoteProbeHelper._();

  static final RegExp _deltaNamePattern =
      RegExp(r'delta_(.+)_(\d+)\.json', caseSensitive: false);

  /// 探测指定远端目录的快照文件与 `/deltas/` 增量文件存在性
  static Future<RemoteWebDavPresence> inspectDirectory(
    Dio dio,
    WebDavConfig config,
    String targetDir,
    String Function(String baseUrl, String remoteDir, [String? file]) resolveUrl,
  ) async {
    final dirUrl = resolveUrl(config.url, targetDir);
    final dirPropUrl = dirUrl.endsWith('/') ? dirUrl : '$dirUrl/';
    final dirRes = await dio.request(
      dirPropUrl,
      options: Options(method: 'PROPFIND', headers: {'Depth': '1'}),
    );
    final dirExists = dirRes.statusCode == 200 || dirRes.statusCode == 207;
    final backupFiles = dirExists
        ? WebDavRestoreHelper.parsePropfindXml(dirRes.data?.toString() ?? '', dirUrl)
        : const <WebDavFileEntry>[];

    final deltasDirUrl = resolveUrl(config.url, '$targetDir/deltas');
    final deltasPropUrl = deltasDirUrl.endsWith('/') ? deltasDirUrl : '$deltasDirUrl/';
    List<({String fileName, int timestamp, String deviceId})> deltaEntries = const [];
    try {
      final deltaRes = await dio.request(
        deltasPropUrl,
        options: Options(method: 'PROPFIND', headers: {'Depth': '1'}),
      );
      if (deltaRes.statusCode == 200 || deltaRes.statusCode == 207) {
        deltaEntries = parseDeltaEntries(deltaRes.data?.toString() ?? '');
      }
    } catch (_) {}

    return RemoteWebDavPresence(
      dirExists: dirExists,
      statusCode: dirRes.statusCode ?? 0,
      backupFiles: backupFiles,
      deltaEntries: deltaEntries,
    );
  }

  static List<({String fileName, int timestamp, String deviceId})> parseDeltaEntries(String xmlBody) {
    final entries = <({String fileName, int timestamp, String deviceId})>[];
    final seen = <String>{};
    for (final m in _deltaNamePattern.allMatches(xmlBody)) {
      final fileName = m.group(0)!;
      if (!seen.add(fileName)) continue;
      entries.add((
        fileName: fileName,
        timestamp: int.tryParse(m.group(2) ?? '0') ?? 0,
        deviceId: m.group(1) ?? '',
      ));
    }
    entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return entries;
  }

  /// 判定此前已同步过的远端目录/备份是否已被服务端删除
  static bool detectCloudDeleted({
    required WebDavSyncState state,
    required String normalizedTargetDir,
    required RemoteWebDavPresence presence,
  }) {
    if (!state.hasSyncedBefore || state.remoteDir != normalizedTargetDir) {
      return false;
    }
    // 认证异常等场景不误判为云端删除
    if (presence.statusCode == 401 || presence.statusCode == 403 || presence.statusCode == 0) {
      return false;
    }
    if (!presence.dirExists && presence.statusCode == 404) {
      return true;
    }
    if (state.hadSnapshotFile && presence.backupFiles.isEmpty && presence.deltaEntries.isEmpty) {
      return true;
    }
    if (state.hadSnapshotFile && presence.backupFiles.isEmpty) {
      return true;
    }
    if (state.hadDeltaFiles && presence.deltaEntries.isEmpty && presence.backupFiles.isEmpty) {
      return true;
    }
    return false;
  }

  static SyncResult buildCloudDeletedResult(String targetDir) => SyncResult(
        success: false,
        cloudDeleted: true,
        message: '检测到云端 WebDAV 目录【$targetDir】中的备份文件已被删除，本地数据已安全保留。请选择「重新上传本地快照」或「重置同步记录」。',
      );

  /// 按设备 ID、已应用集合与压缩边界筛选待合并增量（避免跨设备时钟偏差超过 5 分钟导致漏同步）
  static List<({String fileName, int timestamp, String deviceId})> selectPendingDeltaEntries({
    required List<({String fileName, int timestamp, String deviceId})> entries,
    required String myDeviceId,
    required Set<String> appliedDeltaIds,
    required int compactedUntilTs,
    int? sinceTimestamp,
  }) {
    return entries.where((e) {
      if (e.deviceId == myDeviceId) return false;
      if (sinceTimestamp != null) return e.timestamp > sinceTimestamp;
      if (appliedDeltaIds.contains(e.fileName)) return false;
      if (compactedUntilTs > 0 && e.timestamp < (compactedUntilTs - 60000)) {
        return false;
      }
      return true;
    }).toList();
  }

  /// 全量压缩后清理已合流的过期 delta 文件与超限历史备份（best-effort，不阻塞主同步）
  static Future<void> pruneSupersededArtifacts(
    Dio dio,
    WebDavConfig config,
    int compactedUntilTs,
    String Function(String baseUrl, String remoteDir, [String? file]) resolveUrl, {
    int keepHistoryBackups = 5,
  }) async {
    try {
      final presence = await inspectDirectory(dio, config, config.remoteDir, resolveUrl);
      final cutoff = compactedUntilTs - 60000;
      for (final d in presence.deltaEntries) {
        if (cutoff > 0 && d.timestamp < cutoff) {
          final url = resolveUrl(config.url, '${config.remoteDir}/deltas', d.fileName);
          try {
            await dio.delete(url);
          } catch (_) {}
        }
      }
      final historyBackups = presence.backupFiles
          .where((f) => f.fileName.startsWith('deepcloud_backup_'))
          .toList()
        ..sort((a, b) => b.lastModified.millisecondsSinceEpoch
            .compareTo(a.lastModified.millisecondsSinceEpoch));
      for (final stale in historyBackups.skip(keepHistoryBackups)) {
        final url = resolveUrl(config.url, config.remoteDir, stale.fileName);
        try {
          await dio.delete(url);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 递归探测并确保远端目录存在 (先 PROPFIND 探测，不存在时才执行 MKCOL)
  static Future<void> ensureRemoteDir(
    Dio dio,
    WebDavConfig config,
    String Function(String baseUrl, String remoteDir, [String? file]) resolveUrl,
  ) async {
    final dirUrl = resolveUrl(config.url, config.remoteDir);
    final rootUrl = config.url.trim().replaceAll(RegExp(r'/+$'), '');
    if (dirUrl.replaceAll(RegExp(r'/+$'), '') == rootUrl) return;
    final testDirUrl = dirUrl.endsWith('/') ? dirUrl : '$dirUrl/';
    final checkRes = await dio.request(testDirUrl, options: Options(method: 'PROPFIND', headers: {'Depth': '0'}));
    if (checkRes.statusCode == 200 || checkRes.statusCode == 207) return;
    final mkRes = await dio.request(testDirUrl, options: Options(method: 'MKCOL'));
    if (mkRes.statusCode == 201 || mkRes.statusCode == 405) return;
    if (mkRes.statusCode == 403) {
      throw Exception('远端目录【${config.remoteDir}】不存在，且 WebDAV 服务端（如坚果云）禁止通过客户端自动创建根目录。请先在坚果云/网盘网页端手动创建该文件夹后再同步！');
    }
    if (mkRes.statusCode == 409) {
      final cleanDir = config.remoteDir.replaceAll(RegExp(r'^/+|/+$'), '');
      var currentSub = '';
      for (final seg in cleanDir.split('/').where((s) => s.isNotEmpty)) {
        currentSub += '/$seg';
        final currentUrl = resolveUrl(config.url, currentSub);
        final testUrl = currentUrl.endsWith('/') ? currentUrl : '$currentUrl/';
        final check = await dio.request(testUrl, options: Options(method: 'PROPFIND', headers: {'Depth': '0'}));
        if (check.statusCode == 200 || check.statusCode == 207) continue;
        final mk = await dio.request(testUrl, options: Options(method: 'MKCOL'));
        if (mk.statusCode == 403) {
          throw Exception('创建目录【$currentSub】被服务端拒绝 (HTTP 403)。如使用坚果云，请先在坚果云网页端手动创建顶层文件夹！');
        }
      }
    }
  }
}
