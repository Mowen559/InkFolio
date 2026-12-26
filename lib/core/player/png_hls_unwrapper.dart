import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../util/app_log_sink.dart';

/// PNG 伪装 HLS 解包器
///
/// 现象：`videoUrl` 指向 `/api/hls/<vid>` → 302 → `.../index.png`，
/// `index.png` 是 PNG 容器，真正内容是 `roUd` 块里的 m3u8；
/// 分片 `C-000.png` 同样是 PNG 容器，`roUd` 块里是原始 TS（首字节 0x47）。
/// libmpv 会把 .png 当图片解，表现为「只播开头几秒」或黑屏。
///
/// 做法：把清单与分片全部解包，按顺序落成一个本地 `.ts`，再交给内置播放器。
/// 任一步失败返回 null，由调用方保留原始 URL（外部播放器兜底仍可接管）。
class PngHlsUnwrapper {
  PngHlsUnwrapper._();

  static const int _maxSegments = 800;
  static const int _maxBytes = 512 * 1024 * 1024;
  static const Duration _perRequestTimeout = Duration(seconds: 25);

  /// 分片并发下载路数（顺序仍按清单下标落盘）
  static const int segmentConcurrency = 8;

  static final Map<String, String> _cache = <String, String>{};

  /// 双通道日志：debugPrint（logcat）+ 落盘（MCP get_error_logs 可读）
  static void _log(String message) => AppLogSink.fire('[PngHls]', message);

  static bool _sinkReadyLogged = false;

  /// 自检：日志通道目录是否可解析（只打一次）。
  /// 用于区分「播放器没走到解包」与「日志 sink 静音」两种情况。
  static Future<void> logSinkReady() async {
    if (_sinkReadyLogged) return;
    _sinkReadyLogged = true;
    final dir = await AppLogSink.ensureDir();
    _log('sink ready dir=${dir ?? '(null)'}');
  }

  /// 入口判定日志：记录当前 mediaUrl 是否命中伪装 HLS / 本地清单分支
  static void logBranchCheck(String mediaUrl) {
    final shown = mediaUrl.split('#').first;
    _log('check url=$shown disguised=${looksLikeDisguisedHls(mediaUrl)} localPlaylist=${isLocalPlaylistPath(mediaUrl)}');
  }

