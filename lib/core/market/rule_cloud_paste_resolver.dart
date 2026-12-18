import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';

/// 云剪贴板（PasteMe / cmd.im / NetCut / TextDB）抓取与 Base64/HTML 安全解码器
class RuleCloudPasteResolver {
  RuleCloudPasteResolver._();

  static const int _cacheTtlMs = 60000;
  static const int _maxCacheEntries = 16;
  static final Map<String, ({String content, int expiresAtMs})> _pasteCache = {};
  static final Map<String, Future<String?>> _inFlightFetches = {};

  @visibleForTesting
  static Future<HttpTextFetchResult> Function(String url)? testFetcher;

  @visibleForTesting
  static void clearCacheForTest() {
    _pasteCache.clear();
    _inFlightFetches.clear();
  }

  static Future<HttpTextFetchResult> _fetchTextDetailed(
    String url, {
    Map<String, dynamic>? headers,
    int timeoutMs = 8000,
  }) {
    if (testFetcher != null) return testFetcher!(url);
    return AppHttpClient.instance.fetchTextDetailed(
      url,
      headers: headers,
      timeoutMs: timeoutMs,
    );
  }

  static Future<({String? content, String? err})> _raceTasks(
    List<Future<({String? content, String? err})> Function()> builders,
  ) async {
    if (builders.isEmpty) return (content: null, err: null);
    final completer = Completer<({String? content, String? err})>();
    var remaining = builders.length;
    String? firstErr;
    for (final build in builders) {
      build().then((res) {
        if (completer.isCompleted) return;
        if (res.content != null && res.content!.isNotEmpty) {
          completer.complete((content: res.content, err: null));
          return;
        }
        firstErr ??= res.err;
        remaining--;
        if (remaining == 0) {
          completer.complete((content: null, err: firstErr));
        }
      }).catchError((e) {
        if (completer.isCompleted) return;
        firstErr ??= '$e';
        remaining--;
        if (remaining == 0) {
          completer.complete((content: null, err: firstErr));
        }
      });
    }
    return completer.future;
  }

  static final RegExp pasteMeReg = RegExp(
    r'(?:https?:\/\/pasteme(?:\.tyrantg\.com|\.cn|\.net)?\/|云6[o0]+le\/)([a-zA-Z0-9_\-\/@]{1,128})',
    caseSensitive: false,
  );

  static final RegExp cmdImReg = RegExp(
    r'(?:https?:\/\/(?:www\.)?cmd\.im\/|云5[o0]+le\/)([a-zA-Z0-9_\-\/]{1,128})',
    caseSensitive: false,
  );

  static final RegExp netCutReg = RegExp(
    r'(?:https?:\/\/(?:www\.)?(?:netcut\.cn|textdb\.online)\/|(?:https?:\/\/)?云2[o0]+le\/(?:apidb\/)?|apidb\/)([a-zA-Z0-9_\-]{1,128})',
    caseSensitive: false,
  );

  static final RegExp anyCloudShortReg = RegExp(
    r'(?:https?:\/\/pasteme(?:\.tyrantg\.com|\.cn|\.net)?\/|云6[o0]+le\/)[a-zA-Z0-9_\-\/@]{2,128}'
    r'|(?:https?:\/\/(?:www\.)?cmd\.im\/|云5[o0]+le\/)[a-zA-Z0-9_\-\/]{2,128}'
    r'|(?:https?:\/\/(?:www\.)?(?:netcut\.cn|textdb\.online)\/|(?:https?:\/\/)?云2[o0]+le\/(?:apidb\/)?|(?:^|(?<=[\s\$]))apidb\/)[a-zA-Z0-9_\-]{2,128}',
    caseSensitive: false,
  );

