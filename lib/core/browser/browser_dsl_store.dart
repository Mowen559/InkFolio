import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 中立的浏览器书签与起始页快捷图标模型（零预置商业站点）
class BrowserBookmark {
  final String id;
  final String groupId;
  final String title;
  final String url;
  final String icon;
  final String searchTemplate;
  final bool isStarred;
  final int sortOrder;
  final bool isDesktopPinned;
  final int lastOpenedAt;
  final int createdAt;

  const BrowserBookmark({
    required this.id,
    required this.groupId,
    required this.title,
    required this.url,
    this.icon = '',
    this.searchTemplate = '',
    this.isStarred = true,
    this.sortOrder = 0,
    this.isDesktopPinned = false,
    this.lastOpenedAt = 0,
    this.createdAt = 0,
  });

  factory BrowserBookmark.fromMap(Map<String, dynamic> map) => BrowserBookmark(
        id: '${map['id'] ?? ''}',
        groupId: '${map['groupId'] ?? map['group'] ?? 'default'}',
        title: '${map['title'] ?? ''}',
        url: '${map['url'] ?? ''}',
        icon: '${map['icon'] ?? ''}',
        searchTemplate: '${map['searchTemplate'] ?? ''}',
        isStarred: map['isStarred'] != false,
        sortOrder: int.tryParse('${map['sortOrder'] ?? 0}') ?? 0,
        isDesktopPinned: map['isDesktopPinned'] == true,
        lastOpenedAt: int.tryParse('${map['lastOpenedAt'] ?? 0}') ?? 0,
        createdAt: int.tryParse('${map['createdAt'] ?? 0}') ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'groupId': groupId,
        'title': title,
        'url': url,
        'icon': icon,
        'searchTemplate': searchTemplate,
        'isStarred': isStarred,
        'sortOrder': sortOrder,
        'isDesktopPinned': isDesktopPinned,
        'lastOpenedAt': lastOpenedAt,
        'createdAt': createdAt,
      };
}

class BrowserGroup {
  final String id;
  final String name;
  final String icon;
  final int sortOrder;

  const BrowserGroup({
    required this.id,
    required this.name,
    this.icon = '',
    this.sortOrder = 0,
  });

  factory BrowserGroup.fromMap(Map<String, dynamic> map) => BrowserGroup(
        id: '${map['id'] ?? ''}',
        name: '${map['name'] ?? ''}',
        icon: '${map['icon'] ?? ''}',
        sortOrder: int.tryParse('${map['sortOrder'] ?? 0}') ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'icon': icon,
        'sortOrder': sortOrder,
      };
}

class BrowserHistoryEntry {
  final String id;
  final String title;
  final String url;
  final int visitedAt;
  final String favicon;

  const BrowserHistoryEntry({
    required this.id,
    required this.title,
    required this.url,
    required this.visitedAt,
    this.favicon = '',
  });

  factory BrowserHistoryEntry.fromMap(Map<String, dynamic> map) => BrowserHistoryEntry(
        id: '${map['id'] ?? ''}',
        title: '${map['title'] ?? ''}',
        url: '${map['url'] ?? ''}',
        visitedAt: int.tryParse('${map['visitedAt'] ?? 0}') ?? 0,
        favicon: '${map['favicon'] ?? ''}',
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'url': url,
        'visitedAt': visitedAt,
        'favicon': favicon,
      };
}

class BrowserDomainConfig {
  final String host;
  final String uaMode;
  final bool disableAdBlock;
  final bool allowThirdPartyScheme;
  final int updatedAt;

  const BrowserDomainConfig({
    required this.host,
    this.uaMode = 'auto',
    this.disableAdBlock = false,
    this.allowThirdPartyScheme = false,
    this.updatedAt = 0,
  });

  factory BrowserDomainConfig.fromMap(Map<String, dynamic> map) => BrowserDomainConfig(
        host: '${map['host'] ?? ''}'.toLowerCase().trim(),
        uaMode: '${map['uaMode'] ?? 'auto'}',
        disableAdBlock: map['disableAdBlock'] == true,
        allowThirdPartyScheme: map['allowThirdPartyScheme'] == true,
        updatedAt: int.tryParse('${map['updatedAt'] ?? 0}') ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'host': host,
        'uaMode': uaMode,
        'disableAdBlock': disableAdBlock,
        'allowThirdPartyScheme': allowThirdPartyScheme,
        'updatedAt': updatedAt,
      };
}

