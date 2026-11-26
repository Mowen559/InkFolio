import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../download/download_live_stream_state.dart';
import '../download/download_service.dart';

/// 本地 `/download-live/{taskId}/...` 边下边播 HTTP Range 与 HLS 活流代理处理器
class LocalDownloadLiveHandler {
  LocalDownloadLiveHandler._();

  static Future<bool> tryHandle(HttpRequest request, int port) async {
    final path = request.uri.path;
    if (!path.startsWith('/download-live/')) return false;

    final segments = request.uri.pathSegments;
    // Expected: ['download-live', taskId, action, ...]
    if (segments.length < 3) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return true;
    }

    final taskId = Uri.decodeComponent(segments[1]);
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
      await _handleDirectLive(request, direct);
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
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    if (action == 'index.m3u8') {
      final body = hls.buildProxyPlaylist(basePrefix);
      final bytes = utf8.encode(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/vnd.apple.mpegurl; charset=utf-8');
      request.response.headers.set(HttpHeaders.contentLengthHeader, bytes.length.toString());
      request.response.add(bytes);
      await request.response.close();
      return;
    }

    if (action == 'key' && hls.encKeyPath != null) {
      final file = File(hls.encKeyPath!);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
        request.response.headers.set(HttpHeaders.contentLengthHeader, bytes.length.toString());
        request.response.add(bytes);
        await request.response.close();
        return;
      }
    }

    if (action == 'map' && hls.initMapPath != null) {
      final file = File(hls.initMapPath!);
      if (await file.exists()) {
        await _sendFileBytes(request, file, 'video/mp4');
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
      await _sendFileBytes(request, file, 'video/mp2t');
      return;
    }

    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }

  static Future<void> _sendFileBytes(HttpRequest request, File file, String mime) async {
    final len = await file.length();
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.set(HttpHeaders.contentTypeHeader, mime);
    request.response.headers.set(HttpHeaders.contentLengthHeader, len.toString());
    await file.openRead().pipe(request.response);
  }

  static Future<void> _handleDirectLive(HttpRequest request, LiveDirectSession session) async {
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.headers.set('Accept-Ranges', 'bytes');

    final file = session.activeFile;
    final total = session.isCompleted && await file.exists()
        ? await file.length()
        : session.totalBytes;

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    int start = 0;
    int? end;
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final parts = rangeHeader.substring(6).split('-');
      start = int.tryParse(parts[0]) ?? 0;
      if (parts.length > 1 && parts[1].isNotEmpty) {
        end = int.tryParse(parts[1]);
      }
    }

    final avail = session.isCompleted && await file.exists()
        ? await file.length()
        : session.flushedBytes;

    // 若请求起点刚好紧邻当前下载水位（<=1.5MB），短暂等待下载追上并直接复用本地磁盘字节
    if (!session.isCompleted && start >= avail && start < avail + 1536 * 1024) {
      final deadline = DateTime.now().add(const Duration(milliseconds: 2200));
      while (DateTime.now().isBefore(deadline) && !session.isCompleted && session.flushedBytes <= start) {
        await Future.delayed(const Duration(milliseconds: 80));
      }
    }

    final currentAvail = session.isCompleted && await file.exists()
        ? await file.length()
        : session.flushedBytes;

    if (await file.exists() && start < currentAvail) {
      final maxReadable = currentAvail - 1;
      final effectiveEnd = (end != null && end <= maxReadable)
          ? end
          : (total > 0 && session.isCompleted ? total - 1 : maxReadable);
      final chunkLen = (effectiveEnd - start + 1).clamp(0, currentAvail - start);
      if (chunkLen > 0) {
        request.response.statusCode = rangeHeader != null ? HttpStatus.partialContent : HttpStatus.ok;
        request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
        request.response.headers.set(HttpHeaders.contentLengthHeader, chunkLen.toString());
        if (rangeHeader != null) {
          final totalLabel = total > 0 ? total.toString() : '*';
          request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$effectiveEnd/$totalLabel');
        }
        await file.openRead(start, start + chunkLen).pipe(request.response);
        return;
      }
    }

    // 若用户直接拖动进度条至未下载的远端位置，透明转发远端 Range 请求以实现即时拖放
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..badCertificateCallback = (_, __, ___) => true;
    try {
      final upstreamReq = await client.getUrl(Uri.parse(session.sourceUrl));
      session.headers.forEach((k, v) => upstreamReq.headers.set(k, v));
      if (rangeHeader != null) {
        upstreamReq.headers.set(HttpHeaders.rangeHeader, rangeHeader);
      }
      final upstreamRes = await upstreamReq.close();
      request.response.statusCode = upstreamRes.statusCode;
      upstreamRes.headers.forEach((name, values) {
        final l = name.toLowerCase();
        if (l != 'transfer-encoding' && l != 'content-encoding') {
          for (final v in values) {
            request.response.headers.add(name, v);
          }
        }
      });
      await upstreamRes.pipe(request.response);
    } finally {
      client.close(force: true);
    }
  }
}
