import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../util/app_log_sink.dart';
import 'png_hls_unwrapper.dart';

/// PNG 伪装 HLS 回环 HTTP 边解边播代理。
///
/// 按需拉取伪装分片，经 [PngHlsUnwrapper.extractPayload] 与
/// [PngHlsUnwrapper.normalizeTsPayload] 剥离 PNG 头尾及偏移字节，
/// 以 188 字节对齐的纯 TS 流支持 Range/HEAD 返回，并带后台预取窗口。
class PngHlsStreamProxy {
  PngHlsStreamProxy._();

  static HttpServer? _streamServer;
  static int _streamPort = 0;
  static final Map<String, PngStreamSession> _streamSessions = {};
  static final List<String> _streamOrder = [];
  static const int _maxStreamSessions = 6;

  static void _log(String message) => AppLogSink.fire('[PngHls]', message);

  /// 注册一个流式会话并返回回环清单 URL；绑定失败返回 null。
  static Future<String?> registerSession({
    required String token,
    required String playlistText,
    required List<String> segments,
    required Map<String, String> headers,
  }) async {
    final port = await ensureServer();
    if (port <= 0) return null;
    final replacements = <String>[
      for (var i = 0; i < segments.length; i++) 'http://127.0.0.1:$port/$token/s$i.ts',
    ];
    final rewritten = PngHlsUnwrapper.rewritePlaylistLines(
      playlistText: playlistText,
      segmentReplacementUrls: replacements,
    );
    final session = PngStreamSession(
      segments: segments,
      headers: Map<String, String>.from(headers),
      cacheKey: token,
      playlistText: rewritten,
    );
    _streamSessions[token] = session;
    session.prefetchFrom(-1);
    _streamOrder.remove(token);
    _streamOrder.add(token);
    while (_streamOrder.length > _maxStreamSessions) {
      _streamSessions.remove(_streamOrder.removeAt(0));
    }
    return 'http://127.0.0.1:$port/$token/index.m3u8';
  }

  /// 确保回环 HTTP 服务已监听（幂等）。
  static Future<int> ensureServer() async {
    if (_streamServer != null) return _streamPort;
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _streamServer = server;
      _streamPort = server.port;
      server.listen(
        (req) => unawaited(_handleRequest(req)),
        onError: (_) {},
      );
      _log('stream proxy listen port=$_streamPort');
      return _streamPort;
    } catch (e) {
      _log('stream proxy bind fail err=$e');
      return 0;
    }
  }

  static Future<void> _handleRequest(HttpRequest req) async {
    final resp = req.response;
    final sw = Stopwatch()..start();
    final isHead = req.method == 'HEAD';
    try {
      final segs = req.uri.pathSegments;
      if (segs.length < 2) {
        resp.statusCode = HttpStatus.notFound;
        await resp.close();
        return;
      }
      final token = segs[0];
      final name = segs[1];
      final session = _streamSessions[token];
      if (session == null) {
        _log('proxy 404 token=$token name=$name');
        resp.statusCode = HttpStatus.notFound;
        await resp.close();
        return;
      }
      if (name == 'index.m3u8') {
        final body = utf8.encode(session.playlistText);
        resp.statusCode = HttpStatus.ok;
        resp.headers.set(HttpHeaders.contentTypeHeader, 'application/vnd.apple.mpegurl');
        resp.headers.set(HttpHeaders.contentLengthHeader, body.length.toString());
        resp.headers.set('Cache-Control', 'no-store');
        if (!isHead) resp.add(body);
        await resp.close();
        _log('proxy playlist hit token=$token bytes=${body.length}');
        return;
      }
      final idx = (name.startsWith('s') && name.endsWith('.ts'))
          ? int.tryParse(name.substring(1, name.length - 3))
          : null;
      if (idx == null || idx < 0 || idx >= session.segments.length) {
        _log('proxy 404 seg token=$token name=$name');
        resp.statusCode = HttpStatus.notFound;
        await resp.close();
        return;
      }
      if (isHead) {
        resp.statusCode = HttpStatus.ok;
        resp.headers.set(HttpHeaders.contentTypeHeader, 'video/mp2t');
        resp.headers.set(HttpHeaders.contentLengthHeader, '0');
        resp.headers.set('Accept-Ranges', 'bytes');
        await resp.close();
        return;
      }
      final bytes = await session.loadSegment(idx);
      if (bytes == null) {
        _log('proxy seg fail idx=$idx/${session.segments.length} ms=${sw.elapsedMilliseconds}');
        resp.statusCode = HttpStatus.badGateway;
        await resp.close();
        return;
      }
      var start = 0;
      var end = bytes.length - 1;
      var partial = false;
      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null) {
        final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(rangeHeader);
        if (m != null) {
          final sText = m.group(1) ?? '';
          final eText = m.group(2) ?? '';
          if (sText.isNotEmpty) start = int.tryParse(sText) ?? 0;
          if (eText.isNotEmpty) end = int.tryParse(eText) ?? end;
          if (start < 0) start = 0;
          if (end >= bytes.length) end = bytes.length - 1;
          if (start > end || start >= bytes.length) {
            resp.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            resp.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${bytes.length}');
            await resp.close();
            return;
          }
          partial = true;
        }
      }
      final slice = (start == 0 && end == bytes.length - 1)
          ? bytes
          : Uint8List.sublistView(bytes, start, end + 1);
      resp.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
      resp.headers.set(HttpHeaders.contentTypeHeader, 'video/mp2t');
      resp.headers.set('Accept-Ranges', 'bytes');
      if (partial) {
        resp.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${bytes.length}');
      }
      resp.headers.set(HttpHeaders.contentLengthHeader, slice.length.toString());
      resp.headers.set('Access-Control-Allow-Origin', '*');
      resp.add(slice);
      await resp.close();
      if (idx <= 4 || idx % 5 == 0 || idx == session.segments.length - 1) {
        _log('proxy seg idx=$idx/${session.segments.length} bytes=${bytes.length} slice=${slice.length} partial=$partial ms=${sw.elapsedMilliseconds}');
      }
    } catch (e) {
      _log('proxy err=$e');
      try {
        resp.statusCode = HttpStatus.internalServerError;
        await resp.close();
      } catch (_) {}
    }
  }
}