  /// 边解边播（对齐海阔视界行为，1.1.12+8049）：
  /// 不再把全部分片下载+拼成一个本地 .ts 再起播（1.1.8 实测 46 段 / 39.7MB 要 95 秒，
  /// 期间播放器卡在「正在解析线路...」）。改为：
  /// 1) 取到清单文本（本地 rou_*.m3u8 直接读；远程 .png 清单先拉一次解 roUd）；
  /// 2) 把每个分片行改写成 `LocalMediaProxyService` 的本地代理 URL 并追加 `png2ts=1`
  ///    （播放器请求某段时，代理按需拉取 → stripFakeImageHeaderToTs 剥 PNG 头 →
  ///    以 video/mp2t 返回）；
  /// 3) 把改写后的清单写成 \<tmp\>/rou_stream_\<key\>.m3u8，交给 libmpv 立刻打开。
  /// 返回本地清单路径；无法改写（非伪装清单 / 启动代理失败）返回 null，由调用方走旧的全量落盘兜底。
  static Future<String?> rewriteToStreamingPlaylist({
    required String sourceUrl,
    required Map<String, String> headers,
  }) async {
    final rawSource = sourceUrl.replaceFirst(RegExp(r'#isVideo(?:=true)?#$'), '').split('#').first.trim();
    if (rawSource.isEmpty) return null;

    String? playlistText;
    String baseUrl = rawSource;
    if (isLocalPlaylistPath(rawSource)) {
      final filePath = rawSource.startsWith('file://') ? rawSource.substring(7) : rawSource;
      final file = File(filePath);
      if (!file.existsSync()) return null;
      playlistText = await file.readAsString();
      if (!playlistReferencesDisguisedSegments(playlistText)) return null;
    } else if (looksLikeDisguisedHls(rawSource)) {
      // 远程伪装清单：可能是 .png 里装 m3u8，也可能再套一层 master playlist
      var probeUrl = rawSource;
      for (var depth = 0; depth < 2; depth++) {
        final bytes = await _fetchBytes(probeUrl, headers);
        if (bytes == null) return null;
        final payload = extractPayload(bytes);
        if (payload == null || !_looksLikePlaylist(payload)) return null;
        final text = utf8.decode(payload, allowMalformed: true);
        final variant = _firstVariantUri(text);
        if (variant != null) {
          final resolvedVariant = Uri.tryParse(probeUrl)?.resolve(variant).toString() ?? variant;
          probeUrl = resolvedVariant;
          baseUrl = resolvedVariant;
          continue;
        }
        playlistText = text;
        baseUrl = probeUrl;
        break;
      }
      if (playlistText == null) return null;
    } else {
      return null;
    }

    final segments = _parseSegmentUrls(playlistText, baseUrl: baseUrl);
    if (segments.isEmpty) return null;
    final limited = segments.length > _maxSegments ? segments.sublist(0, _maxSegments) : segments;

    final token = _cacheKey('stream:$rawSource');
    final port = await _ensureStreamServer();
    if (port <= 0) return null;
    final replacements = <String>[
      for (var i = 0; i < limited.length; i++) 'http://127.0.0.1:$port/$token/s$i.ts',
    ];
    final rewritten = rewritePlaylistLines(
      playlistText: playlistText,
      segmentReplacementUrls: replacements,
    );
    final session = _PngStreamSession(
      segments: limited,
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
    // 1.1.18+8055：清单也改由回环 HTTP 下发（不再写本地 .m3u8 文件）。
    // 本地文件路径会被应用当成 isLocalFile（mpv 侧清空 demuxer-lavf-o/stream-lavf-o、cache=auto），
    // 且 _resolvedPlayUrl 不是 http(s) 时「早产 EOF 拦截」不生效、出错也不留痕；
    // 改成 http://127.0.0.1:<port>/<token>/index.m3u8 后，与普通远程 HLS 走完全同一条播放/恢复链路。
    final playlistUrl = 'http://127.0.0.1:$port/$token/index.m3u8';
    final tag = isLocalPlaylistPath(rawSource) ? 'local' : 'remote';
    _log('stream playlist tag=$tag segments=${limited.length} port=$port url=$playlistUrl');
    return playlistUrl;
  }

  // ── 边解边播自建回环代理（1.1.14+8051） ──
  // 1.1.12 借用 LocalMediaProxyService 的 png2ts 分支时，实测它走 stripFakeImageHeaderToTs：
  // 从首个 0x47 同步字节截到文件尾，分片尾部仍带 PNG IEND 8 字节垃圾；且日志静音无法判定播放器
  // 到底有没有来取分片。改为自有 127.0.0.1 代理：用经过设备验证的 extractPayload + normalizeTsPayload
  // 取"只有 TS 载荷"，逐段落盘缓存，并打 [PngHls] proxy seg 日志便于取证。
  static HttpServer? _streamServer;
  static int _streamPort = 0;
  static final Map<String, _PngStreamSession> _streamSessions = {};
  static final List<String> _streamOrder = [];
  static const int _maxStreamSessions = 6;

  static Future<int> _ensureStreamServer() async {
    if (_streamServer != null) return _streamPort;
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _streamServer = server;
      _streamPort = server.port;
      server.listen((req) {
        unawaited(_handleStreamRequest(req));
      }, onError: (_) {});
      _log('stream proxy listen port=$_streamPort');
      return _streamPort;
    } catch (e) {
      _log('stream proxy bind fail err=$e');
      return 0;
    }
  }

