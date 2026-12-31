import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import '../database/app_database.dart';
import '../network/tls_trust_policy.dart';
import '../download/download_live_stream_state.dart';
import '../download/download_service.dart';
import 'local_media_proxy_redirect_helper.dart';

/// 本地 `/download-live/{taskId}/...` 边下边播 HTTP Range 与 HLS 活流代理处理器
class LocalDownloadLiveHandler {
  LocalDownloadLiveHandler._();

  static const int _sequentialLookaheadBytes = 2 * 1024 * 1024;
  static const int _streamSliceBytes = 512 * 1024;
  static final Map<String, String> _offlineTaskDirCache = {};
  static final HttpClient _upstreamClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 30)
    ..badCertificateCallback = (_, String host, __) =>
        TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true);

  static void evictOfflineDirCache(String taskId) {
    _offlineTaskDirCache.remove(taskId);
  }

  static Future<bool> tryHandle(HttpRequest request, int port) async {
    final path = request.uri.path;
    if (!path.startsWith('/download-live/')) return false;

    final segments = request.uri.pathSegments;
    // Uri.pathSegments 已完成一次百分比解码，直接读取避免含 `%` 的任务 ID 异常
    if (segments.length < 3) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return true;
    }

    final taskId = segments[1];
    final action = segments[2];
    final proxyHost = request.headers.host ?? '127.0.0.1:$port';
    final prefix = 'http://$proxyHost/download-live/${Uri.encodeComponent(taskId)}';

    final hls = DownloadService.instance.getLiveHlsSession(taskId);
    if (hls != null) {
      await _handleHlsLive(request, hls, action, segments, prefix);
      return true;
    }

    final direct = DownloadService.instance.getLiveDirectSession(taskId);
    if (direct != null && action == 'media') {
      direct.hasActiveViewer = true;
      await _handleDirectLive(request, direct);
      return true;
    }

    if (action == 'offline' && segments.length >= 4) {
      await _handleOfflineHlsFile(request, taskId, segments[3]);
      return true;
    }

    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
    return true;
  }

  static Future<void> _handleHlsLive(
    HttpRequest request,
    LiveHlsSession hls,
    String action,
    List<String> segments,
    String basePrefix,
  ) async {
    final isHead = request.method == 'HEAD';
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    if (action == 'index.m3u8') {
      final bytes = utf8.encode(hls.buildProxyPlaylist(basePrefix));
      await _sendBytes(request, bytes, 'application/vnd.apple.mpegurl; charset=utf-8', isHead: isHead);
      return;
    }
    if (action == 'key' && hls.encKeyPath != null) {
      final file = File(hls.encKeyPath!);
      if (await file.exists()) {
        await _sendBytes(request, await file.readAsBytes(), 'application/octet-stream', isHead: isHead);
        return;
      }
    }
    if (action == 'map' && hls.initMapPath != null) {
      final file = File(hls.initMapPath!);
      if (await file.exists()) {
        await _sendFileBytes(request, file, 'video/mp4', isHead: isHead);
        return;
      }
    }
    if (action == 'seg' && segments.length >= 4) {
      final idx = int.tryParse(segments[3]);
      if (idx == null || idx < 0 || idx >= hls.segmentUrls.length) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final file = await DownloadService.instance.ensureHlsSegmentForPlayback(hls.taskId, idx);
      if (file == null || !await file.exists()) {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
        return;
      }
      await _sendFileBytes(request, file, 'video/mp2t', isHead: isHead);
      return;
    }
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }

  static Future<void> _sendBytes(HttpRequest request, List<int> bytes, String mime, {required bool isHead}) async {
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.set(HttpHeaders.contentTypeHeader, mime);
    request.response.headers.set(HttpHeaders.contentLengthHeader, bytes.length.toString());
    if (!isHead) request.response.add(bytes);
    await request.response.close();
  }

  static Future<void> _sendFileBytes(HttpRequest request, File file, String mime, {required bool isHead}) async {
    final len = await file.length();
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.set(HttpHeaders.contentTypeHeader, mime);
    request.response.headers.set(HttpHeaders.contentLengthHeader, len.toString());
    if (isHead) {
      await request.response.close();
      return;
    }
    try {
      await file.openRead().pipe(request.response);
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  static ({int start, int? end, int? suffixLen}) _parseRange(String? rangeHeader) {
    if (rangeHeader != null && rangeHeader.trim().toLowerCase().startsWith('bytes=')) {
      final firstRange = rangeHeader.trim().substring(6).split(',').first.trim();
      final parts = firstRange.split('-');
      if (parts.length == 2 && parts[0].trim().isEmpty) {
        final suffix = int.tryParse(parts[1].trim());
        return (start: 0, end: null, suffixLen: (suffix != null && suffix > 0) ? suffix : null);
      }
      final start = int.tryParse(parts[0].trim()) ?? 0;
      final end = (parts.length > 1 && parts[1].trim().isNotEmpty)
          ? int.tryParse(parts[1].trim())
          : null;
      return (start: math.max(0, start), end: end, suffixLen: null);
    }
    return (start: 0, end: null, suffixLen: null);
  }

  static Future<int> _currentDiskAvail(LiveDirectSession session) async {
    final file = session.activeFile;
    if (!await file.exists()) return 0;
    final diskLen = await file.length();
    return session.isCompleted ? diskLen : math.min(session.flushedBytes, diskLen);
  }

  static Future<void> _handleDirectLive(HttpRequest request, LiveDirectSession session) async {
    final isHead = request.method == 'HEAD';
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.headers.set('Accept-Ranges', 'bytes');

    final completedFile = session.activeFile;
    final total = session.isCompleted && await completedFile.exists()
        ? await completedFile.length()
        : session.totalBytes;

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    final parsed = _parseRange(rangeHeader);
    final start = (parsed.suffixLen != null && total > 0)
        ? math.max(0, total - parsed.suffixLen!)
        : parsed.start;
    final end = (parsed.suffixLen != null && total > 0) ? (total - 1) : parsed.end;

    if ((total > 0 && start >= total) || (end != null && end < start)) {
      request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      await request.response.close();
      return;
    }

    final avail = await _currentDiskAvail(session);
    final isSequential = end == null && start <= avail + _sequentialLookaheadBytes && (!session.isStopped || start < avail);
    if (isSequential && total > 0) {
      await _serveSequentialLive(request, session, start, total, rangeHeader != null, isHead);
      return;
    }

    if (start < avail) {
      final maxReadable = avail - 1;
      final effectiveEnd = (end != null && end <= maxReadable)
          ? end
          : (total > 0 && session.isCompleted ? total - 1 : maxReadable);
      final chunkLen = (effectiveEnd - start + 1).clamp(0, avail - start);
      if (chunkLen > 0) {
        request.response.statusCode = rangeHeader != null ? HttpStatus.partialContent : HttpStatus.ok;
        request.response.headers.set(HttpHeaders.contentTypeHeader, session.mimeType);
        request.response.headers.set(HttpHeaders.contentLengthHeader, chunkLen.toString());
        if (rangeHeader != null) {
          final totalLabel = total > 0 ? total.toString() : '*';
          request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$effectiveEnd/$totalLabel');
        }
        if (isHead) {
          await request.response.close();
          return;
        }
        try {
          await session.activeFile.openRead(start, start + chunkLen).pipe(request.response);
        } catch (_) {
          try {
            await request.response.close();
          } catch (_) {}
        }
        return;
      }
    }

    await _proxyUpstreamRange(request, session, rangeHeader, isHead);
  }

  static Future<void> _serveSequentialLive(
    HttpRequest request,
    LiveDirectSession session,
    int start,
    int total,
    bool hasRange,
    bool isHead,
  ) async {
    final endByte = total - 1;
    final totalRemaining = total - start;
    request.response.bufferOutput = false;
    request.response.statusCode = hasRange ? HttpStatus.partialContent : HttpStatus.ok;
    request.response.headers.set(HttpHeaders.contentTypeHeader, session.mimeType);
    request.response.headers.set(HttpHeaders.contentLengthHeader, totalRemaining.toString());
    if (hasRange) {
      request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$endByte/$total');
    }
    if (isHead) {
      await request.response.close();
      return;
    }

    var clientClosed = false;
    unawaited(request.response.done.then((_) => clientClosed = true, onError: (_) => clientClosed = true));
    int cursor = start;
    try {
      while (cursor < total && !clientClosed) {
        final avail = await _currentDiskAvail(session);
        if (cursor < avail) {
          final nextEnd = math.min(avail, cursor + _streamSliceBytes);
          final file = session.activeFile;
          if (!await file.exists()) {
            await Future.delayed(const Duration(milliseconds: 20));
            continue;
          }
          await for (final chunk in file.openRead(cursor, nextEnd)) {
            if (clientClosed) break;
            request.response.add(chunk);
          }
          cursor = nextEnd;
          if (!clientClosed) await request.response.flush();
          continue;
        }
        if (session.isCompleted || session.isStopped) break;
        await Future.delayed(const Duration(milliseconds: 80));
      }
      await request.response.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  static Future<void> _proxyUpstreamRange(
    HttpRequest request,
    LiveDirectSession session,
    String? rangeHeader,
    bool isHead,
  ) async {
    HttpClientRequest? upstreamReq;
    try {
      final uri = Uri.tryParse(session.sourceUrl);
      if (uri == null || !uri.hasScheme) {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
        return;
      }
      upstreamReq = isHead ? await _upstreamClient.headUrl(uri) : await _upstreamClient.getUrl(uri);
      session.headers.forEach((k, v) => upstreamReq!.headers.set(k, v));
      if (rangeHeader != null) {
        upstreamReq.headers.set(HttpHeaders.rangeHeader, rangeHeader);
      }
      final upstreamRes = await upstreamReq.close().timeout(const Duration(seconds: 12));
      request.response.statusCode = upstreamRes.statusCode;
      final hasEncoding = (upstreamRes.headers.value(HttpHeaders.contentEncodingHeader) ?? '').isNotEmpty;
      upstreamRes.headers.forEach((name, values) {
        final l = name.toLowerCase();
        if (hasEncoding && l == 'content-length') return;
        for (final v in values) {
          if (!LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader(name, v)) continue;
          try {
            request.response.headers.add(name, v);
          } catch (_) {}
        }
      });
      if (isHead) {
        await request.response.close();
      } else {
        await upstreamRes.pipe(request.response);
      }
    } catch (_) {
      try {
        upstreamReq?.abort();
      } catch (_) {}
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  static Future<void> _handleOfflineHlsFile(HttpRequest request, String taskId, String fileName) async {
    if (fileName.isEmpty || fileName.contains('..') || fileName.contains('/') || fileName.contains('\\')) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    var taskDirPath = _offlineTaskDirCache[taskId];
    if (taskDirPath == null || taskDirPath.isEmpty) {
      final task = await AppDatabase.instance.getDownloadById(taskId);
      final localPath = task?['local_path']?.toString() ?? '';
      if (localPath.isEmpty) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      taskDirPath = File(localPath).parent.path;
      if (_offlineTaskDirCache.length >= 64) {
        _offlineTaskDirCache.remove(_offlineTaskDirCache.keys.first);
      }
      _offlineTaskDirCache[taskId] = taskDirPath;
    }
    final targetFile = File('$taskDirPath${Platform.pathSeparator}$fileName');
    if (!await targetFile.exists()) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    final lower = fileName.toLowerCase();
    final mime = lower.endsWith('.m3u8')
        ? 'application/vnd.apple.mpegurl; charset=utf-8'
        : (lower.endsWith('.mp4') ? 'video/mp4' : (lower.endsWith('.key') ? 'application/octet-stream' : 'video/mp2t'));
    await _sendFileBytes(request, targetFile, mime, isHead: request.method == 'HEAD');
  }
}
