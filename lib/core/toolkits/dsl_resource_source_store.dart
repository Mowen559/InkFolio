import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'toolkit_models.dart';
import 'unified_source_domain.dart';

/// 去中心化工具包资源持久化仓库（零预置商业 URL/凭据，全部来自用户主动配置或本地导入）
class DslResourceSourceStore {
  DslResourceSourceStore._();

  static const String storageKey = 'dsl_toolkit_resources_v1';
  static final ValueNotifier<int> changeEpoch = ValueNotifier<int>(0);

  /// 加载全部已配置/已导入的资源条目（按 sortOrder 升序与更新时间倒序稳定排列）
  static Future<List<ToolkitResourceEntry>> loadAll({
    String? kindFilter,
    String? domainFilter,
    bool onlyEnabled = false,
  }) async {
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      var entries = decoded
          .whereType<Map>()
          .map((e) => ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.title.isNotEmpty)
          .toList()
        ..sort((a, b) {
          final cmp = a.sortOrder.compareTo(b.sortOrder);
          return cmp != 0 ? cmp : b.updatedAtMs.compareTo(a.updatedAtMs);
        });
      if (onlyEnabled) entries = entries.where((e) => e.enabled).toList();
      if (domainFilter != null && domainFilter.trim().isNotEmpty) {
        final dom = UnifiedSourceDomain.normalize(domainFilter);
        entries = entries.where((e) => e.effectiveDomain == dom).toList();
      }
      if (kindFilter == null || kindFilter.trim().isEmpty) return entries;
      final wanted = kindFilter.trim().split(',').map((s) => s.trim()).toSet();
      return entries.where((e) => wanted.contains(e.kind)).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 按 ID 查找单个资源条目
  static Future<ToolkitResourceEntry?> findById(String id) async {
    if (id.trim().isEmpty) return null;
    final all = await loadAll();
    for (final e in all) {
      if (e.id == id.trim()) return e;
    }
    return null;
  }

  /// 新增或更新单个资源条目（按 `id` 去重覆盖，保持最新操作置前）
  static Future<ToolkitResourceEntry> upsert(ToolkitResourceEntry entry) async {
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final stamped = entry.copyWith(
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    current.removeWhere((e) => e.id == stamped.id);
    current.insert(0, stamped);
    await _saveList(current);
    return stamped;
  }

  /// 批量写入或合并资源条目，返回实际新增/更新条数
  static Future<int> upsertAll(List<ToolkitResourceEntry> entries) async {
    if (entries.isEmpty) return 0;
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final entry in entries.reversed) {
      if (entry.id.isEmpty || entry.title.isEmpty) continue;
      current.removeWhere((e) => e.id == entry.id);
      current.insert(0, entry.copyWith(updatedAtMs: now));
    }
    await _saveList(current);
    return entries.length;
  }

  /// 按 ID 删除资源条目（并写入同步墓碑）
  static Future<void> remove(String id) async {
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final removed = current.where((e) => e.id == id).toList();
    if (removed.isEmpty) return;
    current.removeWhere((e) => e.id == id);
    await _saveList(current);
    await AppDatabase.instance.recordTombstone('dsl_resource_sources', id, entityTitle: removed.first.title);
  }

  /// 批量删除多个资源条目，返回实际删除数量
  static Future<int> removeMany(Set<String> ids) async {
    if (ids.isEmpty) return 0;
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final removedItems = current.where((e) => ids.contains(e.id)).toList();
    if (removedItems.isEmpty) return 0;
    current.removeWhere((e) => ids.contains(e.id));
    await _saveList(current);
    for (final item in removedItems) {
      await AppDatabase.instance.recordTombstone('dsl_resource_sources', item.id, entityTitle: item.title);
    }
    return removedItems.length;
  }

  /// 批量修改资源分组，返回更新条数
  static Future<int> updateGroup(Set<String> ids, String nextGroup) async {
    if (ids.isEmpty) return 0;
    final cleanGroup = nextGroup.trim();
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final now = DateTime.now().millisecondsSinceEpoch;
    var updated = 0;
    for (var i = 0; i < current.length; i++) {
      if (ids.contains(current[i].id)) {
        current[i] = current[i].copyWith(group: cleanGroup, updatedAtMs: now);
        updated++;
      }
    }
    if (updated > 0) await _saveList(current);
    return updated;
  }

  /// 切换单条源启用状态
  static Future<bool> setEnabled(String id, bool enabled) async {
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final now = DateTime.now().millisecondsSinceEpoch;
    var changed = false;
    for (var i = 0; i < current.length; i++) {
      if (current[i].id == id.trim()) {
        current[i] = current[i].copyWith(enabled: enabled, updatedAtMs: now);
        changed = true;
      }
    }
    if (changed) await _saveList(current);
    return changed;
  }

  /// 按 ID 序列更新统一排序权重（保留目标条目既有排名槽位并重分配顺序，互不碰撞）
  static Future<void> reorderIds(List<String> orderedIds) async {
    if (orderedIds.isEmpty) return;
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final idSet = orderedIds.toSet();
    final targetIndices = <int>[];
    final existingRanks = <int>[];
    for (var i = 0; i < current.length; i++) {
      if (idSet.contains(current[i].id)) {
        targetIndices.add(i);
        existingRanks.add(current[i].sortOrder);
      }
    }
    if (targetIndices.length < 2) return;
    existingRanks.sort();
    for (var i = 1; i < existingRanks.length; i++) {
      if (existingRanks[i] <= existingRanks[i - 1]) {
        existingRanks[i] = existingRanks[i - 1] + 10;
      }
    }
    final rankById = <String, int>{};
    var slotCursor = 0;
    for (final id in orderedIds) {
      if (current.any((e) => e.id == id) && slotCursor < existingRanks.length) {
        rankById[id] = existingRanks[slotCursor++];
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    var changed = false;
    for (final idx in targetIndices) {
      final nextRank = rankById[current[idx].id];
      if (nextRank != null && current[idx].sortOrder != nextRank) {
        current[idx] = current[idx].copyWith(sortOrder: nextRank, updatedAtMs: now);
        changed = true;
      }
    }
    if (changed) await _saveList(current);
  }

  /// 卸载指定规则贡献/探测的全部源条目
  static Future<int> removeByOwnerApp(String ownerAppId) async {
    final cleanOwner = ownerAppId.trim();
    if (cleanOwner.isEmpty) return 0;
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final removed = current.where((e) => e.ownerAppId == cleanOwner).toList();
    if (removed.isEmpty) return 0;
    current.removeWhere((e) => e.ownerAppId == cleanOwner);
    await _saveList(current);
    for (final item in removed) {
      await AppDatabase.instance.recordTombstone('dsl_resource_sources', item.id, entityTitle: item.title);
    }
    return removed.length;
  }

  static Future<void> _saveList(List<ToolkitResourceEntry> entries) async {
    final encoded = jsonEncode(entries.map((e) => e.toJson()).toList());
    await AppDatabase.instance.putVar(storageKey, encoded);
    changeEpoch.value++;
  }
}
