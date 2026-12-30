import 'dart:convert';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import '../database/app_database.dart';
import 'dsl_crypto_transform_helper.dart';
import 'dsl_declarative_transforms.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_unified_control_flow.dart';

class DslPipelineOutcome {
  final dynamic data;
  final bool fromCache;
  final Map<String, dynamic>? authChallengeRequired;
  final String? failureDiagnostic;

  const DslPipelineOutcome({
    required this.data,
    this.fromCache = false,
    this.authChallengeRequired,
    this.failureDiagnostic,
  });
}

class DslCacheEntry {
  final dynamic data;
  final int timestampMs;
  const DslCacheEntry(this.data, this.timestampMs);
}

/// 纯数据计算步骤（Worker Isolate）与 SWR 持久化快照辅助（从 DslIsolateExecutor 拆出）
class DslIsolateComputeAndCache {
  DslIsolateComputeAndCache._();

  static Future<dynamic> evaluateComputeStepsInIsolate(
    Map<String, dynamic> payload,
  ) async {
    return Isolate.run(() {
      AppDatabase.markWorkerIsolate();
      dynamic current = payload['initialData'];
      final baseUrl = payload['baseUrl']?.toString() ?? '';
      final stepCtx = payload['stepCtx'] is Map
          ? Map<String, dynamic>.from(payload['stepCtx'] as Map)
          : const <String, dynamic>{};
      final steps = (payload['steps'] as List).cast<Map<String, dynamic>>();

      for (final step in steps) {
        final op = step['op']?.toString() ?? '';
        if (op == 'jsonExtract') {
          current = DslExpressionAndExtractors.runJsonExtract(current, step, baseUrl: baseUrl);
        } else if (op == 'htmlExtract') {
          current = DslExpressionAndExtractors.runHtmlExtract(
            current?.toString() ?? '',
            step,
            baseUrl: baseUrl,
          );
        } else if (op == 'regexExtract') {
          current = DslUnifiedControlFlow.runRegexExtract(current, step);
        } else if (op == 'parsePlaylists' && current is Map) {
          current = DslExpressionAndExtractors.runParsePlaylists(
            Map<String, dynamic>.from(current),
            step,
          );
        } else if (const {
          'md5',
          'sha256',
          'hmac',
          'base64',
          'aesEncrypt',
          'aesDecrypt',
        }.contains(op)) {
          current = DslExpressionAndExtractors.runCryptoStep(current, step);
        } else if (op == 'rsaSign') {
          current = DslCryptoTransformHelper.runRsaSign(current, step);
        } else if (op == 'mediaTransform') {
          current = DslCryptoTransformHelper.runMediaTransform(current, step);
        } else if (DslDeclarativeTransforms.isTransformOp(op)) {
          current = DslDeclarativeTransforms.runStep(current, step, stepCtx);
        }
      }
      return current;
    });
  }

  static bool hasMeaningfulContent(dynamic val) {
    if (val == null || val is bool || val is num) return false;
    if (val is String) return val.trim().isNotEmpty;
    if (val is List) return val.isNotEmpty;
    if (val is Map) return val.values.any(hasMeaningfulContent);
    return true;
  }

  static bool isEmptyOutput(dynamic data) {
    if (data == null) return true;
    if (data is Map &&
        data['status'] is int &&
        (data['status'] as int) >= 400 &&
        '${data['body'] ?? data['data'] ?? ''}'.trim().isEmpty) {
      return true;
    }
    return !hasMeaningfulContent(data);
  }

  static String _buildSwrStorageKey(String cacheKey) {
    final digest = md5.convert(utf8.encode(cacheKey)).toString().substring(0, 16);
    return 'dsl_swr_v1_$digest';
  }

  static Future<dynamic> readSwrDiskSnapshot(String cacheKey) async {
    try {
      final raw = await AppDatabase.instance.getVar(_buildSwrStorageKey(cacheKey));
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static const int maxSwrDiskBytes = 512 * 1024;

  static Future<void> writeSwrDiskSnapshot(String cacheKey, dynamic data) async {
    try {
      if (data is! List || data.isEmpty) return;
      final key = _buildSwrStorageKey(cacheKey);
      for (final limit in const [24, 12, 6, 3]) {
        final encoded = jsonEncode(data.take(limit).toList());
        if (utf8.encode(encoded).length <= maxSwrDiskBytes) {
          await AppDatabase.instance.putVar(key, encoded);
          return;
        }
      }
      // 单条仍超过 Android CursorWindow 安全上限时跳过落盘，避免触发 Row too big
    } catch (_) {}
  }
}
