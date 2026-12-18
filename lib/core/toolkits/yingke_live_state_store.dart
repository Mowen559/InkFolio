import 'dart:convert';

import '../database/app_database.dart';

/// App-scoped local state for Yingke live browsing; channel records omit URLs and headers.
class YingkeLiveStateStore {
  YingkeLiveStateStore._();

  static const int version = 1;
  static const String prefKey = 'yingkeLiveStateV1';
  static String storageKey(String appId) => 'dsl_app_pref:${appId.trim()}';
  static final Map<String, Map<String, dynamic>> _stateCache = {};
  static int _stateDbEpoch = -1;
  static int _stateKvEpoch = -1;

  static void _syncStateCacheEpoch() {
    final de = AppDatabase.dbInstanceEpoch;
    final ke = AppDatabase.kvMutationEpoch;
    if (_stateDbEpoch != de || _stateKvEpoch != ke) {
      _stateCache.clear();
      _stateDbEpoch = de;
      _stateKvEpoch = ke;
    }
  }

  static Map<String, dynamic> emptyState() => {
        'version': version,
        'sources': <String, dynamic>{},
        'selectedSourceId': '',
        'selectedGroup': '',
        'selectedChannelKey': '',
        'favorites': <Map<String, dynamic>>[],
        'recent': <Map<String, dynamic>>[],
      };