  static Future<void> _handleStreamRequest(HttpRequest req) async {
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
        // 画质探测会用 HEAD 探首片码率：不触发真实下载，直接 200 空体（Content-Length: 0）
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

  /// 纯函数：按分片出现顺序把清单里的分片行替换成代理 URL，其余标签原样保留
  @visibleForTesting
  static String rewritePlaylistLines({
    required String playlistText,
    required List<String> segmentReplacementUrls,
  }) {
    final out = StringBuffer();
    var i = 0;
    for (final raw in const LineSplitter().convert(playlistText)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) {
        out.writeln(line);
        continue;
      }
      if (i < segmentReplacementUrls.length) {
        out.writeln(segmentReplacementUrls[i]);
        i++;
      } else {
        out.writeln(line);
      }
    }
    return out.toString();
  }

  static String? _firstVariantUri(String playlist) {
    final lines = const LineSplitter().convert(playlist);
    var expectVariant = false;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        expectVariant = true;
        continue;
      }
      if (line.startsWith('#')) continue;
      if (expectVariant) return line;
    }
    return null;
  }

  static final Uint8List _pngSignature = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

  /// 本地 m3u8 路径（规则已把 index.png 解成本地清单，但分片仍是 .png）
  static bool isLocalPlaylistPath(String? src) {
    final s = (src ?? '').trim();
    if (s.isEmpty) return false;
    final core = s.replaceFirst(RegExp(r'#isVideo=true#$'), '').split('#').first;
    final path = core.toLowerCase().split(RegExp(r'[?#]')).first;
    return path.endsWith('.m3u8') &&
        (s.startsWith('file://') || (!s.contains('://') && path.startsWith('/')));
  }

  /// 清单文本里是否引用了伪装图片分片
  static bool playlistReferencesDisguisedSegments(String playlist) {
    for (final raw in const LineSplitter().convert(playlist)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final path = line.toLowerCase().split(RegExp(r'[?#]')).first;
      if (path.endsWith('.png') ||
          path.endsWith('.jpg') ||
          path.endsWith('.jpeg') ||
          path.endsWith('.webp')) {
        return true;
      }
    }
    return false;
  }

  /// 把「规则已解出的本地 m3u8」里的 .png 分片再解成单个本地 TS
  ///
  /// 实测链路：play() 返回 file:///.../rou_xxx.m3u8#isVideo=true#，
  /// 但清单里的分片仍是 C-000.png，播放器照样只播第一段就停。
  static Future<String?> localizeLocalPlaylist({
    required String playlistPath,
    required Map<String, String> headers,
  }) async {
    final raw = playlistPath.replaceFirst(RegExp(r'#isVideo=true#$'), '').split('#').first;
    final filePath = raw.startsWith('file://') ? raw.substring(7) : raw;
    final key = _cacheKey('local:$filePath');
    final cached = _cache[key];
    if (cached != null && File(cached).existsSync()) return cached;
    final file = File(filePath);
    if (!file.existsSync()) return null;
    final text = await file.readAsString();
    if (!playlistReferencesDisguisedSegments(text)) return null;
    return _assembleFromPlaylist(text, baseUrl: playlistPath, headers: headers, cacheKey: key);
  }

  /// 是否疑似 PNG 伪装 HLS（清单或分片以 .png/.jpg 结尾）
  static bool looksLikeDisguisedHls(String? url) {
    final lower = (url ?? '').trim().toLowerCase();
    if (lower.isEmpty) return false;
    final path = lower.split(RegExp(r'[?#;]')).first;
    if (path.endsWith('.m3u8')) return false;
    return path.endsWith('.png') || path.endsWith('.jpg') || path.endsWith('.jpeg') || path.endsWith('.webp');
  }

  /// 从 PNG 容器里取出真实载荷（roUd 块 / 以 #EXTM3U、0x47 开头的块）
  static Uint8List? extractPayload(Uint8List bytes) {
    if (bytes.length < 16) return null;
    var offset = 0;
    final sig = _pngSignature;
    final hasSig = bytes.length >= sig.length;
    if (hasSig) {
      for (var i = 0; i < sig.length; i++) {
        if (bytes[i] != sig[i]) return null;
      }
      offset = sig.length;
    }
    while (offset + 8 <= bytes.length) {
      final length = (bytes[offset] << 24) | (bytes[offset + 1] << 16) | (bytes[offset + 2] << 8) | bytes[offset + 3];
      if (length < 0) return null;
      final typeStart = offset + 4;
      final dataStart = offset + 8;
      final dataEnd = dataStart + length;
      if (dataStart > bytes.length) return null;
      final safeEnd = dataEnd > bytes.length ? bytes.length : dataEnd;
      final type = String.fromCharCodes(bytes.sublist(typeStart, typeStart + 4));
      final chunk = Uint8List.sublistView(bytes, dataStart, safeEnd);
      if (type == 'roUd' || type == 'roud' || type == 'ROUD') {
        if (chunk.isNotEmpty) return chunk;
      }
      if (chunk.length > 3) {
        if (chunk[0] == 0x23 && chunk[1] == 0x45 && chunk[2] == 0x58 && chunk[3] == 0x54) {
          return chunk; // '#EXT'
        }
        if (chunk[0] == 0x47) return chunk; // TS sync byte
      }
      offset = dataEnd + 4; // + CRC
      if (length == 0) break;
    }
    return null;
  }

  /// 把 roUd 载荷对齐成合法 TS：从头部 4 字节内找到 0x47 且剩余长度是 188 的整数倍处开始
  static Uint8List normalizeTsPayload(Uint8List payload) {
    if (payload.isEmpty) return payload;
    if (payload[0] == 0x23) return payload; // '#EXT' 文本清单，不做 TS 对齐
    for (var i = 0; i < 4 && i < payload.length; i++) {
      if (payload[i] == 0x47 && (payload.length - i) % 188 == 0) {
        return Uint8List.sublistView(payload, i);
      }
    }
    return payload;
  }

  static bool _looksLikePlaylist(Uint8List payload) {
    if (payload.length < 7) return false;
    final head = ascii.decode(payload.sublist(0, payload.length < 64 ? payload.length : 64), allowInvalid: true);
    return head.contains('#EXTM3U');
  }

  /// 复用的下载客户端：旧实现每取一个分片就 new HttpClient() 并 close(force:true)，
  /// 46 个分片 = 46 次 TCP+TLS 握手，是 95 秒耗时的另一半原因。
  static HttpClient? _sharedClient;
  static HttpClient get _sharedHttpClient => _sharedClient ??= (HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 20)
    ..maxConnectionsPerHost = segmentConcurrency);

  static Future<Uint8List?> _fetchBytes(String url, Map<String, String> headers) async {
    final client = _sharedHttpClient;
    try {
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.hasScheme) return null;
      final req = await client.getUrl(uri).timeout(_perRequestTimeout);
      headers.forEach((k, v) => req.headers.set(k, v));
      if (req.headers.value(HttpHeaders.userAgentHeader) == null) {
        req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36');
      }
      final resp = await req.close().timeout(_perRequestTimeout);
      if (resp.statusCode >= 400) {
        await resp.drain<void>().catchError((_) {});
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(_perRequestTimeout)) {
        builder.add(chunk);
        if (builder.length > _maxBytes) break;
      }
      return builder.takeBytes();
    } catch (e) {
      debugPrint('[PngHlsUnwrapper] fetch 失败: $e');
      return null;
    }
  }

  /// 把 PNG 伪装 HLS 落地成本地 TS 文件，返回本地路径；失败返回 null
  static Future<String?> localizeToTs({
    required String url,
    required Map<String, String> headers,
  }) async {
    final key = _cacheKey(url);
    final cached = _cache[key];
    if (cached != null && File(cached).existsSync()) return cached;

    final first = await _fetchBytes(url, headers);
    if (first == null) return null;
    final firstPayload = extractPayload(first);
    if (firstPayload == null) {
      _log('no roUd payload url=$url');
      return null;
    }

    final List<String> segmentUrls;
    if (_looksLikePlaylist(firstPayload)) {
      final text = utf8.decode(firstPayload, allowMalformed: true);
      segmentUrls = _parseSegmentUrls(text, baseUrl: url);
      if (segmentUrls.isEmpty) return null;
    } else {
      segmentUrls = <String>[url];
    }

    final dir = await getTemporaryDirectory();
    final target = File('${dir.path}${Platform.pathSeparator}rou_$key.ts');
    return _assembleSegments(
      segments: segmentUrls,
      headers: headers,
      target: target,
      label: 'inline',
      cacheKeyIn: key,
      // 只有「单个 PNG 就是整段 TS」时才能复用首次响应；清单响应本身不是分片
      prefetchedFirst: segmentUrls.length == 1 ? first : null,
    );
  }

  static Future<String?> _assembleFromPlaylist(
    String playlistText, {
    required String baseUrl,
    required Map<String, String> headers,
    required String cacheKey,
  }) async {
    final segments = _parseSegmentUrls(playlistText, baseUrl: baseUrl);
    if (segments.isEmpty) return null;
    final dir = await getTemporaryDirectory();
    final target = File('${dir.path}${Platform.pathSeparator}rou_$cacheKey.ts');
    return _assembleSegments(
      segments: segments,
      headers: headers,
      target: target,
      label: 'local playlist',
      cacheKeyIn: cacheKey,
    );
  }

  /// 有界并发下载全部分片并按原顺序拼成一个本地 .ts
  ///
  /// 实测（1.1.8 设备日志）：46 段 / 39.7MB 逐段串行 + 每段新建 HttpClient 耗时
  /// 95 秒（12:45:45 → 12:47:20），40 段也要 90 秒，期间播放器一直卡在
  /// 「正在解析线路...」，用户当成卡死。改为 [segmentConcurrency] 路并发 +
  /// 复用连接 + 每段失败重试一次，并把进度写进 [PngHls] 日志（每 10 段一条）。
  /// 顺序必须严格按 index 落盘：TS 分片错位会让后续包边界全错。
  static Future<String?> _assembleSegments({
    required List<String> segments,
    required Map<String, String> headers,
    required File target,
    required String label,
    required String cacheKeyIn,
    Uint8List? prefetchedFirst,
    Future<Uint8List?> Function(String url, Map<String, String> headers)? fetcher,
  }) async {
    final fetch = fetcher ?? _fetchBytes;
    final total = segments.length > _maxSegments ? _maxSegments : segments.length;
    if (total <= 0) return null;
    final payloads = List<Uint8List?>.filled(total, null);
    var failedAt = -1;
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (failedAt >= 0) return;
        final i = nextIndex++;
        if (i >= total) return;
        Uint8List? bytes;
        if (i == 0 && prefetchedFirst != null) {
          bytes = prefetchedFirst;
        } else {
          bytes = await fetch(segments[i], headers);
          bytes ??= await fetch(segments[i], headers);
        }
        if (bytes == null) {
          if (failedAt < 0) failedAt = i;
          return;
        }
        // 实测真实源：roUd 载荷 = 1 字节前缀 + N×188 的 TS 包（0x47 在下标 1）；
        // 直接把前缀写进文件会让后续每个分片的包边界错位，播放器只能放开头几秒。
        payloads[i] = normalizeTsPayload(extractPayload(bytes) ?? bytes);
      }
    }

    final workers = <Future<void>>[];
    for (var w = 0; w < segmentConcurrency && w < total; w++) {
      workers.add(worker());
    }
    await Future.wait(workers);
    if (failedAt >= 0) {
      _log('$label seg fail idx=$failedAt/$total');
      try {
        if (target.existsSync()) target.deleteSync();
      } catch (_) {}
      return null;
    }

    final sink = target.openWrite();
    var written = 0;
    try {
      for (var i = 0; i < total; i++) {
        final payload = payloads[i]!;
        sink.add(payload);
        written += payload.length;
        if ((i + 1) % 10 == 0 || i + 1 == total) {
          _log('$label progress ${i + 1}/$total bytes=$written');
        }
        if (written > _maxBytes) break;
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (written == 0) return null;
    _cache[cacheKeyIn] = target.path;
    _log('$label done segments=$total bytes=$written path=${target.path}');
    return target.path;
  }

  /// 单测入口：用注入的 fetcher 验证并发度、顺序与失败清理
  @visibleForTesting
  static Future<String?> assembleSegmentsForTest({
    required List<String> segments,
    required Map<String, String> headers,
    required File target,
    required Future<Uint8List?> Function(String url, Map<String, String> headers) fetcher,
  }) {
    return _assembleSegments(
      segments: segments,
      headers: headers,
      target: target,
      label: 'test',
      cacheKeyIn: 'test-assemble',
      fetcher: fetcher,
    );
  }

  static List<String> _parseSegmentUrls(String playlist, {required String baseUrl}) {
    final base = Uri.tryParse(baseUrl);
    final out = <String>[];
    String? variantUri;
    final lines = const LineSplitter().convert(playlist);
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) {
        if (line.toUpperCase().startsWith('#EXT-X-STREAM-INF')) variantUri = '__variant__';
        continue;
      }
      if (variantUri == '__variant__') {
        variantUri = line;
        break; // 先取第一个码率的子清单
      }
    }
    final targetList = variantUri != null && variantUri != '__variant__' ? variantUri : null;
    if (targetList != null && base != null) {
      // 子清单需要再拉一次，交给上层循环（这里直接返回单条，后续会被当作分片处理会失败，故不采用）
      return <String>[base.resolve(targetList).toString()];
    }
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final resolved = base != null ? base.resolve(line).toString() : line;
      out.add(resolved);
    }
    return out;
  }

  static String _cacheKey(String url) {
    final digest = md5.convert(utf8.encode(url));
    return digest.toString().substring(0, 16);
  }

  static void clearCache() => _cache.clear();

  /// 当前播放地址是否指向 PngHls 回环清单代理（http://127.0.0.1:<port>/<token>/index.m3u8）
  static bool isStreamProxyPlaylistUrl(String? url) {
    final s = (url ?? '').trim();
    if (s.isEmpty) return false;
    final uri = Uri.tryParse(s);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return (host == '127.0.0.1' || host == 'localhost') && uri.path.endsWith('/index.m3u8');
  }

  /// 播放端关键事件（完成/报错）写入 [PngHls] 日志，便于 MCP 取证
  static void logEvent(String message) => _log(message);
}

