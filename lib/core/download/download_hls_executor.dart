import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../player/hiker_web_proxy_service.dart';
import '../player/m3u8_quality_service.dart';
import 'download_live_stream_state.dart';

/// HLS (M3U8) 并发与边下边播高优分片下载执行器
class DownloadHlsExecutor {
  DownloadHlsExecutor._();

  static Future<({String localM3u8Path, int totalBytes})> execute({
    required String id,
    required String targetStreamUrl,
    required String? prefetchedContent,
    required Map<String, String> headers,
    required Directory taskDir,
    required Dio dio,
    required CancelToken cancelToken,
    required void Function(LiveHlsSession session) onSessionReady,
    required Future<void> Function(double progress, int totalBytes) onProgress,
    bool forcePng2Ts = false,
  }) async {
    String effectiveUrl = targetStreamUrl;
    String m3u8Content = prefetchedContent ?? '';

    if (m3u8Content.isEmpty || !m3u8Content.contains('#EXTINF')) {
      try {
        final qualities = await M3u8QualityService.instance.fetchAndAnalyze(targetStreamUrl, headers: headers);
        if (qualities.isNotEmpty) effectiveUrl = qualities.first.url;
      } catch (_) {}

      final res = await dio.get<String>(
        effectiveUrl,
        cancelToken: cancelToken,
        options: Options(headers: headers, responseType: ResponseType.plain),
      );
      m3u8Content = res.data ?? '';
    }

    if (!m3u8Content.contains('#EXTINF')) {
      throw Exception('未解析到有效的 M3U8 分片列表');
    }

    final uriBase = Uri.parse(effectiveUrl);
    final lines = const LineSplitter().convert(m3u8Content);
    final List<String> segmentUrls = [];
    final List<String> rewrittenLocalLines = [];
    final List<String> proxyTemplateLines = [];
    String? encKeyPath;
    String? initMapPath;
    int segmentIndex = 0;

    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;

      if (trimmed.startsWith('#EXT-X-KEY:')) {
        final keyMatch = RegExp(r'URI="([^"]+)"').firstMatch(trimmed);
        if (keyMatch != null) {
          final rawKeyUri = keyMatch.group(1)!;
          final resolvedKey = uriBase.resolve(rawKeyUri).toString();
          final localKeyFile = File(p.join(taskDir.path, 'enc.key'));
          if (!await localKeyFile.exists()) {
            await dio.download(
              resolvedKey,
              localKeyFile.path,
              cancelToken: cancelToken,
              options: Options(headers: headers),
            );
          }
          encKeyPath = localKeyFile.path;
          rewrittenLocalLines.add(trimmed.replaceFirst(rawKeyUri, 'enc.key'));
          proxyTemplateLines.add('__ENC_KEY_LINE__:$trimmed');
          continue;
        }
      }

      if (trimmed.startsWith('#EXT-X-MAP:')) {
        final mapMatch = RegExp(r'URI="([^"]+)"').firstMatch(trimmed);
        if (mapMatch != null) {
          final rawMapUri = mapMatch.group(1)!;
          final resolvedMap = uriBase.resolve(rawMapUri).toString();
          final localMapFile = File(p.join(taskDir.path, 'init.mp4'));
          if (!await localMapFile.exists()) {
            await dio.download(
              resolvedMap,
              localMapFile.path,
              cancelToken: cancelToken,
              options: Options(headers: headers),
            );
          }
          initMapPath = localMapFile.path;
          rewrittenLocalLines.add(trimmed.replaceFirst(rawMapUri, 'init.mp4'));
          proxyTemplateLines.add('__EXT_X_MAP_PLACEHOLDER__');
          continue;
        }
      }

      if (trimmed.startsWith('#')) {
        rewrittenLocalLines.add(trimmed);
        proxyTemplateLines.add(trimmed);
      } else {
        segmentUrls.add(uriBase.resolve(trimmed).toString());
        final segName = 'segment_${segmentIndex.toString().padLeft(5, '0')}.ts';
        rewrittenLocalLines.add(segName);
        proxyTemplateLines.add('__SEGMENT_PLACEHOLDER__');
        segmentIndex++;
      }
    }

    if (segmentUrls.isEmpty) {
      throw Exception('M3U8 中未包含可用切片');
    }