/// 中立本地浏览器持久层（书签、分组、浏览历史与 P1 域名配置）
///
/// 严格遵守零内置商业网址红线：初始状态永远保持空白，所有书签与规则均由用户或外部 DSL 包供给。
class BrowserDslStore {
  static const String _kBookmarks = 'browser_dsl_bookmarks_v1';
  static const String _kGroups = 'browser_dsl_groups_v1';
  static const String _kHistory = 'browser_dsl_history_v1';
  static const String _kDomainConfigs = 'browser_dsl_domain_configs_v1';

  static final BrowserDslStore _defaultInstance = BrowserDslStore._(
    readVar: (k) => AppDatabase.instance.getVar(k),
    writeVar: (k, v) => AppDatabase.instance.putVar(k, v),
  );

  @visibleForTesting
  static BrowserDslStore? debugOverride;

  static BrowserDslStore get instance => debugOverride ?? _defaultInstance;

  final Future<String?> Function(String key) _readVar;
  final Future<void> Function(String key, String value) _writeVar;

  BrowserDslStore._({
    required Future<String?> Function(String key) readVar,
    required Future<void> Function(String key, String value) writeVar,
  })  : _readVar = readVar,
        _writeVar = writeVar;

  factory BrowserDslStore.memory() {
    final kv = <String, String>{};
    return BrowserDslStore._(
      readVar: (k) async => kv[k],
      writeVar: (k, v) async => kv[k] = v,
    );
  }

