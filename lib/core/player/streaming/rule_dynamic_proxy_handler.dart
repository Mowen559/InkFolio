import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../../domain/models/rule.dart';
import '../../engine/hiker_isolate_runner.dart';
import 'rule_dynamic_proxy_registry.dart';

typedef RuleProxyScriptEvaluator = Future<String> Function({
  required RuleDynamicProxyEntry entry,
  required Map<String, String> params,
  required String requestUrl,
});

/// 规则 `startProxyServer(proxyJS)` 动态代理 HTTP 请求处理器（`/proxy-js/<token>`）
///
/// 对齐海阔 V8.81 `DlanWebController.java` 契约：
/// - 注入 `MY_PARAMS`（查询参数 Map）与 `MY_URL`（完整路径+查询串）并执行 `proxyJS`；
/// - 兼容纯字符串响应体（`#EXTM3U` 自动设 MIME）、`{ statusCode, headers, body }` 结构化对象、
///   `bodyBase64` / `isBase64` 二进制载荷，以及受沙箱目录白名单保护的 `Location: file://...` 流式响应（支持 `Range`）。
class RuleDynamicProxyHandler {
  RuleDynamicProxyHandler._();

  static const Duration _evalTimeout = Duration(seconds: 10);
  static const Set<String> _blockedHeaders = {
    'content-length',
    'transfer-encoding',
    'connection',
    'keep-alive',
    'host',
  };

  @visibleForTesting
  static RuleProxyScriptEvaluator? evaluatorOverride;

  @visibleForTesting
  static List<String>? allowedFileRootsOverride;

  static Future<void> handleRequest(HttpRequest request) async {
    final res = request.response;
    res.headers.set('Access-Control-Allow-Origin', '*');

    final segs = request.uri.pathSegments;
    if (segs.length < 2 || segs[0] != 'proxy-js' || segs[1].isEmpty) {
      res.statusCode = HttpStatus.notFound;
      res.write('Missing proxy token');
      await res.close();
      return;
    }

    final token = segs[1];
    final entry = RuleDynamicProxyRegistry.instance.lookup(token);
    if (entry == null) {
      res.statusCode = HttpStatus.notFound;
      res.write('Unknown or expired proxy token');
      await res.close();
      return;
    }

    final params = <String, String>{
      for (final e in request.uri.queryParameters.entries) e.key: e.value,
    };
    final reqUrl = request.uri.toString();

    String rawResult;
    try {
      final evaluator = evaluatorOverride ?? _defaultEvaluate;
      rawResult = await evaluator(
        entry: entry,
        params: params,
        requestUrl: reqUrl,
      ).timeout(_evalTimeout);
    } on TimeoutException {
      res.statusCode = HttpStatus.gatewayTimeout;
      res.write('Proxy script timeout');
      await res.close();
      return;
    } catch (e) {
      debugPrint('[RuleDynamicProxyHandler] proxyJS 执行失败(${entry.ruleTitle}): $e');
      res.statusCode = HttpStatus.internalServerError;
      res.write('Proxy script error');
      await res.close();
      return;
    }

    await _writeProxyResult(request, rawResult);
  }

  static Future<String> _defaultEvaluate({
    required RuleDynamicProxyEntry entry,
    required Map<String, String> params,
    required String requestUrl,
  }) async {
    final targetRule = entry.rule ??
        HikerRule(
          id: 'proxy_${entry.token}',
          title: entry.ruleTitle.isNotEmpty ? entry.ruleTitle : 'dynamic_proxy',
          url: 'hiker://empty',
          type: 'home',
        );
    final wrappedJs = '''js:
var MY_PARAMS = ${jsonEncode(params)};
var MY_URL = ${jsonEncode(requestUrl)};
var __proxyOut = (function() {
  ${entry.proxyJs}
})();
var __serialized = (__proxyOut != null && typeof __proxyOut === 'object')
  ? JSON.stringify(__proxyOut)
  : (__proxyOut == null ? '' : String(__proxyOut));
setResult([{ title: '__dc_proxy__', desc: '', url: 'hiker://empty', extra: { raw: __serialized } }]);
''';
    final items = await HikerIsolateRunner.execute(
      rule: targetRule,
      currentUrl: requestUrl,
      codeToExecute: wrappedJs,
      myType: 'home',
      timeout: _evalTimeout,
    );
    if (items.isEmpty) return '';
    return items.first.extra['raw']?.toString() ?? items.first.desc ?? '';
  }

