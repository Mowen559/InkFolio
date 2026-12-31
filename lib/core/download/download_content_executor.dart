import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../network/tls_trust_policy.dart';
import '../../domain/models/rule.dart';
import '../../presentation/pages/reader/comic_image_decryptor.dart';
import '../../presentation/pages/reader/comic_image_view.dart';
import '../database/app_database.dart';
import 'download_curl_fallback.dart';
import 'download_live_stream_state.dart';
import 'download_media_classifier.dart';

/// 通用直链二进制流（视频 MP4 / 音频 / 小说文本 / 图片）以及多章节小说、图集打包执行器
class DownloadContentExecutor {
  DownloadContentExecutor._();

  /// 解析 HTTP 416 `Content-Range: bytes */<total>` 中的远端总字节数
  static int? parseTotalBytesFrom416ContentRange(String? rawHeader) {
    final clean = (rawHeader ?? '').trim();
    final match = RegExp(r'bytes\s+\*/(\d+)', caseSensitive: false).firstMatch(clean);
    if (match == null) return null;
    final parsed = int.tryParse(match.group(1)!);
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  /// 下载直链二进制文件，支持断点续传、HTTP 416 完整性校验、断线自动退避续传、HLS 嗅探与边下边播
  static Future<({
    bool isHlsRedirect,
    String effectiveUrl,
    String? prefetchedM3u8,
    String? contentType,
    String? localPath,
    int totalBytes,
  })> executeDirectStream({
    required String id,
    required String url,
    required Map<String, String> headers,
    required DownloadMediaType mediaType,
    required Directory taskDir,
    required CancelToken cancelToken,
    required void Function(LiveDirectSession session) onDirectSession,
    required Future<void> Function(double progress, int receivedBytes) onProgress,
    int maxTransientRetries = 3,
    Duration retryBaseDelay = const Duration(milliseconds: 800),
  }) async {
    Object? lastError;
    for (int attempt = 0; attempt <= maxTransientRetries; attempt++) {
      if (cancelToken.isCancelled) {
        return (isHlsRedirect: false, effectiveUrl: url, prefetchedM3u8: null, contentType: null, localPath: null, totalBytes: 0);
      }
      try {
        return await _executeDirectStreamOnce(
          id: id,
          url: url,
          headers: headers,
          mediaType: mediaType,
          taskDir: taskDir,
          cancelToken: cancelToken,
          onDirectSession: onDirectSession,
          onProgress: onProgress,
        );
      } catch (e) {
        if (cancelToken.isCancelled || attempt >= maxTransientRetries || !_isRetryableStreamError(e)) {
          rethrow;
        }
        lastError = e;
        final delay = Duration(milliseconds: retryBaseDelay.inMilliseconds * (1 << attempt));
        await Future.delayed(delay);
      }
    }
    throw lastError ?? Exception('直链流下载失败');
  }

  static bool _isRetryableStreamError(Object error) {
    if (error is SocketException || error is TimeoutException) return true;
    if (error is HttpException) {
      final msg = error.message.toLowerCase();
      return msg.contains('connection') || msg.contains('reset') || msg.contains('closed') || msg.contains('416_stale_part');
    }
    final text = error.toString().toLowerCase();
    return text.contains('connection reset') || text.contains('connection closed') || text.contains('broken pipe') || text.contains('timed out');
  }

  static Future<({
    bool isHlsRedirect,
    String effectiveUrl,
    String? prefetchedM3u8,
    String? contentType,
    String? localPath,
    int totalBytes,
  })> _executeDirectStreamOnce({
    required String id,
    required String url,
    required Map<String, String> headers,
    required DownloadMediaType mediaType,
    required Directory taskDir,
    required CancelToken cancelToken,
    required void Function(LiveDirectSession session) onDirectSession,
    required Future<void> Function(double progress, int receivedBytes) onProgress,
  }) async {
    final partPath = p.join(taskDir.path, 'media.part');
    final partFile = File(partPath);
    int existingBytes = await partFile.exists() ? await partFile.length() : 0;

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..badCertificateCallback = (_, String host, __) =>
          TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true);

    IOSink? sink;
    try {
      final uri = Uri.parse(url);
      final req = await client.getUrl(uri);
      headers.forEach((k, v) => req.headers.set(k, v));
      if (existingBytes > 0) {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
      }

      final res = await req.close();
      if (cancelToken.isCancelled) {
        return (isHlsRedirect: false, effectiveUrl: url, prefetchedM3u8: null, contentType: null, localPath: null, totalBytes: existingBytes);
      }

      if (res.statusCode == HttpStatus.requestedRangeNotSatisfiable && existingBytes > 0) {
        final remoteTotal = parseTotalBytesFrom416ContentRange(
          res.headers.value(HttpHeaders.contentRangeHeader),
        );
        if (remoteTotal != null && remoteTotal == existingBytes) {
          final finalExt = DownloadMediaClassifier.pickExtension(
            url: url,
            mediaType: mediaType,
            contentType: res.headers.contentType?.toString(),
          );
          final finalPath = p.join(taskDir.path, 'media$finalExt');
          if (await File(finalPath).exists()) await File(finalPath).delete();
          await partFile.rename(finalPath);
          return (
            isHlsRedirect: false,
            effectiveUrl: url,
            prefetchedM3u8: null,
            contentType: res.headers.contentType?.toString(),
            localPath: finalPath,
            totalBytes: existingBytes,
          );
        }
        // 本地 .part 字节数与远端总大小不一致（或服务端未返回 Content-Range）：严禁盲判完成，删脏文件从 0 重下
        if (await partFile.exists()) await partFile.delete();
        throw HttpException('HTTP 416_stale_part (local=$existingBytes, remote=$remoteTotal)', uri: uri);
      }

      final useCurlFallback = (res.statusCode == 403 ||
              res.statusCode == 406 ||
              res.statusCode == 418 ||
              res.statusCode == 503) &&
          (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
      if (!useCurlFallback && (res.statusCode < 200 || res.statusCode >= 400)) {
        throw HttpException('HTTP ${res.statusCode}', uri: uri);
      }

      final contentType = useCurlFallback ? '' : (res.headers.contentType?.toString() ?? '');
      final isPartial = !useCurlFallback && res.statusCode == HttpStatus.partialContent;
      if (!isPartial && existingBytes > 0) {
        existingBytes = 0;
        if (await partFile.exists()) await partFile.delete();
      }

      final contentLen = (!useCurlFallback && res.contentLength > 0) ? res.contentLength : 0;
      final totalExpected = contentLen > 0 ? existingBytes + contentLen : 0;
      final ext = DownloadMediaClassifier.pickExtension(
        url: url,
        mediaType: mediaType,
        contentType: contentType,
      );
      final finalPath = p.join(taskDir.path, 'media$ext');

      final session = LiveDirectSession(
        taskId: id,
        partFilePath: partPath,
        finalFilePath: finalPath,
        sourceUrl: url,
        headers: headers,
        mimeType: _mimeForExtension(ext),
        flushedBytes: existingBytes,
        totalBytes: totalExpected,
      );
      onDirectSession(session);

      final headBuffer = <int>[];
      int received = existingBytes;
      int lastReportedBytes = existingBytes;
      int lastFlushedBytes = existingBytes;
      DateTime lastFlushAt = DateTime.now();
      DateTime lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
      bool checkedMagic = isPartial;
      final activeSink = partFile.openWrite(mode: isPartial ? FileMode.append : FileMode.write);
      sink = activeSink;
      final Stream<List<int>> chunkStream = useCurlFallback
          ? await DownloadCurlFallback.openCurlStream(url, headers: headers, cancelToken: cancelToken)
          : res;

      await for (final chunk in chunkStream) {
        if (cancelToken.isCancelled) break;
        if (!checkedMagic && headBuffer.length < 512) {
          headBuffer.addAll(chunk);
          if (headBuffer.length >= 64) {
            checkedMagic = true;
            final probe = utf8.decode(headBuffer, allowMalformed: true);
            if (probe.trimLeft().startsWith('#EXTM3U') && probe.contains('#EXT')) {
              await activeSink.close();
              sink = null;
              session.isStopped = true;
              if (await partFile.exists()) await partFile.delete();
              final fullM3u8 = StringBuffer(probe);
              await for (final rest in chunkStream) {
                fullM3u8.write(utf8.decode(rest, allowMalformed: true));
              }
              return (
                isHlsRedirect: true,
                effectiveUrl: url,
                prefetchedM3u8: fullM3u8.toString(),
                contentType: contentType,
                localPath: null,
                totalBytes: 0,
              );
            }
          }
        }
        activeSink.add(chunk);
        received += chunk.length;

        final now = DateTime.now();
        final flushThreshold = session.hasActiveViewer ? 512 * 1024 : 4 * 1024 * 1024;
        final shouldFlush = session.flushedBytes == 0 ||
            (received - lastFlushedBytes >= flushThreshold) ||
            (session.hasActiveViewer && now.difference(lastFlushAt).inMilliseconds >= 500);
        if (shouldFlush) {
          lastFlushedBytes = received;
          lastFlushAt = now;
          await activeSink.flush();
          session.flushedBytes = received;
        }
        final shouldReport = (received - lastReportedBytes >= 512 * 1024) ||
            now.difference(lastProgressAt).inMilliseconds >= 300 ||
            session.flushedBytes == received;
        if (shouldReport) {
          lastReportedBytes = received;
          lastProgressAt = now;
          final progress = totalExpected > 0 ? (received / totalExpected).clamp(0.0, 0.99) : 0.15;
          unawaited(onProgress(progress, received).catchError((_) {}));
        }
      }

      if (cancelToken.isCancelled) {
        await activeSink.flush();
        await activeSink.close();
        sink = null;
        session.flushedBytes = received;
        session.isStopped = true;
        return (isHlsRedirect: false, effectiveUrl: url, prefetchedM3u8: null, contentType: contentType, localPath: null, totalBytes: received);
      }

      if (!checkedMagic && headBuffer.isNotEmpty) {
        final probe = utf8.decode(headBuffer, allowMalformed: true);
        if (probe.trimLeft().startsWith('#EXTM3U')) {
          await activeSink.close();
          sink = null;
          session.isStopped = true;
          if (await partFile.exists()) await partFile.delete();
          return (
            isHlsRedirect: true,
            effectiveUrl: url,
            prefetchedM3u8: probe,
            contentType: contentType,
            localPath: null,
            totalBytes: 0,
          );
        }
      }

      await activeSink.flush();
      await activeSink.close();
      sink = null;
      if (await File(finalPath).exists()) await File(finalPath).delete();
      await partFile.rename(finalPath);
      session.flushedBytes = received;
      session.totalBytes = received;
      session.isCompleted = true;

      return (
        isHlsRedirect: false,
        effectiveUrl: url,
        prefetchedM3u8: null,
        contentType: contentType,
        localPath: finalPath,
        totalBytes: received,
      );
    } finally {
      await sink?.close();
      client.close(force: true);
    }
  }

  static String _mimeForExtension(String ext) => switch (ext.toLowerCase()) {
        '.mkv' => 'video/x-matroska',
        '.webm' => 'video/webm',
        '.flv' => 'video/x-flv',
        '.ts' => 'video/mp2t',
        '.mov' => 'video/quicktime',
        '.avi' => 'video/x-msvideo',
        _ => 'video/mp4',
      };

  /// 下载多图集/漫画章节图片打包（写入有序图片文件 + `manifest.json`，自动执行 `@js=`/`@image=` 解密）
  static Future<({String localPath, int totalBytes})> executeImageAlbum({
    required List<String> imageUrls,
    required Map<String, String> headers,
    String? ruleTitle,
    required Directory taskDir,
    required Dio dio,
    required CancelToken cancelToken,
    required Future<void> Function(double progress, int totalBytes) onProgress,
  }) async {
    if (imageUrls.isEmpty) throw Exception('图集链接列表为空');
    final List<String> savedNames = [];
    int totalBytes = 0;
    HikerRule? rule;
    if (ruleTitle != null && ruleTitle.trim().isNotEmpty && AppDatabase.isInitialized) {
      try {
        rule = await AppDatabase.instance.getRuleByTitle(ruleTitle.trim());
      } catch (_) {}
    }

    for (int i = 0; i < imageUrls.length; i++) {
      if (cancelToken.isCancelled) break;
      final rawUrl = imageUrls[i].trim();
      final jsSpec = ComicImageDecryptor.splitImageAndJs(rawUrl);
      final urlForExt = jsSpec?.sourceUrl ?? rawUrl;
      final unpacked = DownloadMediaClassifier.unpackUrlAndHeaders(urlForExt, extraHeaders: headers);
      final ext = DownloadMediaClassifier.pickExtension(
        url: unpacked.url,
        mediaType: DownloadMediaType.image,
      );
      final name = 'img_${i.toString().padLeft(4, '0')}$ext';
      final file = File(p.join(taskDir.path, name));
      if (!await file.exists() || await file.length() == 0) {
        if (jsSpec != null) {
          final plainBytes = await ComicImageView.fetchAndDecryptBytes(
            rawImageUrl: rawUrl,
            rule: rule,
            extraHeaders: headers,
          );
          if (plainBytes != null && plainBytes.isNotEmpty) {
            await file.writeAsBytes(plainBytes, flush: true);
          }
        } else {
          final resp = await dio.get<List<int>>(
            unpacked.url,
            cancelToken: cancelToken,
            options: Options(headers: unpacked.headers, responseType: ResponseType.bytes),
          );
          final bytes = resp.data;
          if (bytes != null && bytes.isNotEmpty) {
            await file.writeAsBytes(Uint8List.fromList(bytes), flush: true);
          }
        }
      }
      if (await file.exists() && await file.length() > 0) {
        savedNames.add(name);
        totalBytes += await file.length();
      }
      await onProgress(((i + 1) / imageUrls.length).clamp(0.0, 0.99), totalBytes);
    }

    if (savedNames.isEmpty) throw Exception('图集全部图片下载失败');
    final manifest = File(p.join(taskDir.path, 'manifest.json'));
    await manifest.writeAsString(jsonEncode({'images': savedNames}), flush: true);
    return (localPath: manifest.path, totalBytes: totalBytes);
  }
}
