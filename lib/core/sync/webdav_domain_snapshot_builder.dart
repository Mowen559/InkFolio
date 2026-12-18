import '../config/app_settings.dart';
import '../config/appearance_config_service.dart';
import '../config/danmaku_preferences.dart';
import '../config/download_preferences.dart';
import '../database/app_database.dart';
import '../database/resilient_table_loader.dart';
import '../database/rule_dao_resilient_loader.dart';
import '../database/sync_rule_payload_optimizer.dart';
import '../database/sync_timestamp_helper.dart';
import '../toolkits/capability_base_registry.dart';
import '../toolkits/dsl_resource_pack_store.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../together/together_bookmark_store.dart';
import 'sync_storage_filter.dart';
import 'webdav_domain_sync_models.dart';

/// 本地分域快照数据载荷包
class DomainSnapshotBundle {
  final WebDavSyncManifestV2 manifest;
  final Map<String, Map<String, dynamic>> domainPayloads;
  final List<WebDavRuleIndexItem> ruleIndexItems;
  final Map<String, Map<String, dynamic>> rulePayloadsById;
  final Map<String, int> stats;

  const DomainSnapshotBundle({
    required this.manifest,
    required this.domainPayloads,
    required this.ruleIndexItems,
    required this.rulePayloadsById,
    required this.stats,
  });
}

/// WebDAV V2 分域快照构建器（按领域分片导出，严格过滤设备私密凭据）
class WebDavDomainSnapshotBuilder {
  WebDavDomainSnapshotBuilder._();

  static const String _prefUpdatedAtKey = 'sys_domain_sync_pref_updated_at';

  static Future<Map<String, dynamic>> exportPreferencesMap() async {
    final db = AppDatabase.instance;
    await AppSettings.instance.init();
    await AppearanceConfigService.instance.init();
    await DanmakuPreferences.instance.load();
    await DownloadPreferences.instance.load();
    final prefUpdated = int.tryParse(await db.getVar(_prefUpdatedAtKey) ?? '0') ?? 0;

    return {
      'updatedAt': prefUpdated > 0 ? prefUpdated : DateTime.now().millisecondsSinceEpoch,
      'app': {
        'hideRuleSearchInput': AppSettings.instance.hideRuleSearchInput,
        'ruleHideSearchOverrides': AppSettings.instance.ruleHideSearchOverrides,
        'autoDetectClipboard': AppSettings.instance.autoDetectClipboard,
        'enableMultiLineAggregation': AppSettings.instance.enableMultiLineAggregation,
        'ruleAggregationOverrides': AppSettings.instance.ruleAggregationOverrides,
        'autoPlayOnDetailEnter': AppSettings.instance.autoPlayOnDetailEnter,
        'centerPlayerBottomControls': AppSettings.instance.centerPlayerBottomControls,
        'danmakuEnabled': AppSettings.instance.danmakuEnabled,
        'danmakuDisplayArea': AppSettings.instance.danmakuDisplayArea,
        'playerAudioDelayMs': AppSettings.instance.playerAudioDelayMs,
        'tvHwdecMode': AppSettings.instance.tvHwdecMode,
        'updateMirrorPrefix': AppSettings.instance.updateMirrorPrefix,
      },
      'appearance': AppearanceConfigService.instance.toJsonMap(),
      'danmaku': {
        'speed': DanmakuPreferences.instance.danmakuSpeed,
        'colorMode': DanmakuPreferences.instance.colorMode.key,
      },
      'download': {
        'maxConcurrentTasks': DownloadPreferences.instance.maxConcurrentTasks,
        'hlsSegmentThreads': DownloadPreferences.instance.hlsSegmentThreads,
      },
      'together': await exportTogetherMap(),
    };
  }

  /// 导出一起听看（永久书签、中继偏好与当前会话）供跨端云同步与 WebDAV 快照复用
  static Future<Map<String, dynamic>> exportTogetherMap({
    TogetherBookmarkStore? store,
  }) async {
    final targetStore = store ?? TogetherBookmarkStore();
    final bookmarks = await targetStore.loadBookmarks();
    final relaySettings = await targetStore.loadRelaySettings();
    final activeSession = await targetStore.loadActiveSession();
    return {
      'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
      'relaySettings': relaySettings.toJson(),
      if (activeSession != null) 'activeSession': activeSession.toJson(),
    };
  }

  static Future<List<Map<String, dynamic>>> exportCapabilitiesList() async {
    await CapabilityBaseRegistry.instance.ensureLoaded();
    final rules = await AppDatabase.instance.getAllRuleMetadata();
    final snaps = CapabilityBaseRegistry.instance.buildSnapshots(rules);
    return snaps
        .map((s) => {
              'key': s.key,
              'ruleId': s.ruleId,
              if (s.appId.isNotEmpty) 'appId': s.appId,
              'title': s.title,
              'roles': s.roles,
              if (s.description.isNotEmpty) 'description': s.description,
              'source': s.source,
              'enabled': s.enabled,
              'registeredAtMs':
                  CapabilityBaseRegistry.instance.entryForKeys([s.key, s.appId, s.ruleId])?.registeredAtMs ?? 0,
            })
        .toList();
  }

