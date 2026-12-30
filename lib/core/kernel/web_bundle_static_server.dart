import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'web_bundle_manifest.dart';

/// 仅供 `webBundle` 编译前端包使用的本机环回（`127.0.0.1`）随机前缀静态 HTTP 服务器
class WebBundleStaticServer {
  WebBundleStaticServer._();
  static final WebBundleStaticServer instance = WebBundleStaticServer._();

  static const String cspHeader =
      "default-src 'self' data: blob:; "
      "script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'; "
      "style-src 'self' 'unsafe-inline'; "
      "img-src 'self' data: blob: https:; "
      "media-src 'self' data: blob: https: http:; "
      "font-src 'self' data:; "
      "connect-src 'self'";

  static const Map<String, String> _mimeTypes = {
    '.html': 'text/html; charset=utf-8',
    '.htm': 'text/html; charset=utf-8',
    '.js': 'application/javascript; charset=utf-8',
    '.mjs': 'application/javascript; charset=utf-8',
    '.css': 'text/css; charset=utf-8',
    '.json': 'application/json; charset=utf-8',
    '.svg': 'image/svg+xml',
    '.png': 'image/png',
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.webp': 'image/webp',
    '.gif': 'image/gif',
    '.mp4': 'video/mp4',
    '.m4v': 'video/mp4',
    '.webm': 'video/webm',
    '.mov': 'video/quicktime',
    '.ogv': 'video/ogg',
    '.wasm': 'application/wasm',
    '.woff2': 'font/woff2',
    '.txt': 'text/plain; charset=utf-8',
  };

  HttpServer? _server;
  final Map<String, String> _tokenToRoot = {};
  final Map<String, String> _rootToToken = {};

  int? get port => _server?.port;

  static String _randomToken() {
    final rng = Random.secure();
    return List.generate(16, (_) => rng.nextInt(16).toRadixString(16)).join();
  }

  Future<void> _ensureStarted() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handleRequest);
  }

  /// 注册静态包目录并返回受随机 token 保护的本机环回入口 URL
  Future<String> mountBundle({
    required Directory rootDir,
    String entryHtml = 'index.html',
  }) async {
    final cleanEntryErr = WebBundleManifest.validateRelativePath(entryHtml);
    if (cleanEntryErr != null) throw FormatException(cleanEntryErr);
    await _ensureStarted();
    final canonicalRoot = await rootDir.resolveSymbolicLinks();
    final token = _rootToToken.putIfAbsent(canonicalRoot, () {
      final t = _randomToken();
      _tokenToRoot[t] = canonicalRoot;
      return t;
    });
    final cleanEntry = entryHtml.replaceAll('\\', '/');
    return 'http://127.0.0.1:${_server!.port}/bundle/$token/$cleanEntry';
  }

  /// 卸载指定目录的静态服务 Token 映射（覆盖升级或卸载前端包时调用）
  Future<void> unmountBundle(Directory rootDir) async {
    String key;
    try {
      key = await rootDir.resolveSymbolicLinks();
    } catch (_) {
      key = p.normalize(rootDir.path);
    }
    final token = _rootToToken.remove(key);
    if (token != null) {
      _tokenToRoot.remove(token);
    }
    final normKey = p.normalize(rootDir.path);
    if (normKey != key) {
      final normToken = _rootToToken.remove(normKey);
      if (normToken != null) _tokenToRoot.remove(normToken);
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final segs = req.uri.pathSegments;
      if (segs.length < 3 || segs[0] != 'bundle') {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      final token = segs[1];
      final rootPath = _tokenToRoot[token];
      if (rootPath == null) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      final relPath = segs.sublist(2).join('/');
      if (WebBundleManifest.validateRelativePath(relPath) != null) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      final targetFile = File(p.join(rootPath, relPath.replaceAll('/', Platform.pathSeparator)));
      if (!await targetFile.exists()) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      final resolved = await targetFile.resolveSymbolicLinks();
      if (!p.isWithin(rootPath, resolved) && resolved != rootPath) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      final ext = p.extension(resolved).toLowerCase();
      final totalLen = await targetFile.length();
      req.response.headers.set('Content-Type', _mimeTypes[ext] ?? 'application/octet-stream');
      req.response.headers.set('Content-Security-Policy', cspHeader);
      req.response.headers.set('X-Content-Type-Options', 'nosniff');
      req.response.headers.set('Accept-Ranges', 'bytes');
      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      final parsedRange = parseByteRange(rangeHeader, totalLen);
      if (parsedRange != null) {
        if (!parsedRange.satisfiable) {
          req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          req.response.headers.set('Content-Range', 'bytes */$totalLen');
          await req.response.close();
          return;
        }
        final start = parsedRange.start;
        final end = parsedRange.end;
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set('Content-Range', 'bytes $start-$end/$totalLen');
        req.response.headers.contentLength = end - start + 1;
        await req.response.addStream(targetFile.openRead(start, end + 1));
        await req.response.close();
        return;
      }
      req.response.headers.contentLength = totalLen;
      await req.response.addStream(targetFile.openRead());
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  /// 解析标准单区间 HTTP `Range: bytes=...` 请求头；非法或多区间返回 `null`（回退 200 全量）
  @visibleForTesting
  static ({bool satisfiable, int start, int end})? parseByteRange(
    String? header,
    int totalLength,
  ) {
    if (header == null || totalLength <= 0) return null;
    final clean = header.trim().toLowerCase();
    if (!clean.startsWith('bytes=') || clean.contains(',')) return null;
    final spec = clean.substring(6).trim();
    final dashIdx = spec.indexOf('-');
    if (dashIdx < 0) return null;
    final startStr = spec.substring(0, dashIdx).trim();
    final endStr = spec.substring(dashIdx + 1).trim();
    if (startStr.isEmpty && endStr.isEmpty) return null;
    if (startStr.isEmpty) {
      final suffix = int.tryParse(endStr);
      if (suffix == null || suffix <= 0) return (satisfiable: false, start: -1, end: -1);
      final start = (totalLength - suffix).clamp(0, totalLength - 1);
      return (satisfiable: true, start: start, end: totalLength - 1);
    }
    final start = int.tryParse(startStr);
    if (start == null || start < 0 || start >= totalLength) {
      return (satisfiable: false, start: -1, end: -1);
    }
    if (endStr.isEmpty) {
      return (satisfiable: true, start: start, end: totalLength - 1);
    }
    final rawEnd = int.tryParse(endStr);
    if (rawEnd == null || rawEnd < start) {
      return (satisfiable: false, start: -1, end: -1);
    }
    return (satisfiable: true, start: start, end: rawEnd >= totalLength ? totalLength - 1 : rawEnd);
  }

  @visibleForTesting
  Future<void> stopForTest() async {
    _tokenToRoot.clear();
    _rootToToken.clear();
    await _server?.close(force: true);
    _server = null;
  }
}
