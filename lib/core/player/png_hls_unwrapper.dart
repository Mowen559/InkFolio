import 'dart:async';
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

  static Future<Uint8List?> _fetchBytes(String url, Map<String, String> headers) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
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
    } finally {
      client.close(force: true);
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
    final sink = target.openWrite();
    var written = 0;
    try {
      for (var i = 0; i < segmentUrls.length && i < _maxSegments; i++) {
        final segUrl = segmentUrls[i];
        final bytes = (i == 0 && segmentUrls.length == 1) ? first : await _fetchBytes(segUrl, headers);
        if (bytes == null) return null;
        final rawPayload = extractPayload(bytes) ?? bytes;
        // 实测真实源：roUd 载荷 = 1 字节前缀 + N×188 的 TS 包（0x47 在下标 1）；
        // 直接把前缀写进文件会让后续每个分片的包边界错位，播放器只能放开头几秒。
        final payload = normalizeTsPayload(rawPayload);
        sink.add(payload);
        written += payload.length;
        if (written > _maxBytes) break;
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (written == 0) return null;
    _cache[key] = target.path;
    _log('inline done segments=${segmentUrls.length} bytes=$written path=${target.path}');
    return target.path;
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
    final sink = target.openWrite();
    var written = 0;
    try {
      for (var i = 0; i < segments.length && i < _maxSegments; i++) {
        final bytes = await _fetchBytes(segments[i], headers);
        if (bytes == null) return null;
        final rawPayload = extractPayload(bytes) ?? bytes;
        final payload = normalizeTsPayload(rawPayload);
        sink.add(payload);
        written += payload.length;
        if (written > _maxBytes) break;
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (written == 0) return null;
    _cache[cacheKey] = target.path;
    _log('local playlist done segments=${segments.length} bytes=$written path=${target.path}');
    return target.path;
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
}
