import 'dart:convert';
import '../database/app_database.dart';
import 'toolkit_models.dart';

/// 去中心化工具包资源持久化仓库（零预置商业 URL/凭据，全部来自用户主动配置或本地导入）
class DslResourceSourceStore {
  DslResourceSourceStore._();

  static const String storageKey = 'dsl_toolkit_resources_v1';

  /// 加载全部已配置/已导入的资源条目
  static Future<List<ToolkitResourceEntry>> loadAll({String? kindFilter}) async {
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final entries = decoded
          .whereType<Map>()
          .map((e) => ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.title.isNotEmpty)
          .toList();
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

  /// 按 ID 删除资源条目
  static Future<void> remove(String id) async {
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    current.removeWhere((e) => e.id == id);
    await _saveList(current);
  }

  /// 批量删除多个资源条目，返回实际删除数量
  static Future<int> removeMany(Set<String> ids) async {
    if (ids.isEmpty) return 0;
    final current = List<ToolkitResourceEntry>.from(await loadAll());
    final before = current.length;
    current.removeWhere((e) => ids.contains(e.id));
    final removed = before - current.length;
    if (removed > 0) await _saveList(current);
    return removed;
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

  static Future<void> _saveList(List<ToolkitResourceEntry> entries) async {
    final encoded = jsonEncode(entries.map((e) => e.toJson()).toList());
    await AppDatabase.instance.putVar(storageKey, encoded);
  }
}
