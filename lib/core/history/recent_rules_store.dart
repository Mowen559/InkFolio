import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';

/// 单条最近访问小程序记录
class RecentRuleRecord {
  final String id;
  final String title;
  final int visitedAt;

  const RecentRuleRecord({
    required this.id,
    required this.title,
    required this.visitedAt,
  });

  factory RecentRuleRecord.fromJson(Map<String, dynamic> map) {
    final visited = map['visitedAt'];
    return RecentRuleRecord(
      id: map['id']?.toString().trim() ?? '',
      title: map['title']?.toString().trim() ?? '',
      visitedAt: visited is num ? visited.toInt() : int.tryParse(visited?.toString() ?? '') ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'visitedAt': visitedAt,
      };
}

/// 最近访问小程序（默认持久化最近 30 个）存储服务
class RecentRulesStore {
  static const String storageKey = '__sys:recent_rules__';
  static const int defaultMaxEntries = 30;

  static final RecentRulesStore instance = RecentRulesStore._(
    readVar: AppDatabase.instance.getVar,
    writeVar: AppDatabase.instance.putVar,
  );

  final Future<String?> Function(String key) _readVar;
  final Future<void> Function(String key, String value) _writeVar;
  final int maxEntries;
  final ValueNotifier<int> version = ValueNotifier<int>(0);
  Future<void> _serialQueue = Future.value();

  RecentRulesStore._({
    required Future<String?> Function(String key) readVar,
    required Future<void> Function(String key, String value) writeVar,
    this.maxEntries = defaultMaxEntries,
  })  : _readVar = readVar,
        _writeVar = writeVar;

  factory RecentRulesStore.withStorage({
    required Future<String?> Function(String key) readVar,
    required Future<void> Function(String key, String value) writeVar,
    int maxEntries = defaultMaxEntries,
  }) {
    return RecentRulesStore._(
      readVar: readVar,
      writeVar: writeVar,
      maxEntries: maxEntries,
    );
  }

  static bool isTrackableRule(HikerRule rule) {
    final type = (rule.type ?? '').trim().toLowerCase();
    if (type == 'rule_interface' || type == 'sub_rule') return false;
    return rule.id.trim().isNotEmpty || rule.title.trim().isNotEmpty;
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialQueue = _serialQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  Future<List<RecentRuleRecord>> _loadUnsafe() async {
    final raw = (await _readVar(storageKey))?.trim() ?? '';
    if (raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final records = <RecentRuleRecord>[];
      for (final item in decoded) {
        if (item is Map) {
          final rec = RecentRuleRecord.fromJson(Map<String, dynamic>.from(item));
          if (rec.id.isNotEmpty || rec.title.isNotEmpty) {
            records.add(rec);
          }
        }
      }
      return records.take(maxEntries).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveUnsafe(List<RecentRuleRecord> records) async {
    final capped = records.take(maxEntries).toList();
    await _writeVar(storageKey, jsonEncode(capped.map((e) => e.toJson()).toList()));
    version.value++;
  }

  Future<List<RecentRuleRecord>> loadRecords() => _enqueue(_loadUnsafe);

  /// 记录一次小程序访问（去重并置顶，默认保留最近 30 条）
  Future<void> recordVisit(HikerRule rule, {int? visitedAtMs}) async {
    if (!isTrackableRule(rule)) return;
    final id = rule.id.trim();
    final title = rule.title.trim();
    final now = visitedAtMs ?? DateTime.now().millisecondsSinceEpoch;

    await _enqueue(() async {
      final list = await _loadUnsafe();
      list.removeWhere((e) => (id.isNotEmpty && e.id == id) || (title.isNotEmpty && e.title == title));
      list.insert(0, RecentRuleRecord(id: id, title: title, visitedAt: now));
      await _saveUnsafe(list);
    });
  }

  Future<void> removeRule(HikerRule rule) async {
    final id = rule.id.trim();
    final title = rule.title.trim();
    await _enqueue(() async {
      final list = await _loadUnsafe();
      final before = list.length;
      list.removeWhere((e) => (id.isNotEmpty && e.id == id) || (title.isNotEmpty && e.title == title));
      if (list.length != before) {
        await _saveUnsafe(list);
      }
    });
  }

  Future<void> clearAll() async {
    await _enqueue(() => _saveUnsafe(const []));
  }

  /// 将持久化最近记录映射为当前可用小程序列表（自动跳过已删除或子接口规则）
  Future<List<({HikerRule rule, int visitedAt})>> resolveRecentRules(
    List<HikerRule> availableRules,
  ) async {
    final records = await loadRecords();
    if (records.isEmpty || availableRules.isEmpty) return const [];

    final byId = <String, HikerRule>{};
    final byTitle = <String, HikerRule>{};
    for (final rule in availableRules) {
      if (!isTrackableRule(rule)) continue;
      if (rule.id.trim().isNotEmpty) byId[rule.id.trim()] = rule;
      if (rule.title.trim().isNotEmpty) byTitle.putIfAbsent(rule.title.trim(), () => rule);
    }

    final resolved = <({HikerRule rule, int visitedAt})>[];
    final seen = <String>{};
    for (final rec in records) {
      final matched = (rec.id.isNotEmpty ? byId[rec.id] : null) ??
          (rec.title.isNotEmpty ? byTitle[rec.title] : null);
      if (matched == null) continue;
      final uniqueKey = matched.id.isNotEmpty ? matched.id : matched.title;
      if (!seen.add(uniqueKey)) continue;
      resolved.add((rule: matched, visitedAt: rec.visitedAt));
      if (resolved.length >= maxEntries) break;
    }
    return resolved;
  }
}