  Future<List<Map<String, dynamic>>> _readList(String key) async {
    try {
      final raw = await _readVar(key);
      if (raw == null || raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeList(String key, List<Map<String, dynamic>> list) =>
      _writeVar(key, jsonEncode(list));

  Future<List<BrowserBookmark>> getBookmarks({String? groupId}) async {
    final list = (await _readList(_kBookmarks)).map(BrowserBookmark.fromMap).toList();
    if (groupId != null && groupId.isNotEmpty && groupId != 'all') {
      return list.where((b) => b.groupId == groupId).toList();
    }
    return list;
  }

  Future<void> upsertBookmark(BrowserBookmark bookmark) async {
    if (bookmark.id.trim().isEmpty || bookmark.url.trim().isEmpty) return;
    final list = await _readList(_kBookmarks);
    final idx = list.indexWhere((e) => '${e['id'] ?? ''}' == bookmark.id);
    if (idx >= 0) {
      list[idx] = bookmark.toMap();
    } else {
      list.add(bookmark.toMap());
    }
    await _writeList(_kBookmarks, list);
  }

  Future<void> deleteBookmark(String id) async {
    final list = await _readList(_kBookmarks);
    list.removeWhere((e) => '${e['id'] ?? ''}' == id);
    await _writeList(_kBookmarks, list);
  }

  /// 按 URL 切换书签收藏态：已存在则删除并返回 false，不存在则新增并返回 true。
  Future<bool> toggleBookmark(BrowserBookmark candidate) async {
    final cleanUrl = candidate.url.trim();
    if (cleanUrl.isEmpty || cleanUrl == 'about:blank') return false;
    final list = await _readList(_kBookmarks);
    final idx = list.indexWhere((e) => '${e['url'] ?? ''}'.trim() == cleanUrl);
    if (idx >= 0) {
      list.removeAt(idx);
      await _writeList(_kBookmarks, list);
      return false;
    }
    final nextId = candidate.id.trim().isNotEmpty
        ? candidate.id.trim()
        : 'bm_${DateTime.now().millisecondsSinceEpoch}_${cleanUrl.hashCode}';
    list.insert(
      0,
      BrowserBookmark(
        id: nextId,
        groupId: candidate.groupId.trim().isEmpty ? 'default' : candidate.groupId,
        title: candidate.title.trim().isEmpty ? cleanUrl : candidate.title.trim(),
        url: cleanUrl,
        icon: candidate.icon,
        searchTemplate: candidate.searchTemplate,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ).toMap(),
    );
    await _writeList(_kBookmarks, list);
    return true;
  }

  Future<void> deleteGroup(String id) async {
    final list = await _readList(_kGroups);
    list.removeWhere((e) => '${e['id'] ?? ''}' == id);
    await _writeList(_kGroups, list);
  }

  Future<List<BrowserGroup>> getGroups() async =>
      (await _readList(_kGroups)).map(BrowserGroup.fromMap).toList();

  Future<void> upsertGroup(BrowserGroup group) async {
    if (group.id.trim().isEmpty) return;
    final list = await _readList(_kGroups);
    final idx = list.indexWhere((e) => '${e['id'] ?? ''}' == group.id);
    if (idx >= 0) {
      list[idx] = group.toMap();
    } else {
      list.add(group.toMap());
    }
    await _writeList(_kGroups, list);
  }

  Future<List<BrowserHistoryEntry>> getHistory({int limit = 100}) async {
    final list = (await _readList(_kHistory)).map(BrowserHistoryEntry.fromMap).toList();
    return list.length > limit ? list.sublist(0, limit) : list;
  }

  Future<void> appendHistory({
    required String url,
    String title = '',
    String favicon = '',
    bool isIncognito = false,
  }) async {
    if (isIncognito) return;
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty || cleanUrl == 'about:blank') return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = await _readList(_kHistory);
    list.removeWhere((e) => '${e['url'] ?? ''}' == cleanUrl);
    list.insert(
      0,
      BrowserHistoryEntry(
        id: 'hist_${now}_${cleanUrl.hashCode}',
        title: title.trim().isNotEmpty ? title.trim() : cleanUrl,
        url: cleanUrl,
        visitedAt: now,
        favicon: favicon,
      ).toMap(),
    );
    if (list.length > 300) list.removeRange(300, list.length);
    await _writeList(_kHistory, list);
  }

  Future<void> deleteHistoryItem(String id) async {
    final list = await _readList(_kHistory);
    list.removeWhere((e) => '${e['id'] ?? ''}' == id);
    await _writeList(_kHistory, list);
  }

  Future<void> clearHistory() => _writeList(_kHistory, const []);

  Future<BrowserDomainConfig?> getDomainConfig(String host) async {
    final normalized = host.toLowerCase().trim();
    if (normalized.isEmpty) return null;
    final list = await _readList(_kDomainConfigs);
    for (final m in list) {
      if ('${m['host'] ?? ''}'.toLowerCase().trim() == normalized) {
        return BrowserDomainConfig.fromMap(m);
      }
    }
    return null;
  }

  Future<void> saveDomainConfig(BrowserDomainConfig cfg) async {
    if (cfg.host.isEmpty) return;
    final list = await _readList(_kDomainConfigs);
    final idx = list.indexWhere((e) => '${e['host'] ?? ''}'.toLowerCase().trim() == cfg.host);
    if (idx >= 0) {
      list[idx] = cfg.toMap();
    } else {
      list.add(cfg.toMap());
    }
    await _writeList(_kDomainConfigs, list);
  }

  /// 利用书签配置的 `searchTemplate`（支持 `{query}` / `%s` / `**`）展开站内聚合搜索链接
  static List<Map<String, dynamic>> expandBookmarkSearch(
    String query,
    List<BrowserBookmark> bookmarks,
  ) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final encoded = Uri.encodeComponent(trimmed);
    final results = <Map<String, dynamic>>[];
    for (final bm in bookmarks) {
      final tpl = bm.searchTemplate.trim();
      if (tpl.isEmpty) continue;
      final lower = tpl.toLowerCase();
      if (!lower.startsWith('http://') && !lower.startsWith('https://')) continue;
      final resolved = tpl.contains('{query}')
          ? tpl.replaceAll('{query}', encoded)
          : tpl.contains('%s')
              ? tpl.replaceAll('%s', encoded)
              : tpl.contains('**')
                  ? tpl.replaceAll('**', encoded)
                  : '$tpl$encoded';
      results.add({
        'id': bm.id,
        'title': bm.title,
        'groupId': bm.groupId,
        'url': resolved,
      });
    }
    return results;
  }
}