  static Future<void> _writeProxyResult(
    HttpRequest request,
    String rawResult,
  ) async {
    final res = request.response;
    final trimmed = rawResult.trim();
    Map<String, dynamic>? structured;
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map<String, dynamic>) {
          final hasProxyKeys = decoded.containsKey('statusCode') ||
              decoded.containsKey('headers') ||
              decoded.containsKey('body') ||
              decoded.containsKey('bodyBase64');
          if (hasProxyKeys) structured = decoded;
        }
      } catch (_) {}
    }

    if (structured == null) {
      res.statusCode = HttpStatus.ok;
      res.headers.set(
        HttpHeaders.contentTypeHeader,
        trimmed.startsWith('#EXTM3U')
            ? 'application/vnd.apple.mpegurl; charset=utf-8'
            : 'text/plain; charset=utf-8',
      );
      res.write(rawResult);
      await res.close();
      return;
    }

    final statusRaw = structured['statusCode'];
    final statusCode = statusRaw is num && statusRaw >= 100 && statusRaw <= 599
        ? statusRaw.toInt()
        : HttpStatus.ok;
    String? fileLocation;

    final hdrs = structured['headers'];
    if (hdrs is Map) {
      hdrs.forEach((k, v) {
        final key = k.toString().trim();
        final lower = key.toLowerCase();
        if (key.isEmpty || v == null || _blockedHeaders.contains(lower)) return;
        final val = v.toString();
        if (lower == 'location' && val.toLowerCase().startsWith('file://')) {
          fileLocation = val;
          return;
        }
        try {
          res.headers.set(key, val);
        } catch (_) {}
      });
    }

    if (fileLocation != null) {
      await _serveSandboxedFile(request, fileLocation!);
      return;
    }

    res.statusCode = statusCode;
    final bodyBase64 = structured['bodyBase64']?.toString();
    final isBase64 = structured['isBase64'] == true;
    final body = structured['body']?.toString() ?? '';

    try {
      if (bodyBase64 != null && bodyBase64.isNotEmpty) {
        res.add(base64Decode(bodyBase64));
      } else if (isBase64 && body.isNotEmpty) {
        res.add(base64Decode(body));
      } else if (body.isNotEmpty) {
        res.write(body);
      }
    } on FormatException {
      res.statusCode = HttpStatus.badRequest;
      res.write('Invalid base64 payload');
    }
    await res.close();
  }

  static Future<List<String>> _resolveAllowedRoots() async {
    if (allowedFileRootsOverride != null) return allowedFileRootsOverride!;
    final roots = <String>{Directory.systemTemp.path};
    try {
      roots.add((await getTemporaryDirectory()).path);
    } catch (_) {}
    try {
      roots.add((await getApplicationSupportDirectory()).path);
    } catch (_) {}
    try {
      roots.add((await getApplicationDocumentsDirectory()).path);
    } catch (_) {}
    return roots.toList();
  }

  static bool _isWithinAllowedRoots(String canonicalPath, List<String> roots) {
    final normTarget = p.normalize(canonicalPath).toLowerCase();
    for (final root in roots) {
      if (root.trim().isEmpty) continue;
      String canonRoot;
      try {
        canonRoot = Directory(root).resolveSymbolicLinksSync();
      } catch (_) {
        canonRoot = p.normalize(p.absolute(root));
      }
      final normRoot = p.normalize(canonRoot).toLowerCase();
      if (normTarget == normRoot || p.isWithin(normRoot, normTarget)) {
        return true;
      }
    }
    return false;
  }

  static Future<void> _serveSandboxedFile(
    HttpRequest request,
    String fileUriStr,
  ) async {
    final res = request.response;
    final uri = Uri.tryParse(fileUriStr);
    if (uri == null || uri.scheme.toLowerCase() != 'file') {
      res.statusCode = HttpStatus.forbidden;
      res.write('Invalid file location');
      await res.close();
      return;
    }
    File file;
    String canonical;
    try {
      file = File.fromUri(uri);
      if (!await file.exists()) {
        res.statusCode = HttpStatus.notFound;
        res.write('File not found');
        await res.close();
        return;
      }
      canonical = await file.resolveSymbolicLinks();
    } catch (_) {
      res.statusCode = HttpStatus.forbidden;
      res.write('Forbidden file path');
      await res.close();
      return;
    }

    final allowedRoots = await _resolveAllowedRoots();
    if (!_isWithinAllowedRoots(canonical, allowedRoots)) {
      res.statusCode = HttpStatus.forbidden;
      res.write('File access outside sandbox denied');
      await res.close();
      return;
    }

    final safeFile = File(canonical);
    final total = await safeFile.length();
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    final match = rangeHeader != null
        ? RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(rangeHeader.trim())
        : null;

    if (match != null && total > 0) {
      final start = int.tryParse(match.group(1) ?? '') ?? 0;
      final endRaw = int.tryParse(match.group(2) ?? '');
      final end = (endRaw != null && endRaw < total ? endRaw : total - 1);
      if (start < 0 || start >= total || start > end) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await res.close();
        return;
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
      res.contentLength = end - start + 1;
      await res.addStream(safeFile.openRead(start, end + 1));
    } else {
      res.statusCode = HttpStatus.ok;
      res.contentLength = total;
      await res.addStream(safeFile.openRead());
    }
    await res.close();
  }
}
