import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../../presentation/pages/reader/comic_image_decryptor.dart';
import '../database/app_database.dart';
import 'download_content_executor.dart';
import 'download_hls_executor.dart';
import 'download_live_stream_state.dart';
import 'download_media_classifier.dart';

/// 离线任务统一流水线分发与目录占用审计执行器
class DownloadTaskRunner {
  DownloadTaskRunner._();

  static Future<void> runTask({
    required Map<String, dynamic> task,
    required Directory taskDir,
    required Dio dio,
    required CancelToken cancelToken,
    required void Function(LiveHlsSession session) onHlsSession,
    required void Function(LiveDirectSession session) onDirectSession,
    required Future<void> Function(double progress, int bytes) onProgress,
    required Future<void> Function(String localPath, int bytes) onCompleted,
    required Future<void> Function(Object error) onFailed,
  }) async {
    final id = task['id'] as String;
    final rawUrl = task['video_url']?.toString() ?? '';
    final ruleTitle = task['rule_title']?.toString() ?? '';
    if (!await taskDir.exists()) await taskDir.create(recursive: true);

    try {
      final storedHeaders = <String, String>{};
      final rawH = task['headers_json']?.toString() ?? '';
      if (rawH.isNotEmpty) {
        try {
          (jsonDecode(rawH) as Map).forEach((k, v) => storedHeaders['$k'] = '$v');
        } catch (_) {}
      }

      var mediaType = DownloadMediaClassifier.infer(
        explicitType: task['media_type']?.toString(),
        ruleTitle: ruleTitle,
        url: rawUrl,
      );

      final metaRaw = task['meta_json']?.toString() ?? '';
      if (metaRaw.isNotEmpty) {
        try {
          final meta = jsonDecode(metaRaw);
          if (meta is Map && meta['kind'] == 'image_album') {
            final urls = (meta['images'] as List).map((e) => e.toString()).toList();
            final res = await DownloadContentExecutor.executeImageAlbum(
              imageUrls: urls,
              headers: storedHeaders,
              ruleTitle: ruleTitle,
              taskDir: taskDir,
              dio: dio,
              cancelToken: cancelToken,
              onProgress: onProgress,
            );
            if (!cancelToken.isCancelled) await onCompleted(res.localPath, res.totalBytes);
            return;
          }
        } catch (_) {}
      }

      if (ComicImageDecryptor.splitImageAndJs(rawUrl) != null) {
        final res = await DownloadContentExecutor.executeImageAlbum(
          imageUrls: [rawUrl],
          headers: storedHeaders,
          ruleTitle: ruleTitle,
          taskDir: taskDir,
          dio: dio,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        if (!cancelToken.isCancelled) await onCompleted(res.localPath, res.totalBytes);
        return;
      }

      final resolved = await DownloadMediaClassifier.resolveDynamicUrl(
        rawUrl,
        mediaType: mediaType,
        ruleTitle: ruleTitle,
        extraHeaders: storedHeaders,
      );
      if (resolved.url.isEmpty) throw Exception('无法解析出有效的资源下载地址');

      final lowerUrl = resolved.url.toLowerCase();
      if (lowerUrl.contains('.m3u8') || lowerUrl.contains('/hls/')) {
        final hlsRes = await DownloadHlsExecutor.execute(
          id: id,
          targetStreamUrl: resolved.url,
          prefetchedContent: null,
          headers: resolved.headers,
          taskDir: taskDir,
          dio: dio,
          cancelToken: cancelToken,
          onSessionReady: onHlsSession,
          onProgress: onProgress,
        );
        if (!cancelToken.isCancelled) await onCompleted(hlsRes.localM3u8Path, hlsRes.totalBytes);
        return;
      }

      final directRes = await DownloadContentExecutor.executeDirectStream(
        id: id,
        url: resolved.url,
        headers: resolved.headers,
        mediaType: mediaType,
        taskDir: taskDir,
        cancelToken: cancelToken,
        onDirectSession: onDirectSession,
        onProgress: onProgress,
      );
      if (cancelToken.isCancelled) return;

      if (directRes.isHlsRedirect) {
        final hlsRes = await DownloadHlsExecutor.execute(
          id: id,
          targetStreamUrl: directRes.effectiveUrl,
          prefetchedContent: directRes.prefetchedM3u8,
          headers: resolved.headers,
          taskDir: taskDir,
          dio: dio,
          cancelToken: cancelToken,
          onSessionReady: onHlsSession,
          onProgress: onProgress,
        );
        if (!cancelToken.isCancelled) await onCompleted(hlsRes.localM3u8Path, hlsRes.totalBytes);
        return;
      }

      mediaType = DownloadMediaClassifier.infer(
        explicitType: task['media_type']?.toString(),
        ruleTitle: ruleTitle,
        url: resolved.url,
        contentType: directRes.contentType,
      );
      await AppDatabase.instance.updateDownloadMetadata(id, mediaType: mediaType.key);
      if (directRes.localPath != null) {
        await onCompleted(directRes.localPath!, directRes.totalBytes);
      }
    } catch (e) {
      await onFailed(e);
    }
  }

  /// 按媒体类型统计当前离线下载目录大小与数量
  static Future<Map<DownloadMediaType, ({int count, int bytes})>> measureStorageStatsByType({
    required String baseDir,
    required int Function(String id, int dbBytes) resolveBytes,
  }) async {
    final map = <DownloadMediaType, ({int count, int bytes})>{
      for (final t in DownloadMediaType.values) t: (count: 0, bytes: 0),
    };
    final rows = await AppDatabase.instance.getAllDownloads();
    for (final r in rows) {
      final id = r['id']?.toString() ?? '';
      final type = DownloadMediaClassifier.infer(
        explicitType: r['media_type']?.toString(),
        ruleTitle: r['rule_title']?.toString(),
        url: r['video_url']?.toString() ?? '',
      );
      int bytes = resolveBytes(id, (r['total_bytes'] as num?)?.toInt() ?? 0);
      if (bytes <= 0 && id.isNotEmpty) {
        bytes = await _measureDir(Directory(p.join(baseDir, id)));
      }
      final cur = map[type]!;
      map[type] = (count: cur.count + 1, bytes: cur.bytes + bytes);
    }
    return map;
  }

  static Future<int> _measureDir(Directory dir) async {
    if (!await dir.exists()) return 0;
    int total = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) total += await entity.length().catchError((_) => 0);
      }
    } catch (_) {}
    return total;
  }
}