  static Future<DomainSnapshotBundle> buildAll({String? deviceIdOverride}) async {
    final db = AppDatabase.instance;
    final devId = deviceIdOverride ?? await db.getDeviceId();
    final now = DateTime.now().millisecondsSinceEpoch;

    final prefs = await exportPreferencesMap();
    final sources = (await DslResourceSourceStore.loadAll())
        .map((e) => e.toJson()..remove('secret')..remove('username'))
        .toList();
    final packs = (await DslResourcePackStore.loadAll()).map((p) => p.toJson()).toList();
    final capabilities = await exportCapabilitiesList();
    final favorites = await db.getAllFavorites();

    final rawStorage = await db.runWithDb((sqlite) => ResilientTableLoader.queryStorageSafe(sqlite));
    final history = await db.runWithDb((sqlite) => ResilientTableLoader.queryHistorySafe(
          sqlite,
          orderBy: 'update_time DESC',
          limit: 500,
        ));
    final tombstones = await db.exportAllTombstones();

    final playProgress = <Map<String, dynamic>>[];
    final storageKv = <Map<String, dynamic>>[];
    for (final row in rawStorage) {
      final k = row['storage_key']?.toString() ?? '';
      if (k.isEmpty) continue;
      if (SyncStorageFilter.isPlayProgressKey(k)) {
        playProgress.add({
          'key': k,
          'value': row['storage_value']?.toString() ?? '',
          'updateTime': SyncTimestampHelper.maxTimestamp(row, const ['updated_at', 'update_time']),
        });
        continue;
      }
      if (SyncStorageFilter.isLocalOnlyStorageKey(k) ||
          SyncStorageFilter.domainManagedStorageKeys.contains(k)) {
        continue;
      }
      storageKv.add({
        'key': k,
        'value': row['storage_value']?.toString() ?? '',
        'updateTime': SyncTimestampHelper.maxTimestamp(row, const ['updated_at', 'update_time']),
      });
    }

    final rawRules = await db.runWithDb((sqlite) async {
      final cols = await sqlite.rawQuery('PRAGMA table_info(hk_rules)');
      final hasIsDeleted = cols.any((c) => c['name']?.toString() == 'is_deleted');
      return RuleDaoResilientLoader.queryRulesBatched(
        sqlite,
        where: hasIsDeleted ? 'is_deleted = 0 OR is_deleted IS NULL' : null,
      );
    });

    final ruleIndexItems = <WebDavRuleIndexItem>[];
    final rulePayloadsById = <String, Map<String, dynamic>>{};
    for (final r in rawRules) {
      final compact = SyncRulePayloadOptimizer.compactOutgoingRule(Map<String, dynamic>.from(r));
      final id = '${compact['id'] ?? ''}'.trim();
      final title = '${compact['title'] ?? ''}'.trim();
      if (id.isEmpty || title.isEmpty) continue;
      final file = WebDavDomainCodec.safeRuleFileName(id);
      final hash = WebDavDomainCodec.sha256Json(compact);
      final updatedAt = SyncTimestampHelper.pickTimestamp(compact, const ['updated_at', 'create_time']);
      rulePayloadsById[id] = compact;
      ruleIndexItems.add(WebDavRuleIndexItem(
        id: id,
        title: title,
        file: file,
        hash: hash,
        updatedAt: updatedAt,
      ));
    }
    ruleIndexItems.sort((a, b) => a.id.compareTo(b.id));

    final domainPayloads = <String, Map<String, dynamic>>{
      'preferences': prefs,
      'sources': {'items': sources},
      'packs': {'items': packs},
      'capabilities': {'items': capabilities},
      'history': {'items': history},
      'favorites': {'items': favorites},
      'play_progress': {'items': playProgress},
      'storage_kv': {'items': storageKv},
      'tombstones': {'items': tombstones},
      'rules_index': {'items': ruleIndexItems.map((e) => e.toJson()).toList()},
    };

    const fileMap = <String, String>{
      'preferences': 'domains/preferences.json',
      'sources': 'domains/sources.json',
      'packs': 'domains/packs.json',
      'capabilities': 'domains/capabilities.json',
      'history': 'domains/history.json',
      'favorites': 'domains/favorites.json',
      'play_progress': 'domains/play_progress.json',
      'storage_kv': 'domains/storage_kv.json',
      'tombstones': 'domains/tombstones.json',
      'rules_index': 'domains/rules_index.json',
    };

    final metaMap = <String, WebDavDomainFileMeta>{};
    for (final entry in domainPayloads.entries) {
      final key = entry.key;
      final payload = entry.value;
      final listCount = payload['items'] is List ? (payload['items'] as List).length : 1;
      metaMap[key] = WebDavDomainFileMeta(
        file: fileMap[key]!,
        hash: WebDavDomainCodec.sha256Json(payload),
        updatedAt: now,
        count: listCount,
      );
    }

    final stats = <String, int>{
      'sources': sources.length,
      'packs': packs.length,
      'capabilities': capabilities.length,
      'rules': ruleIndexItems.length,
      'history': history.length,
      'favorites': favorites.length,
      'play_progress': playProgress.length,
    };

    return DomainSnapshotBundle(
      manifest: WebDavSyncManifestV2(
        schemaVersion: 2,
        updatedAt: now,
        deviceId: devId,
        domains: metaMap,
      ),
      domainPayloads: domainPayloads,
      ruleIndexItems: ruleIndexItems,
      rulePayloadsById: rulePayloadsById,
      stats: stats,
    );
  }
}
