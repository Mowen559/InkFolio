import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';

/// 规则仓库索引持久化快照（支持 HTTP ETag / Last-Modified 304 零流量校验与离线回退）
class MarketIndexSnapshot {
  final String etag;
  final String lastModified;
  final int cachedAtMs;
  final String rawBody;

  const MarketIndexSnapshot({
    this.etag = '',
    this.lastModified = '',
    this.cachedAtMs = 0,
    required this.rawBody,
  });

  Map<String, dynamic> toJson() => {
        'etag': etag,
        'lastModified': lastModified,
        'cachedAtMs': cachedAtMs,
        'rawBody': rawBody,
      };

  factory MarketIndexSnapshot.fromJson(Map<String, dynamic> json) => MarketIndexSnapshot(
        etag: json['etag']?.toString() ?? '',
        lastModified: json['lastModified']?.toString() ?? '',
        cachedAtMs: (json['cachedAtMs'] as num?)?.toInt() ?? 0,
        rawBody: json['rawBody']?.toString() ?? '',
      );
}

/// 规则仓库索引缓存、已安装内容指纹与 DeepApp 双轨同步工具
class MarketIndexCache {
  MarketIndexCache._();

  static const String _installedHashesVarKey = 'market_installed_hashes_v1';

  static String _snapshotKey(String subscriptionUrl) {
    final digest = md5.convert(utf8.encode(subscriptionUrl.trim())).toString().substring(0, 16);
    return 'market_index_snap_v1_$digest';
  }

  static Future<MarketIndexSnapshot?> readSnapshot(String subscriptionUrl) async {
    if (subscriptionUrl.trim().isEmpty) return null;
    try {
      final raw = await AppDatabase.instance.getVar(_snapshotKey(subscriptionUrl));
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final snap = MarketIndexSnapshot.fromJson(Map<String, dynamic>.from(decoded));
      return snap.rawBody.isNotEmpty ? snap : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> removeSnapshot(String subscriptionUrl) async {
    if (subscriptionUrl.trim().isEmpty) return;
    try {
      await AppDatabase.instance.clearVar(_snapshotKey(subscriptionUrl));
    } catch (_) {}
  }

  static Future<void> writeSnapshot(
    String subscriptionUrl, {
    String? etag,
    String? lastModified,
    required String rawBody,
  }) async {
    if (subscriptionUrl.trim().isEmpty || rawBody.trim().isEmpty) return;
    try {
      final snap = MarketIndexSnapshot(
        etag: (etag ?? '').trim(),
        lastModified: (lastModified ?? '').trim(),
        cachedAtMs: DateTime.now().millisecondsSinceEpoch,
        rawBody: rawBody,
      );
      await AppDatabase.instance.putVar(_snapshotKey(subscriptionUrl), jsonEncode(snap.toJson()));
    } catch (_) {}
  }

  static Future<Map<String, String>> getInstalledHashes() async {
    try {
      final raw = await AppDatabase.instance.getVar(_installedHashesVarKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
        }
      }
    } catch (_) {}
    return <String, String>{};
  }

  static Future<void> markInstalledHash(String itemId, String contentHash) async {
    if (itemId.trim().isEmpty || contentHash.trim().isEmpty) return;
    await markInstalledHashes({itemId: contentHash});
  }

  /// 批量合并写入多个已安装规则内容指纹（避免并发逐条写盘相互覆盖）
  static Future<void> markInstalledHashes(Map<String, String> updates) async {
    if (updates.isEmpty) return;
    try {
      final current = await getInstalledHashes();
      var changed = false;
      updates.forEach((k, v) {
        final id = k.trim();
        final hash = v.trim();
        if (id.isNotEmpty && hash.isNotEmpty && current[id] != hash) {
          current[id] = hash;
          changed = true;
        }
      });
      if (changed) {
        await AppDatabase.instance.putVar(_installedHashesVarKey, jsonEncode(current));
      }
    } catch (_) {}
  }

  /// 移除已清理旧规则的内容指纹记录
  static Future<void> removeInstalledHashes(Iterable<String> itemIds) async {
    final targets = itemIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    if (targets.isEmpty) return;
    try {
      final current = await getInstalledHashes();
      var changed = false;
      for (final id in targets) {
        if (current.remove(id) != null) changed = true;
      }
      if (changed) {
        await AppDatabase.instance.putVar(_installedHashesVarKey, jsonEncode(current));
      }
    } catch (_) {}
  }

  /// 批量同步多个 DeepApp 到 `DslAppRepository` 并驱逐各自管道缓存
  static Future<void> syncDeepAppsBatchIfApplicable(List<Map<String, dynamic>> rawApps) async {
    for (final raw in rawApps) {
      await syncDeepAppIfApplicable(raw);
    }
  }

  /// 市场安装/升级 DeepApp 时同步写入 DslAppRepository 并驱逐管道缓存，保障无需重启立即生效
  static Future<void> syncDeepAppIfApplicable(Map<String, dynamic> rawData) async {
    if (!DeepAppPackage.isValidJson(rawData)) return;
    try {
      await DslAppRepository.saveRawPackageJson(rawData);
      final appId = (rawData['app'] as Map)['id']?.toString() ?? '';
      if (appId.isNotEmpty) {
        DslIsolateExecutor().evictPipelineCache(appId);
      }
    } catch (_) {}
  }

  /// 带 ETag / Last-Modified 304 条件请求与离线快照兜底拉取索引原文
  static Future<String?> fetchIndexBodyWithCache({
    required Dio dio,
    required String targetUrl,
    required List<String> sources,
    bool forceRefresh = false,
  }) async {
    final cachedSnap = await readSnapshot(targetUrl);
    final ts = DateTime.now().millisecondsSinceEpoch;
    for (final base in sources) {
      final sep = base.contains('?') ? '&' : '?';
      final url = forceRefresh ? '$base${sep}_t=$ts' : base;
      final headers = <String, String>{
        if (!forceRefresh && cachedSnap != null && cachedSnap.etag.isNotEmpty) 'If-None-Match': cachedSnap.etag,
        if (!forceRefresh && cachedSnap != null && cachedSnap.lastModified.isNotEmpty)
          'If-Modified-Since': cachedSnap.lastModified,
      };
      try {
        final resp = await dio.get<String>(
          url,
          options: Options(headers: headers, validateStatus: (s) => s != null && ((s >= 200 && s < 300) || s == 304)),
        );
        if (resp.statusCode == 304 && cachedSnap != null) return cachedSnap.rawBody;
        if (resp.statusCode != null && resp.statusCode! >= 200 && resp.statusCode! < 300 && resp.data != null) {
          await writeSnapshot(
            targetUrl,
            etag: resp.headers.value('etag'),
            lastModified: resp.headers.value('last-modified'),
            rawBody: resp.data!,
          );
          return resp.data!;
        }
      } catch (e) {
        debugPrint('[MarketIndexCache] 索引节点请求失败 ($base): $e');
      }
    }
    return cachedSnap?.rawBody;
  }
}
