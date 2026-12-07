import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 中立的 DSL 小程序本地搜索历史存储器（按 appId 隔离存储在 SQLite KV 中）
class DslSearchHistoryStore {
  DslSearchHistoryStore._();

  static const String _keyPrefix = 'dsl_search_history_v1:';
  static const int _maxEntries = 15;

  @visibleForTesting
  static Map<String, List<String>>? testMemoryStore;

  static String _storageKey(String appId) => '$_keyPrefix${appId.trim()}';

  static Future<List<String>> load(String appId) async {
    if (appId.trim().isEmpty) return const [];
    final mem = testMemoryStore;
    if (mem != null) return List<String>.from(mem[appId.trim()] ?? const []);
    try {
      final raw = await AppDatabase.instance.getVar(_storageKey(appId));
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> record(String appId, String keyword) async {
    final trimmed = keyword.trim();
    if (appId.trim().isEmpty || trimmed.isEmpty) return load(appId);
    final current = await load(appId);
    final next = <String>[
      trimmed,
      ...current.where((e) => e != trimmed),
    ].take(_maxEntries).toList();
    await _save(appId, next);
    return next;
  }

  static Future<List<String>> remove(String appId, String keyword) async {
    final trimmed = keyword.trim();
    if (appId.trim().isEmpty || trimmed.isEmpty) return load(appId);
    final current = await load(appId);
    final next = current.where((e) => e != trimmed).toList();
    await _save(appId, next);
    return next;
  }

  static Future<List<String>> clear(String appId) async {
    if (appId.trim().isEmpty) return const [];
    await _save(appId, const []);
    return const [];
  }

  static Future<void> _save(String appId, List<String> items) async {
    final mem = testMemoryStore;
    if (mem != null) {
      mem[appId.trim()] = List<String>.from(items);
      return;
    }
    try {
      await AppDatabase.instance.putVar(_storageKey(appId), jsonEncode(items));
    } catch (_) {}
  }
}
