import 'dart:convert';
import '../database/app_database.dart';
import '../database/sync_tombstone_helper.dart';
import 'dsl_resource_source_store.dart';
import 'toolkit_models.dart';

/// 订阅资源包元数据（对应一次 TVBox 单/多仓或 CatVod 订阅导入）
class DslResourcePack {
  final String id;
  final String kind; // tvbox | catvod | live | custom
  final String title;
  final String group;
  final String subscriptionUrl;
  final List<String> backupUrls;
  final String homeCategoryMode; // default | all | hidden
  final String searchPriority; // default | high | low
  final bool isLive;
  final bool proxyEnabled;
  final int updatedAtMs;

  const DslResourcePack({
    required this.id,
    required this.kind,
    required this.title,
    this.group = '',
    this.subscriptionUrl = '',
    this.backupUrls = const [],
    this.homeCategoryMode = 'default',
    this.searchPriority = 'default',
    this.isLive = false,
    this.proxyEnabled = false,
    this.updatedAtMs = 0,
  });

  String get badgeLabel {
    switch (kind) {
      case 'catvod':
        return 'CatVod 猫源包';
      case 'live':
        return '直播订阅包';
      case 'tvbox':
        return 'TVBox 订阅包';
      default:
        return '资源包';
    }
  }

  List<String> get allCandidateUrls {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in [subscriptionUrl, ...backupUrls]) {
      final clean = raw.trim();
      if (clean.isNotEmpty && seen.add(clean)) {
        out.add(clean);
      }
    }
    return out;
  }

  DslResourcePack copyWith({
    String? title,
    String? group,
    String? subscriptionUrl,
    List<String>? backupUrls,
    String? homeCategoryMode,
    String? searchPriority,
    bool? isLive,
    bool? proxyEnabled,
    int? updatedAtMs,
  }) =>
      DslResourcePack(
        id: id,
        kind: kind,
        title: title ?? this.title,
        group: group ?? this.group,
        subscriptionUrl: subscriptionUrl ?? this.subscriptionUrl,
        backupUrls: backupUrls ?? this.backupUrls,
        homeCategoryMode: homeCategoryMode ?? this.homeCategoryMode,
        searchPriority: searchPriority ?? this.searchPriority,
        isLive: isLive ?? this.isLive,
        proxyEnabled: proxyEnabled ?? this.proxyEnabled,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );

  factory DslResourcePack.fromJson(Map<String, dynamic> j) => DslResourcePack(
        id: j['id']?.toString() ?? '',
        kind: j['kind']?.toString() ?? 'tvbox',
        title: j['title']?.toString() ?? '',
        group: j['group']?.toString() ?? '',
        subscriptionUrl: j['subscriptionUrl']?.toString() ?? '',
        backupUrls: j['backupUrls'] is List
            ? (j['backupUrls'] as List)
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : const [],
        homeCategoryMode: j['homeCategoryMode']?.toString() ?? 'default',
        searchPriority: j['searchPriority']?.toString() ?? 'default',
        isLive: j['isLive'] == true,
        proxyEnabled: j['proxyEnabled'] == true,
        updatedAtMs: int.tryParse('${j['updatedAtMs'] ?? 0}') ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'title': title,
        'group': group,
        'subscriptionUrl': subscriptionUrl,
        'backupUrls': backupUrls,
        'homeCategoryMode': homeCategoryMode,
        'searchPriority': searchPriority,
        'isLive': isLive,
        'proxyEnabled': proxyEnabled,
        'updatedAtMs': updatedAtMs,
      };
}

/// 订阅资源包持久化仓库
class DslResourcePackStore {
  DslResourcePackStore._();

  static const String storageKey = 'dsl_toolkit_resource_packs_v1';

