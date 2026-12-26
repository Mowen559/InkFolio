import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'sync_shortcut_classifier.dart';

typedef SyncDocRequestFn = Future<Response<dynamic>?> Function(
  String method,
  String path, {
  dynamic data,
  Map<String, String>? headers,
});

/// 面向用户数据页的极简同步健康度摘要（无 L0~L4 技术黑话）
class CloudSyncHealthSummary {
  final int totalRules;
  final int recoverableRules;
  final int oversizedCount;
  final int webdavBackedUpCount;
  final int expiredCount;
  final int localOnlyCount;
  final int evictedCount;
  final int usedGzipBytes;
  final int quotaBytes;
  final int historyCount;

  const CloudSyncHealthSummary({
    required this.totalRules,
    required this.recoverableRules,
    required this.oversizedCount,
    required this.webdavBackedUpCount,
    required this.expiredCount,
    required this.localOnlyCount,
    required this.evictedCount,
    required this.usedGzipBytes,
    required this.quotaBytes,
    required this.historyCount,
  });

  static CloudSyncHealthSummary fromEntries(
    List<SyncShortcutEntry> entries, {
    int usedGzipBytes = 0,
    int quotaBytes = 1024 * 1024,
    int historyCount = 0,
  }) {
    var total = 0, recoverable = 0, oversized = 0, webdavBackedUp = 0, expired = 0, localOnly = 0, evicted = 0;
    for (final e in entries) {
      if (e.state == RuleSyncState.deleted) continue;
      total++;
      switch (e.state) {
        case RuleSyncState.syncedRef:
          recoverable++;
          break;
        case RuleSyncState.oversized:
          oversized++;
          if (e.webdavBackedUp) webdavBackedUp++;
          break;
        case RuleSyncState.expiredNeedsFix:
          expired++;
          break;
        case RuleSyncState.localOnly:
          localOnly++;
          break;
        case RuleSyncState.evicted:
          evicted++;
          break;
        case RuleSyncState.deleted:
          break;
      }
    }
    return CloudSyncHealthSummary(
      totalRules: total,
      recoverableRules: recoverable,
      oversizedCount: oversized,
      webdavBackedUpCount: webdavBackedUp,
      expiredCount: expired,
      localOnlyCount: localOnly,
      evictedCount: evicted,
      usedGzipBytes: usedGzipBytes,
      quotaBytes: quotaBytes,
      historyCount: historyCount,
    );
  }
}

/// 同步文档元数据/编解码工具
class CloudSyncDocCodec {
  CloudSyncDocCodec._();

  static bool isCloudShortcut(SyncShortcutEntry e) =>
      e.state == RuleSyncState.syncedRef ||
      e.state == RuleSyncState.deleted ||
      e.state == RuleSyncState.expiredNeedsFix;

  static String itemsHash(List<Map<String, dynamic>> items) =>
      sha256.convert(utf8.encode(jsonEncode(items))).toString().substring(0, 16);

  static dynamic unwrapData(dynamic raw) =>
      raw is Map && raw.containsKey('data') ? raw['data'] : raw;

  static Map<String, dynamic>? decodeJsonMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  static List<Map<String, dynamic>> extractList(Map<String, dynamic>? map, String key) {
    final raw = map?[key];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static List<String> extractStringList(Map<String, dynamic>? map, String key) {
    final raw = map?[key];
    if (raw is! List) return const [];
    return raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();
  }

  static int asInt(Object? v, [int fallback = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? fallback;
    return fallback;
  }

  static ({int version, String hash, int gzipBytes, String localDigest}) parseMeta(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return (version: 0, hash: '', gzipBytes: 0, localDigest: '');
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return (
          version: asInt(decoded['version']),
          hash: '${decoded['hash'] ?? ''}',
          gzipBytes: asInt(decoded['gzipBytes']),
          localDigest: '${decoded['localDigest'] ?? ''}',
        );
      }
    } catch (_) {}
    return (version: 0, hash: '', gzipBytes: 0, localDigest: '');
  }
}