  static Future<Map<String, dynamic>> load(String appId) async {
    _requireAppId(appId);
    _syncStateCacheEpoch();
    final cached = _stateCache[appId];
    if (cached != null) return _normalize(cached);
    final raw = await AppDatabase.instance.getVar(storageKey(appId));
    var out = emptyState();
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded[prefKey] is Map) {
          out = _normalize(Map<String, dynamic>.from(decoded[prefKey] as Map));
        }
      } catch (_) {}
    }
    _syncStateCacheEpoch();
    _stateCache[appId] = _normalize(out);
    return out;
  }

  static Future<Map<String, dynamic>> save(
    String appId,
    Map<String, dynamic> value,
  ) async {
    _requireAppId(appId);
    final normalized = _normalize(value);
    final prefs = await _loadPrefs(appId);
    prefs[prefKey] = normalized;
    await AppDatabase.instance.putVar(storageKey(appId), jsonEncode(prefs));
    _syncStateCacheEpoch();
    _stateCache[appId] = _normalize(normalized);
    return normalized;
  }

  static Future<Map<String, dynamic>> recordSourceLoad(
    String appId,
    String sourceId,
    int channelCount,
    String status, {
    int? atMs,
  }) async {
    final state = await load(appId);
    final sources = Map<String, dynamic>.from(state['sources'] as Map);
    sources[sourceId] = {
      'channelCount': channelCount < 0 ? 0 : channelCount,
      'status': status,
      'updatedAtMs': atMs ?? DateTime.now().millisecondsSinceEpoch,
    };
    return save(appId, {...state, 'sources': sources});
  }

  static Future<Map<String, dynamic>> setSelection(
    String appId, {
    required String sourceId,
    String group = '',
    String channelKey = '',
  }) async {
    final state = await load(appId);
    return save(appId, {
      ...state,
      'selectedSourceId': sourceId,
      'selectedGroup': group,
      'selectedChannelKey': channelKey,
    });
  }

  static Future<Map<String, dynamic>> toggleFavorite(
    String appId,
    Map<String, dynamic> channel,
  ) async {
    final state = await load(appId);
    final record = _channelRecord(channel);
    if (record['sourceId']!.isEmpty || record['channelKey']!.isEmpty) {
      return state;
    }
    final favorites = (state['favorites'] as List)
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
    final key = _recordKey(record);
    final existed = favorites.any((item) => _recordKey(item) == key);
    favorites.removeWhere((item) => _recordKey(item) == key);
    if (!existed) favorites.insert(0, record);
    return save(appId, {...state, 'favorites': favorites});
  }

  static Future<Map<String, dynamic>> recordWatched(
    String appId,
    Map<String, dynamic> channel,
  ) async {
    final state = await load(appId);
    final record = _channelRecord(channel)
      ..['watchedAtMs'] = DateTime.now().millisecondsSinceEpoch;
    if (record['sourceId']!.isEmpty || record['channelKey']!.isEmpty) {
      return state;
    }
    final recent = (state['recent'] as List)
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList()
      ..removeWhere((item) => _recordKey(item) == _recordKey(record));
    recent.insert(0, record);
    return save(appId, {...state, 'recent': recent});
  }

  static Future<Map<String, dynamic>> removeRecord(
    String appId,
    String collection,
    String sourceId,
    String channelKey,
  ) async {
    if (collection != 'favorites' && collection != 'recent') {
      return load(appId);
    }
    final state = await load(appId);
    final records = (state[collection] as List)
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) =>
            '${item['sourceId'] ?? ''}' != sourceId ||
            '${item['channelKey'] ?? ''}' != channelKey)
        .toList();
    return save(appId, {...state, collection: records});
  }

  static Map<String, dynamic> _normalize(Map<String, dynamic> value) {
    final storedVersion = int.tryParse('${value['version'] ?? 0}') ?? 0;
    if (storedVersion > version) return emptyState();
    final defaults = emptyState();
    final rawSources = value['sources'];
    final sources = <String, dynamic>{};
    if (rawSources is Map) {
      for (final entry in rawSources.entries) {
        if (entry.value is! Map) continue;
        final row = Map<String, dynamic>.from(entry.value as Map);
        sources['${entry.key}'] = {
          'channelCount': int.tryParse('${row['channelCount'] ?? 0}') ?? 0,
          'status': '${row['status'] ?? ''}',
          'updatedAtMs': int.tryParse('${row['updatedAtMs'] ?? 0}') ?? 0,
        };
      }
    }
    List<Map<String, dynamic>> records(String key, {int? limit}) {
      final raw = value[key];
      if (raw is! List) return <Map<String, dynamic>>[];
      final rows = raw
          .whereType<Map>()
          .map((row) => _channelRecord(Map<String, dynamic>.from(row)))
          .where((row) =>
              row['sourceId']!.isNotEmpty && row['channelKey']!.isNotEmpty)
          .toList();
      if (limit != null && rows.length > limit) {
        return rows.take(limit).toList();
      }
      return rows;
    }

    return {
      ...defaults,
      'sources': sources,
      'selectedSourceId': '${value['selectedSourceId'] ?? ''}',
      'selectedGroup': '${value['selectedGroup'] ?? ''}',
      'selectedChannelKey': '${value['selectedChannelKey'] ?? ''}',
      'favorites': records('favorites'),
      'recent': records('recent', limit: 30),
    };
  }

  static Map<String, dynamic> _channelRecord(Map<String, dynamic> value) => {
        'sourceId': '${value['sourceId'] ?? ''}',
        'channelKey': '${value['channelKey'] ?? value['id'] ?? ''}',
        'title': '${value['title'] ?? ''}',
        'group': '${value['group'] ?? value['badge'] ?? ''}',
        'sourceTitle': '${value['sourceTitle'] ?? ''}',
        if (value['watchedAtMs'] != null)
          'watchedAtMs': int.tryParse('${value['watchedAtMs']}') ?? 0,
      };

  static String _recordKey(Map<String, dynamic> value) =>
      '${value['sourceId'] ?? ''}\u001f${value['channelKey'] ?? ''}';

  static void _requireAppId(String appId) {
    if (appId.trim().isEmpty) throw ArgumentError.value(appId, 'appId');
  }

  static Future<Map<String, dynamic>> _loadPrefs(String appId) async {
    final raw = await AppDatabase.instance.getVar(storageKey(appId));
    if (raw == null || raw.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }
}
