import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import 'multi_line_tab_extractor.dart';

/// 动态 Tab 多线路探测双层缓存（内存 LRU + SQLite 带 TTL 持久化快照）
class MultiLineTabCache {
  MultiLineTabCache._();

  static const Duration snapshotTtl = Duration(hours: 6);
  static const int _maxMemoryEntries = 16;
  static const String _keyPrefix = '__dc_tab_agg_v1_';

  static final List<({String cacheKey, int savedAtMs, MultiLineTabPayload payload})> _memoryCache = [];

  @visibleForTesting
  static void clearForTesting() => _memoryCache.clear();

  static String _buildScopeKey(String ruleTitle, String urlMd5) =>
      '$_keyPrefix${ruleTitle.trim().isEmpty ? 'default' : md5.convert(utf8.encode(ruleTitle.trim())).toString().substring(0, 8)}_$urlMd5';

  static String md5Hex(String raw) => md5.convert(utf8.encode(raw)).toString();

  static MultiLineTabPayload? peekMemory(String cacheKey) {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (int i = _memoryCache.length - 1; i >= 0; i--) {
      final item = _memoryCache[i];
      if (item.cacheKey != cacheKey) continue;
      if (now - item.savedAtMs > snapshotTtl.inMilliseconds) {
        _memoryCache.removeAt(i);
        return null;
      }
      return item.payload;
    }
    return null;
  }

  static void putMemory(String cacheKey, MultiLineTabPayload payload) {
    if (!payload.isValid) return;
    _memoryCache.removeWhere((e) => e.cacheKey == cacheKey);
    _memoryCache.add((
      cacheKey: cacheKey,
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
      payload: payload,
    ));
    if (_memoryCache.length > _maxMemoryEntries) {
      _memoryCache.removeAt(0);
    }
  }

  static Future<MultiLineTabPayload?> loadCached({
    required String ruleTitle,
    required Iterable<String> candidateUrls,
    Future<List<String>> Function(String urlMd5)? storageLookupOverride,
    Future<String?> Function(String key)? varReaderOverride,
  }) async {
    for (final rawUrl in candidateUrls) {
      final clean = rawUrl.trim();
      if (clean.isEmpty) continue;
      final urlMd5 = md5Hex(clean);
      final scopeKey = _buildScopeKey(ruleTitle, urlMd5);

      final memHit = peekMemory(scopeKey);
      if (memHit != null && memHit.isValid) return memHit;

      // 优先兼容第三方规则自写 hk_storage 快照
      try {
        final nativeValues = storageLookupOverride != null
            ? await storageLookupOverride(urlMd5)
            : await AppDatabase.instance.findStorageValuesLike(urlMd5, limit: 5);
        for (final raw in nativeValues) {
          final parsed = MultiLineTabExtractor.tryParseStoragePayload(raw);
          if (parsed != null && parsed.isValid) {
            putMemory(scopeKey, parsed);
            return parsed;
          }
        }
      } catch (_) {}

      // 回退读取客户端持久化 TTL 快照
      if (storageLookupOverride == null) {
        try {
          final rawSnap = await (varReaderOverride ?? AppDatabase.instance.getVar)(scopeKey);
          if (rawSnap != null && rawSnap.trim().isNotEmpty) {
            final parsed = _decodeTtlSnapshot(rawSnap);
            if (parsed != null && parsed.isValid) {
              putMemory(scopeKey, parsed);
              return parsed;
            }
            if (varReaderOverride == null) {
              unawaited(AppDatabase.instance.clearVar(scopeKey).catchError((_) {}));
            }
          }
        } catch (_) {}
      }
    }
    return null;
  }

  static Future<void> saveCached({
    required String ruleTitle,
    required Iterable<String> candidateUrls,
    required MultiLineTabPayload payload,
    Future<void> Function(String key, String value)? varWriterOverride,
  }) async {
    if (!payload.isValid) return;
    final encoded = _encodeTtlSnapshot(payload);
    if (encoded == null) return;
    for (final rawUrl in candidateUrls) {
      final clean = rawUrl.trim();
      if (clean.isEmpty) continue;
      final scopeKey = _buildScopeKey(ruleTitle, md5Hex(clean));
      putMemory(scopeKey, payload);
      try {
        await (varWriterOverride ?? AppDatabase.instance.putVar)(scopeKey, encoded);
      } catch (_) {}
    }
  }

  static String? _encodeTtlSnapshot(MultiLineTabPayload payload) {
    try {
      final slimLines = payload.lines
          .map((line) => line
              .map((ep) => <String, dynamic>{
                    'title': ep.title,
                    'url': ep.url ?? '',
                    'col_type': ep.colType.name,
                    if (ep.extra.isNotEmpty) 'extra': ep.extra,
                  })
              .toList())
          .toList();
      return jsonEncode({
        'ts': DateTime.now().millisecondsSinceEpoch,
        'lineNames': payload.lineNames,
        'lines': slimLines,
      });
    } catch (_) {
      return null;
    }
  }

  /// 批量清理 SQLite 中已超过 TTL 的 `__dc_tab_agg_v1_*` 过期快照，防止孤儿 KV 堆积
  static Future<int> pruneExpiredSnapshots({
    Future<Map<String, String>> Function(String prefix)? loadByPrefixOverride,
    Future<void> Function(String key)? deleteKeyOverride,
  }) async {
    int removed = 0;
    try {
      final entries = loadByPrefixOverride != null
          ? await loadByPrefixOverride(_keyPrefix)
          : await AppDatabase.instance.getScopedVars(_keyPrefix);
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final e in entries.entries) {
        if (!e.key.startsWith(_keyPrefix)) continue;
        bool expired = true;
        try {
          final decoded = jsonDecode(e.value);
          if (decoded is Map && decoded['ts'] is num) {
            final age = now - (decoded['ts'] as num).toInt();
            expired = age < 0 || age > snapshotTtl.inMilliseconds;
          }
        } catch (_) {}
        if (expired) {
          await (deleteKeyOverride ?? AppDatabase.instance.clearVar)(e.key);
          removed++;
        }
      }
    } catch (_) {}
    return removed;
  }

  static MultiLineTabPayload? _decodeTtlSnapshot(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final ts = decoded['ts'];
      if (ts is num) {
        final ageMs = DateTime.now().millisecondsSinceEpoch - ts.toInt();
        if (ageMs < 0 || ageMs > snapshotTtl.inMilliseconds) return null;
      }
      final rawLines = decoded['lines'];
      if (rawLines is! List || rawLines.length < 2) return null;
      final rawNames = decoded['lineNames'] is List ? decoded['lineNames'] as List : const [];
      final lines = <List<RuleItem>>[];
      final names = <String>[];
      for (int i = 0; i < rawLines.length; i++) {
        final epList = rawLines[i];
        if (epList is! List || epList.isEmpty) continue;
        final parsed = <RuleItem>[];
        for (final ep in epList) {
          if (ep is Map) parsed.add(RuleItem.fromJson(Map<String, dynamic>.from(ep)));
        }
        if (parsed.isNotEmpty) {
          lines.add(parsed);
          names.add(MultiLineTabExtractor.cleanTabButtonTitle(
            i < rawNames.length ? (rawNames[i]?.toString() ?? '') : '',
            names.length,
          ));
        }
      }
      return lines.length >= 2 ? MultiLineTabPayload(lineNames: names, lines: lines) : null;
    } catch (_) {
      return null;
    }
  }
}
