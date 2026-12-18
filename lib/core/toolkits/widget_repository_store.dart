import 'dart:convert';
import '../database/app_database.dart';
import 'widget_models.dart';

/// 组件仓库、Widget 沙箱隔离存储及自定义页面持久化仓库
class WidgetRepositoryStore {
  WidgetRepositoryStore._();

  static const String _widgetsStorageKey = 'dsl_forward_widgets_v1';
  static const String _customPagesStorageKey = 'dsl_custom_pages_v1';
  static List<ForwardWidgetEntry>? _widgetsCache;
  static int _widgetsDbEpoch = -1;
  static int _widgetsKvEpoch = -1;
  static List<CustomPageDef>? _pagesCache;
  static int _pagesDbEpoch = -1;
  static int _pagesKvEpoch = -1;

  static Future<List<ForwardWidgetEntry>> loadWidgets() async {
    final de = AppDatabase.dbInstanceEpoch;
    final ke = AppDatabase.kvMutationEpoch;
    if (_widgetsCache != null && _widgetsDbEpoch == de && _widgetsKvEpoch == ke) {
      return _widgetsCache!;
    }
    try {
      final raw = await AppDatabase.instance.getVar(_widgetsStorageKey);
      final parsed = (raw == null || raw.trim().isEmpty) ? null : jsonDecode(raw);
      final list = parsed is List
          ? parsed
              .whereType<Map>()
              .map((e) => ForwardWidgetEntry.fromMap(Map<String, dynamic>.from(e)))
              .where((w) => w.id.isNotEmpty)
              .toList(growable: false)
          : const <ForwardWidgetEntry>[];
      if (de == AppDatabase.dbInstanceEpoch && ke == AppDatabase.kvMutationEpoch) {
        _widgetsCache = list;
        _widgetsDbEpoch = de;
        _widgetsKvEpoch = ke;
      }
      return list;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveWidgets(List<ForwardWidgetEntry> list) async {
    await AppDatabase.instance.putVar(
      _widgetsStorageKey,
      jsonEncode([for (final w in list) w.toMap()]),
    );
  }

  static Future<ForwardWidgetEntry?> findWidget(String id) async {
    final all = await loadWidgets();
    for (final w in all) {
      if (w.id == id) return w;
    }
    return null;
  }

  static Future<void> upsertWidget(ForwardWidgetEntry entry) async {
    final list = List<ForwardWidgetEntry>.from(await loadWidgets());
    final idx = list.indexWhere((w) => w.id == entry.id);
    if (idx >= 0) {
      list[idx] = entry;
    } else {
      list.insert(0, entry);
    }
    await saveWidgets(list);
  }

  static Future<void> removeWidget(String id) async {
    final list = List<ForwardWidgetEntry>.from(await loadWidgets());
    list.removeWhere((w) => w.id == id);
    await saveWidgets(list);
  }

  static Future<List<CustomPageDef>> loadCustomPages() async {
    final de = AppDatabase.dbInstanceEpoch;
    final ke = AppDatabase.kvMutationEpoch;
    if (_pagesCache != null && _pagesDbEpoch == de && _pagesKvEpoch == ke) {
      return _pagesCache!;
    }
    try {
      final raw = await AppDatabase.instance.getVar(_customPagesStorageKey);
      final parsed = (raw == null || raw.trim().isEmpty) ? null : jsonDecode(raw);
      final list = parsed is List
          ? parsed
              .whereType<Map>()
              .map((e) => CustomPageDef.fromMap(Map<String, dynamic>.from(e)))
              .where((p) => p.id.isNotEmpty)
              .toList(growable: false)
          : const <CustomPageDef>[];
      if (de == AppDatabase.dbInstanceEpoch && ke == AppDatabase.kvMutationEpoch) {
        _pagesCache = list;
        _pagesDbEpoch = de;
        _pagesKvEpoch = ke;
      }
      return list;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveCustomPages(List<CustomPageDef> pages) async {
    await AppDatabase.instance.putVar(
      _customPagesStorageKey,
      jsonEncode([for (final p in pages) p.toMap()]),
    );
  }

  static Future<CustomPageDef?> findCustomPage(String pageId) async {
    final clean = pageId.startsWith('custom_page:') ? pageId.substring('custom_page:'.length) : pageId;
    final all = await loadCustomPages();
    for (final p in all) {
      if (p.id == clean || p.sourceKey == pageId) return p;
    }
    return null;
  }

  static Future<void> upsertCustomPage(CustomPageDef page) async {
    final list = List<CustomPageDef>.from(await loadCustomPages());
    final idx = list.indexWhere((p) => p.id == page.id);
    if (idx >= 0) {
      list[idx] = page;
    } else {
      list.add(page);
    }
    await saveCustomPages(list);
  }

  static Future<void> removeCustomPage(String pageId) async {
    final list = List<CustomPageDef>.from(await loadCustomPages());
    list.removeWhere((p) => p.id == pageId || p.sourceKey == pageId);
    await saveCustomPages(list);
  }

  static Future<Map<String, String>> loadWidgetKvMap(String widgetId) async {
    try {
      final raw = await AppDatabase.instance.getVar('dsl_widget_kv_$widgetId');
      if (raw == null || raw.isEmpty) return {};
      final parsed = jsonDecode(raw);
      if (parsed is Map) {
        return parsed.map((k, v) => MapEntry('$k', '$v'));
      }
    } catch (_) {}
    return {};
  }

  static Future<void> saveWidgetKv(String widgetId, String key, String? value) async {
    final map = await loadWidgetKvMap(widgetId);
    if (value == null) {
      map.remove(key);
    } else {
      map[key] = value;
    }
    await AppDatabase.instance.putVar('dsl_widget_kv_$widgetId', jsonEncode(map));
  }
}