/// 单个伪装 HLS 流的并发预取与逐段落盘会话。
class PngStreamSession {
  PngStreamSession({
    required this.segments,
    required this.headers,
    required this.cacheKey,
    required this.playlistText,
  });

  static const int prefetchAhead = 12;
  static const int _prefetchWorkers = 6;

  final List<String> segments;
  final Map<String, String> headers;
  final String cacheKey;
  final String playlistText;
  final Map<int, Future<Uint8List?>> _pending = {};
  final Set<int> _completed = <int>{};
  final Queue<int> _prefetchQueue = Queue<int>();
  int _prefetchScheduledUpTo = -1;
  int _activeWorkers = 0;

  void prefetchFrom(int idx) {
    final end = (idx + prefetchAhead) < segments.length - 1 ? idx + prefetchAhead : segments.length - 1;
    for (var i = _prefetchScheduledUpTo + 1; i <= end; i++) {
      if (i <= idx) continue;
      if (!_pending.containsKey(i) && !_completed.contains(i)) _prefetchQueue.add(i);
    }
    if (end > _prefetchScheduledUpTo) _prefetchScheduledUpTo = end;
    while (_activeWorkers < _prefetchWorkers && _prefetchQueue.isNotEmpty) {
      _activeWorkers++;
      unawaited(_runWorker());
    }
  }

  Future<void> _runWorker() async {
    try {
      while (_prefetchQueue.isNotEmpty) {
        final i = _prefetchQueue.removeFirst();
        await loadSegment(i, scheduleAhead: false);
      }
    } finally {
      _activeWorkers--;
    }
  }

  Future<Uint8List?> loadSegment(int idx, {bool scheduleAhead = true}) {
    final existing = _pending[idx];
    if (existing != null) {
      if (scheduleAhead) prefetchFrom(idx);
      return existing;
    }
    final fut = _load(idx);
    _pending[idx] = fut;
    fut.whenComplete(() {
      _completed.add(idx);
      if (identical(_pending[idx], fut)) _pending.remove(idx);
    });
    if (scheduleAhead) prefetchFrom(idx);
    return fut;
  }

  Future<Uint8List?> _load(int idx) async {
    try {
      File? cacheFile;
      try {
        final dir = await getTemporaryDirectory();
        cacheFile = File('${dir.path}${Platform.pathSeparator}rou_seg_${cacheKey}_$idx.ts');
        if (cacheFile.existsSync()) {
          final cached = await cacheFile.readAsBytes();
          if (cached.isNotEmpty && cached[0] == 0x47) return cached;
        }
      } catch (_) {}
      final url = segments[idx];
      var raw = await PngHlsUnwrapper.fetchBytes(url, headers);
      raw ??= await PngHlsUnwrapper.fetchBytes(url, headers);
      if (raw == null) return null;
      final payload = PngHlsUnwrapper.normalizeTsPayload(
        PngHlsUnwrapper.extractPayload(raw) ?? raw,
      );
      if (payload.isEmpty) return null;
      try {
        if (cacheFile != null) {
          await cacheFile.writeAsBytes(payload, flush: false);
        }
      } catch (_) {}
      return payload;
    } catch (_) {
      return null;
    }
  }
}