class _PngStreamSession {
  _PngStreamSession({
    required this.segments,
    required this.headers,
    required this.cacheKey,
    required this.playlistText,
  });

  /// 预取窗口：设备实测单段拉取 2.7~3.3 秒，按需单段取会"播完第 0 段（~8s）就等不到下一段"。
  /// 播放器每取一段，就把它后面 [prefetchAhead] 段排进后台并发队列（6 路），提前解好落盘。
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

  /// 把 idx 之后的窗口排进预取队列（线程安全：单 isolate 内同步调度）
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
    // 完成后立刻从 _pending 移除：字节已落盘（rou_seg_<token>_<i>.ts），避免 60 段 × ~1MB 常驻内存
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
      var raw = await PngHlsUnwrapper._fetchBytes(url, headers);
      raw ??= await PngHlsUnwrapper._fetchBytes(url, headers);
      if (raw == null) return null;
      // 只取 roUd 载荷并把 1 字节前缀剥成 188 对齐的纯 TS（不带 PNG IEND 尾巴）
      final payload = PngHlsUnwrapper.normalizeTsPayload(
        PngHlsUnwrapper.extractPayload(raw) ?? raw,
      );
      if (payload.isEmpty) return null;
      final out = payload;
      try {
        if (cacheFile != null) {
          await cacheFile.writeAsBytes(out, flush: false);
        }
      } catch (_) {}
      return out;
    } catch (_) {
      return null;
    }
  }
}