  /// 抓取单个云剪贴板链接的原始内容（带并发竞速与短效内存去重缓存）
  static Future<String?> fetchCloudPasteContent(String segment) async {
    final text = segment.trim();
    if (text.isEmpty) return null;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cached = _pasteCache[text];
    if (cached != null) {
      if (cached.expiresAtMs > nowMs) return cached.content;
      _pasteCache.remove(text);
    }
    final inFlight = _inFlightFetches[text];
    if (inFlight != null) return inFlight;

    final future = _fetchCloudPasteUncached(text).then((val) {
      if (val != null && val.isNotEmpty) {
        if (_pasteCache.length >= _maxCacheEntries) {
          _pasteCache.remove(_pasteCache.keys.first);
        }
        _pasteCache[text] = (
          content: val,
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + _cacheTtlMs,
        );
      }
      return val;
    });
    _inFlightFetches[text] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightFetches[text], future)) {
        _inFlightFetches.remove(text);
      }
    }
  }

  static Future<String?> _fetchCloudPasteUncached(String text) async {
    // 1. PasteMe (云6oooole / 云60000le) — 双节点并发竞速
    final pasteMeMatch = pasteMeReg.firstMatch(text);
    if (pasteMeMatch != null) {
      final pathPart = pasteMeMatch.group(1)!;
      final segments = pathPart.split('/').where((s) => s.isNotEmpty).toList();
      final codeParamWithAt = segments.isNotEmpty ? segments.last : pathPart;
      final codeId = codeParamWithAt.split('@').first;
      String codeParam = codeParamWithAt;
      if (!codeParamWithAt.contains('@') && segments.length >= 2) {
        final pwd = segments[segments.length - 2];
        if (pwd != 'xxxxxx' && pwd != 'pasteme.tyrantg.com') {
          codeParam = '$codeId@$pwd';
        }
      }

      final candidates = [
        'https://pasteme.tyrantg.com/api/getContent/$codeParam',
        'https://pasteme.cn/api/getContent/$codeParam',
      ];
      final raced = await _raceTasks([
        for (final apiUrl in candidates)
          () async {
            debugPrint('[RuleCloudPasteResolver] 请求 PasteMe 云剪贴板: $apiUrl');
            final res = await _fetchTextDetailed(
              apiUrl,
              headers: const {
                'Accept': 'application/json, text/plain, */*',
                'Referer': 'https://pasteme.tyrantg.com/',
              },
              timeoutMs: 8000,
            );
            String? err;
            if (res.body.isNotEmpty) {
              try {
                final json = jsonDecode(res.body);
                if (json is Map && json['data'] != null) {
                  return (content: decodeHtmlEntities(json['data'].toString().trim()), err: null);
                }
                if (json is Map && json['message'] != null) {
                  err = json['message'].toString();
                }
              } catch (_) {
                err = 'HTTP ${res.statusCode ?? '?'} 非JSON响应';
              }
            }
            err ??= res.error ?? (res.statusCode != null ? 'HTTP ${res.statusCode}' : null);
            return (content: null, err: err);
          },
      ]);
      if (raced.content != null) return raced.content;
      final suffix = (raced.err != null && raced.err!.isNotEmpty) ? '（${raced.err}）' : '';
      throw Exception('无法从 PasteMe 云剪贴板获取有效规则内容$suffix');
    }

    // 2. cmd.im (云5oooole)
    final cmdImMatch = cmdImReg.firstMatch(text);
    if (cmdImMatch != null) {
      final pathPart = cmdImMatch.group(1)!;
      final segments = pathPart.split('/').where((s) => s.isNotEmpty).toList();
      final codeId = segments.isNotEmpty ? segments.last : pathPart;
      final apiUrl = 'https://cmd.im/$codeId';
      debugPrint('[RuleCloudPasteResolver] 请求 cmd.im 云剪贴板: $apiUrl');
      final res = await _fetchTextDetailed(
        apiUrl,
        headers: const {
          'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Referer': 'https://cmd.im/',
        },
        timeoutMs: 8000,
      );
      if (res.body.isNotEmpty) {
        final preMatch = RegExp(r'<pre[^>]*>([\s\S]*?)<\/pre>', caseSensitive: false).firstMatch(res.body);
        final boxMatch = RegExp(
          r'<div[^>]*class=["\x27][^"\x27]*\btest_box\b[^"\x27]*["\x27][^>]*>([\s\S]*?)<\/div>',
          caseSensitive: false,
        ).firstMatch(res.body);
        final textareaMatch = RegExp(r'<textarea[^>]*>([\s\S]*?)<\/textarea>', caseSensitive: false).firstMatch(res.body);
        final rawContent = preMatch?.group(1) ??
            boxMatch?.group(1) ??
            textareaMatch?.group(1) ??
            res.body;
        final decoded = decodeHtmlEntities(rawContent.trim());
        if (decoded.isNotEmpty) return decoded;
      }
      final suffix = (res.error != null && res.error!.isNotEmpty) ? '（${res.error}）' : '';
      throw Exception('无法从 cmd.im 获取有效规则内容$suffix');
    }

    // 3. NetCut / TextDB (云2oooole) — 双节点并发竞速
    final netCutMatch = netCutReg.firstMatch(text);
    if (netCutMatch != null) {
      final codeId = netCutMatch.group(1)!;
      debugPrint('[RuleCloudPasteResolver] 请求 NetCut/TextDB 云剪贴板: $codeId');

      final raced = await _raceTasks([
        () async {
          final res = await _fetchTextDetailed(
            'https://netcut.cn/api/note/data/?note_id=$codeId',
            timeoutMs: 8000,
          );
          if (res.body.isNotEmpty) {
            try {
              final json = jsonDecode(res.body);
              if (json is Map && json['data'] != null && json['data']['note_content'] != null) {
                return (content: decodeHtmlEntities(json['data']['note_content'].toString().trim()), err: null);
              }
            } catch (_) {}
          }
          return (content: null, err: res.error);
        },
        () async {
          final res = await _fetchTextDetailed(
            'https://textdb.online/$codeId',
            timeoutMs: 8000,
          );
          if (res.body.trim().length > 5 && !res.body.trimLeft().startsWith('<!DOCTYPE')) {
            return (content: decodeHtmlEntities(res.body.trim()), err: null);
          }
          return (content: null, err: res.error);
        },
      ]);
      if (raced.content != null) return raced.content;

      throw Exception('无法从 NetCut/TextDB 云剪贴板获取有效规则内容');
    }

    return null;
  }

  /// 提取云剪贴板原始文本（用于 @import= 子接口内部拉取原始 Base64 载荷）
  static Future<String> fetchCloudPasteRaw(String input) async {
    try {
      final fetched = await fetchCloudPasteContent(input);
      if (fetched != null && fetched.isNotEmpty) return fetched;
    } catch (_) {}
    return input.trim();
  }

  /// 安全 Base64 解码（支持 URL-Safe 变体、自动补齐 padding 与 UTF-8/Latin1 双轨解码）
  static String? safeDecodeBase64(String input) {
    final cleaned = input.replaceAll(RegExp(r'\s+'), '');
    if (cleaned.isEmpty) return null;
    try {
      String normalized = cleaned.replaceAll('-', '+').replaceAll('_', '/');
      while (normalized.length % 4 != 0) {
        normalized += '=';
      }
      final bytes = base64Decode(normalized);
      return utf8.decode(bytes);
    } catch (_) {
      try {
        String normalized = cleaned.replaceAll('-', '+').replaceAll('_', '/');
        while (normalized.length % 4 != 0) {
          normalized += '=';
        }
        return latin1.decode(base64Decode(normalized));
      } catch (_) {
        return null;
      }
    }
  }

  /// 解码云剪贴板网页 `<pre>` 中常见的 HTML 实体
  static String decodeHtmlEntities(String raw) {
    if (!raw.contains('&')) return raw;
    return raw
        .replaceAll('&quot;', '"')
        .replaceAll('&#34;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
  }
}