  static Future<List<DslResourcePack>> loadAll() async {
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => DslResourcePack.fromJson(Map<String, dynamic>.from(e)))
          .where((p) => p.id.isNotEmpty && p.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<DslResourcePack?> findById(String id) async {
    final clean = id.trim();
    if (clean.isEmpty) return null;
    for (final p in await loadAll()) {
      if (p.id == clean) return p;
    }
    return null;
  }

  static Future<DslResourcePack> upsert(DslResourcePack pack) async {
    final current = List<DslResourcePack>.from(await loadAll());
    final stamped = pack.copyWith(updatedAtMs: DateTime.now().millisecondsSinceEpoch);
    current.removeWhere((p) => p.id == stamped.id);
    current.insert(0, stamped);
    if (AppDatabase.isInitialized && AppDatabase.instance.isDatabaseOpen) {
      try {
        await AppDatabase.instance.runWithDb((db) => SyncTombstoneHelper.clearTombstonesForIds(
              db,
              'dsl_resource_packs',
              [stamped.id],
              titles: [stamped.title],
            ));
      } catch (_) {}
    }
    await _saveList(current);
    return stamped;
  }

  static Future<void> remove(String id) async {
    final current = List<DslResourcePack>.from(await loadAll());
    final removed = current.where((p) => p.id == id).toList();
    if (removed.isEmpty) return;
    current.removeWhere((p) => p.id == id);
    await _saveList(current);
    await AppDatabase.instance.recordTombstone('dsl_resource_packs', id, entityTitle: removed.first.title);
  }

  static Future<void> _saveList(List<DslResourcePack> list) async {
    await AppDatabase.instance.putVar(
      storageKey,
      jsonEncode(list.map((e) => e.toJson()).toList()),
    );
  }
}

/// 为 `DslResourceSourceStore` 补充按 `packId` 批量替换与整包删除扩展
extension DslResourceSourcePackOps on DslResourceSourceStore {
  static Future<int> replaceByPack(
    String packId,
    List<ToolkitResourceEntry> nextEntries,
  ) async {
    final current = List<ToolkitResourceEntry>.from(await DslResourceSourceStore.loadAll());
    current.removeWhere((e) => e.packId == packId);
    final now = DateTime.now().millisecondsSinceEpoch;
    final imported = <ToolkitResourceEntry>[];
    for (final entry in nextEntries.reversed) {
      if (entry.id.isEmpty || entry.title.isEmpty) continue;
      final stamped = entry.copyWith(packId: packId, updatedAtMs: now);
      current.removeWhere((e) => e.id == entry.id);
      current.insert(0, stamped);
      imported.add(stamped);
    }
    if (imported.isNotEmpty && AppDatabase.isInitialized && AppDatabase.instance.isDatabaseOpen) {
      try {
        await AppDatabase.instance.runWithDb((db) => SyncTombstoneHelper.clearTombstonesForIds(
              db,
              'dsl_resource_sources',
              imported.map((e) => e.id),
              titles: imported.map((e) => e.title),
            ));
      } catch (_) {}
    }
    await AppDatabase.instance.putVar(
      DslResourceSourceStore.storageKey,
      jsonEncode(current.map((e) => e.toJson()).toList()),
    );
    DslResourceSourceStore.changeEpoch.value++;
    return nextEntries.length;
  }

  static Future<List<ToolkitResourceEntry>> removeByPack(String packId) async {
    final current = List<ToolkitResourceEntry>.from(await DslResourceSourceStore.loadAll());
    final removed = current.where((e) => e.packId == packId).toList();
    if (removed.isEmpty) return const [];
    current.removeWhere((e) => e.packId == packId);
    await AppDatabase.instance.putVar(
      DslResourceSourceStore.storageKey,
      jsonEncode(current.map((e) => e.toJson()).toList()),
    );
    DslResourceSourceStore.changeEpoch.value++;
    for (final entry in removed) {
      await AppDatabase.instance.recordTombstone('dsl_resource_sources', entry.id, entityTitle: entry.title);
    }
    return removed;
  }
}