    final png2Ts = forcePng2Ts || (HikerWebProxyService.instance.matchUrl(effectiveUrl)?.png2Ts == true);
    int completedCount = 0;
    int accumulatedBytes = 0;

    late final LiveHlsSession session;
    Future<File?> downloadSegment(int idx) {
      final segFile = session.segmentFile(idx);
      if (segFile.existsSync() && segFile.lengthSync() > 0) {
        return Future.value(segFile);
      }
      final existing = session.inFlightSegments[idx];
      if (existing != null) return existing;

      final future = _fetchAndSaveSegment(
        dio: dio,
        url: segmentUrls[idx],
        destFile: segFile,
        headers: headers,
        cancelToken: cancelToken,
        stripPng: png2Ts,
      ).then((saved) async {
        session.inFlightSegments.remove(idx);
        if (saved != null) {
          completedCount++;
          accumulatedBytes += await saved.length();
          final progress = (completedCount / segmentUrls.length).clamp(0.0, 0.99);
          if (completedCount % 4 == 0 || completedCount == segmentUrls.length) {
            await onProgress(progress, accumulatedBytes);
          }
        }
        return saved;
      });
      session.inFlightSegments[idx] = future;
      return future;
    }

    session = LiveHlsSession(
      taskId: id,
      taskDir: taskDir,
      headers: headers,
      segmentUrls: segmentUrls,
      templateLines: proxyTemplateLines,
      encKeyPath: encKeyPath,
      initMapPath: initMapPath,
      forcePng2Ts: png2Ts,
      fetchSegmentNow: downloadSegment,
    );

    // 断点统计已落盘切片
    for (int i = 0; i < segmentUrls.length; i++) {
      final f = session.segmentFile(i);
      if (await f.exists() && await f.length() > 0) {
        completedCount++;
        accumulatedBytes += await f.length();
      }
    }
    onSessionReady(session);
    await onProgress((completedCount / segmentUrls.length).clamp(0.0, 0.99), accumulatedBytes);

    Future<void> worker() async {
      while (!cancelToken.isCancelled) {
        final idx = session.popNextSegmentIndex();
        if (idx == null) break;
        await downloadSegment(idx);
      }
    }

    await Future.wait(List.generate(3, (_) => worker()));
    if (cancelToken.isCancelled) {
      throw DioException.requestCancelled(requestOptions: RequestOptions(path: effectiveUrl), reason: 'paused');
    }

    if (completedCount == 0) {
      throw Exception('全部视频切片下载失败');
    }

    final localM3u8File = File(p.join(taskDir.path, 'index.m3u8'));
    await localM3u8File.writeAsString(rewrittenLocalLines.join('\n'), flush: true);
    session.isCompleted = true;
    return (localM3u8Path: localM3u8File.path, totalBytes: accumulatedBytes);
  }

  static Future<File?> _fetchAndSaveSegment({
    required Dio dio,
    required String url,
    required File destFile,
    required Map<String, String> headers,
    required CancelToken cancelToken,
    required bool stripPng,
  }) async {
    final tempFile = File('${destFile.path}.tmp');
    for (int attempt = 0; attempt < 2; attempt++) {
      if (cancelToken.isCancelled) return null;
      try {
        final resp = await dio.get<List<int>>(
          url,
          cancelToken: cancelToken,
          options: Options(
            headers: headers,
            responseType: ResponseType.bytes,
            sendTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
          ),
        );
        final raw = resp.data;
        if (raw == null || raw.isEmpty) continue;
        final uint8 = Uint8List.fromList(raw);
        final finalBytes = (stripPng || _looksLikePngHeader(uint8))
            ? HikerWebProxyService.stripFakeImageHeaderToTs(uint8)
            : uint8;
        await tempFile.writeAsBytes(finalBytes, flush: true);
        if (await destFile.exists()) await destFile.delete();
        await tempFile.rename(destFile.path);
        return destFile;
      } catch (e) {
        if (cancelToken.isCancelled) return null;
        debugPrint('[DownloadHlsExecutor] 切片重试($attempt) $url: $e');
      }
    }
    return null;
  }

  static bool _looksLikePngHeader(Uint8List bytes) =>
      bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
}
