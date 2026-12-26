import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../toolkits/tvbox_config_decryptor.dart';
import 'unified_import_detector.dart';
import 'unified_import_models.dart';

/// 异步只读探测 HTTP(S) 链接内容（自动解包 TVBox 加密/隐写订阅、M3U、弹幕 API、DSL 与规则）。
class UnifiedUrlProbe {
  UnifiedUrlProbe._();

  static const int maxProbeBytes = 2 * 1024 * 1024;
  static const Duration probeTimeout = Duration(seconds: 4);

  @visibleForTesting
  static Future<UnifiedImportPlan?> Function(String url)? debugProbeOverride;

  /// 探测远程 URL 并返回升级后的 [UnifiedImportPlan]；超时/失败/无明显特征时返回 `null`。
  static Future<UnifiedImportPlan?> probe(
    String rawUrl, {
    Dio? dioOverride,
    CancelToken? cancelToken,
  }) async {
    final url = rawUrl.trim();
    final lower = url.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return null;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return null;

    final override = debugProbeOverride;
    if (override != null) {
      return override(url);
    }

    final dio = dioOverride ??
        Dio(BaseOptions(
          connectTimeout: probeTimeout,
          receiveTimeout: probeTimeout,
          sendTimeout: probeTimeout,
          followRedirects: true,
          maxRedirects: 4,
          validateStatus: (code) => code != null && code < 500,
          headers: const {'User-Agent': 'okhttp/4.12.0'},
        ));

    try {
      final resp = await dio.get<List<int>>(
        url,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.bytes),
      );
      final status = resp.statusCode ?? 0;
      if (status == 401 && (lower.contains('danmu') || lower.contains('dandan') || lower.contains('/api/v2'))) {
        return UnifiedImportPlan(
          kind: UnifiedImportKind.danmakuApi,
          confidence: ImportConfidence.medium,
          title: uri.host,
          summary: '弹幕接口（需要有效 Token）',
          allowedOverrides: UnifiedImportDetector.urlOverrides,
          rawText: url,
        );
      }
      if (status < 200 || status >= 300) return null;

      final rawBytes = resp.data;
      if (rawBytes == null || rawBytes.isEmpty) return null;
      final capped = rawBytes.length > maxProbeBytes
          ? rawBytes.sublist(0, maxProbeBytes)
          : rawBytes;
      final bytes = Uint8List.fromList(capped);
      final rawText = utf8.decode(bytes, allowMalformed: true);
      return classifyResponseBody(url, rawText, rawBytes: bytes);
    } catch (_) {
      return null;
    }
  }

  /// 纯函数分类远程响应体（复用 `TvBoxConfigDecryptor` 支持明文、`**Base64`、图片尾隐写、AES）。
  static UnifiedImportPlan? classifyResponseBody(
    String url,
    String rawText, {
    List<int>? rawBytes,
  }) {
    final host = Uri.tryParse(url)?.host ?? url;
    final decrypted = TvBoxConfigDecryptor.decryptToJsonText(rawText, rawBytes: rawBytes);
    if (decrypted.isEmpty) return null;

    if (decrypted.contains('#EXTM3U') || decrypted.contains(',#genre#')) {
      return UnifiedImportPlan(
        kind: UnifiedImportKind.livePlaylist,
        confidence: ImportConfidence.high,
        title: host,
        summary: '直播订阅链接 · 自动识别',
        rawText: url,
      );
    }

    final jsonPlan = UnifiedImportDetector.inspectText(decrypted);
    if (jsonPlan != null && jsonPlan.confidence == ImportConfidence.high) {
      if (jsonPlan.kind == UnifiedImportKind.tvboxConfig) {
        final encrypted = !rawText.trimLeft().startsWith('{');
        return UnifiedImportPlan(
          kind: UnifiedImportKind.tvboxConfig,
          confidence: ImportConfidence.high,
          title: host,
          summary: encrypted
              ? '${jsonPlan.summary}（已自动解密识别）'
              : jsonPlan.summary,
          rawText: url,
        );
      }
      if (jsonPlan.kind == UnifiedImportKind.dslApp ||
          jsonPlan.kind == UnifiedImportKind.capabilityBase ||
          jsonPlan.kind == UnifiedImportKind.ruleCommand ||
          jsonPlan.kind == UnifiedImportKind.skinPackage) {
        return UnifiedImportPlan(
          kind: jsonPlan.kind,
          confidence: ImportConfidence.high,
          title: jsonPlan.title == '粘贴 JSON' ? host : jsonPlan.title,
          summary: jsonPlan.summary,
          rawText: url,
        );
      }
    }

    try {
      final decoded = jsonDecode(decrypted);
      if (decoded is Map && decoded.containsKey('animes')) {
        return UnifiedImportPlan(
          kind: UnifiedImportKind.danmakuApi,
          confidence: ImportConfidence.high,
          title: host,
          summary: '弹幕接口（LogVar / DDP 兼容）',
          rawText: url,
        );
      }
    } catch (_) {}

    return null;
  }
}
