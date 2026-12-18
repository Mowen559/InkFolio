import 'dart:convert';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;
import '../config/app_settings.dart';
import '../config/appearance_config_service.dart';
import '../config/danmaku_preferences.dart';
import '../config/download_preferences.dart';
import '../database/app_database.dart';
import '../database/sync_tombstone_helper.dart';
import '../toolkits/capability_base_registry.dart';
import '../toolkits/dsl_resource_pack_store.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/toolkit_models.dart';
import 'sync_storage_filter.dart';
import 'webdav_restore_helper.dart';

/// WebDAV V2 分域三路合并执行器（逐条 LWW + 墓碑过滤，绝不整数组互相覆盖）
class WebDavDomainMerger {
  WebDavDomainMerger._();

  static Future<void> applyPreferencesMap(Map<String, dynamic> remotePrefs) async {
    final db = AppDatabase.instance;
    final remoteTs = (remotePrefs['updatedAt'] as num?)?.toInt() ?? 0;
    final localTs = int.tryParse(await db.getVar('sys_domain_sync_pref_updated_at') ?? '0') ?? 0;
    if (remoteTs > 0 && localTs > 0 && localTs >= remoteTs) return;

    final app = remotePrefs['app'];
    if (app is Map) {
      Future<void> putBool(String k, dynamic v) async {
        if (v is bool) await db.putVar(k, v ? '1' : '0');
      }

      await putBool(AppSettings.keyHideRuleSearchInput, app['hideRuleSearchInput']);
      await putBool(AppSettings.keyAutoDetectClipboard, app['autoDetectClipboard']);
      await putBool(AppSettings.keyEnableMultiLineAggregation, app['enableMultiLineAggregation']);
      await putBool(AppSettings.keyAutoPlayOnDetailEnter, app['autoPlayOnDetailEnter']);
      await putBool(AppSettings.keyCenterPlayerBottomControls, app['centerPlayerBottomControls']);
      await putBool(AppSettings.keyDanmakuEnabled, app['danmakuEnabled']);
      if (app['danmakuDisplayArea'] is num) {
        await db.putVar(AppSettings.keyDanmakuDisplayArea, '${app['danmakuDisplayArea']}');
      }
      if (app['playerAudioDelayMs'] is num) {
        await db.putVar(AppSettings.keyPlayerAudioDelayMs, '${(app['playerAudioDelayMs'] as num).toInt()}');
      }
      if (app['tvHwdecMode'] != null) {
        await db.putVar(AppSettings.keyTvHwdecMode, '${app['tvHwdecMode']}');
      }
      if (app['updateMirrorPrefix'] != null) {
        await db.putVar(AppSettings.keyUpdateMirrorPrefix, '${app['updateMirrorPrefix']}');
      }
      if (app['ruleHideSearchOverrides'] is Map) {
        await db.putVar(AppSettings.keyRuleHideSearchOverrides, jsonEncode(app['ruleHideSearchOverrides']));
      }
      if (app['ruleAggregationOverrides'] is Map) {
        await db.putVar(AppSettings.keyRuleAggregationOverrides, jsonEncode(app['ruleAggregationOverrides']));
      }
    }

    if (remotePrefs['appearance'] is Map) {
      await db.putVar(AppearanceConfigService.storageKey, jsonEncode(remotePrefs['appearance']));
    }
    final dm = remotePrefs['danmaku'];
    if (dm is Map) {
      if (dm['speed'] is num) await db.putVar(DanmakuPreferences.keyDanmakuSpeed, '${dm['speed']}');
      if (dm['colorMode'] != null) await db.putVar(DanmakuPreferences.keyDanmakuColorMode, '${dm['colorMode']}');
    }
    final dl = remotePrefs['download'];
    if (dl is Map) {
      if (dl['maxConcurrentTasks'] is num) {
        await db.putVar(DownloadPreferences.keyMaxConcurrentTasks, '${(dl['maxConcurrentTasks'] as num).toInt()}');
      }
      if (dl['hlsSegmentThreads'] is num) {
        await db.putVar(DownloadPreferences.keyHlsSegmentThreads, '${(dl['hlsSegmentThreads'] as num).toInt()}');
      }
    }
    if (remoteTs > 0) {
      await db.putVar('sys_domain_sync_pref_updated_at', '$remoteTs');
    }
    await AppSettings.instance.init(force: true);
    await AppearanceConfigService.instance.init(force: true);
    await DanmakuPreferences.instance.load(force: true);
    await DownloadPreferences.instance.load(force: true);
  }

  /// 按 `id` 逐条合并媒体源（结合删除墓碑与 `updatedAtMs`，保留本机私有凭据）
  static Future<void> mergeSources(List<dynamic> remoteItems) async {
    final db = AppDatabase.instance;
    final current = await DslResourceSourceStore.loadAll();
    final byId = <String, ToolkitResourceEntry>{for (final e in current) e.id: e};

    await db.runWithDb((sqlite) async {
      for (final existing in current) {
        if (await SyncTombstoneHelper.isSupersededByTombstone(
          sqlite,
          'dsl_resource_sources',
          existing.id,
          existing.updatedAtMs,
          entityTitle: existing.title,
        )) {
          byId.remove(existing.id);
        }
      }
      for (final raw in remoteItems) {
        if (raw is! Map) continue;
        final inc = ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(raw));
        if (inc.id.isEmpty || inc.title.isEmpty) continue;
        if (await SyncTombstoneHelper.isSupersededByTombstone(
          sqlite,
          'dsl_resource_sources',
          inc.id,
          inc.updatedAtMs,
          entityTitle: inc.title,
        )) {
          byId.remove(inc.id);
          continue;
        }
        final existing = byId[inc.id];
        if (existing == null) {
          byId[inc.id] = inc;
        } else if (inc.updatedAtMs > existing.updatedAtMs) {
          byId[inc.id] = inc.copyWith(
            username: existing.username.isNotEmpty ? existing.username : inc.username,
            secret: existing.secret.isNotEmpty ? existing.secret : inc.secret,
          );
        }
      }
    });

    final merged = byId.values.toList()..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    await db.putVar(DslResourceSourceStore.storageKey, jsonEncode(merged.map((e) => e.toJson()).toList()));
  }

  /// 按 `id` 逐条合并资源包
  static Future<void> mergePacks(List<dynamic> remoteItems) async {
    final db = AppDatabase.instance;
    final current = await DslResourcePackStore.loadAll();
    final byId = <String, DslResourcePack>{for (final p in current) p.id: p};

    await db.runWithDb((sqlite) async {
      for (final existing in current) {
        if (await SyncTombstoneHelper.isSupersededByTombstone(
          sqlite,
          'dsl_resource_packs',
          existing.id,
          existing.updatedAtMs,
          entityTitle: existing.title,
        )) {
          byId.remove(existing.id);
        }
      }
      for (final raw in remoteItems) {
        if (raw is! Map) continue;
        final inc = DslResourcePack.fromJson(Map<String, dynamic>.from(raw));
        if (inc.id.isEmpty || inc.title.isEmpty) continue;
        if (await SyncTombstoneHelper.isSupersededByTombstone(
          sqlite,
          'dsl_resource_packs',
          inc.id,
          inc.updatedAtMs,
          entityTitle: inc.title,
        )) {
          byId.remove(inc.id);
          continue;
        }
        final existing = byId[inc.id];
        if (existing == null || inc.updatedAtMs > existing.updatedAtMs) {
          byId[inc.id] = inc;
        }
      }
    });

    final merged = byId.values.toList()..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    await db.putVar(DslResourcePackStore.storageKey, jsonEncode(merged.map((p) => p.toJson()).toList()));
  }

  /// 合并能力底座注册与启停状态
  static Future<void> mergeCapabilities(List<dynamic> remoteItems) async {
    final reg = CapabilityBaseRegistry.instance;
    await reg.ensureLoaded();
    for (final raw in remoteItems) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final key = '${map['key'] ?? ''}'.trim();
      final ruleId = '${map['ruleId'] ?? key}'.trim();
      final appId = '${map['appId'] ?? ''}'.trim();
      final title = '${map['title'] ?? key}'.trim();
      if (key.isEmpty || title.isEmpty) continue;
      await reg.upsertEntryFromSync(
        CapabilityBaseEntry(
          key: key,
          ruleId: ruleId,
          appId: appId,
          title: title,
          roles: (map['roles'] is List) ? (map['roles'] as List).map((e) => '$e').toList() : const [],
          customRoles: (map['customRoles'] is List) ? (map['customRoles'] as List).map((e) => '$e').toList() : const [],
          description: '${map['description'] ?? ''}',
          source: '${map['source'] ?? 'sync'}',
          registeredAtMs: (map['registeredAtMs'] as num?)?.toInt() ?? 0,
        ),
      );
      if (appId.isNotEmpty && map['enabled'] is bool) {
        await reg.setCapabilityEnabled(appId, map['enabled'] == true);
      }
    }
  }

  /// 合并断点续播进度 (`play_pos:<key>`)，仅更新较新时间戳
  static Future<void> mergePlayProgress(List<dynamic> remoteItems) async {
    final db = AppDatabase.instance;
    await db.runWithDb((sqlite) async {
      final cols = await WebDavRestoreHelper.getTableColumns(sqlite, 'hk_storage');
      final hasUpdatedAt = cols.contains('updated_at');
      for (final raw in remoteItems) {
        if (raw is! Map) continue;
        final key = '${raw['key'] ?? ''}'.trim();
        final value = '${raw['value'] ?? ''}';
        final remoteTs = (raw['updateTime'] as num?)?.toInt() ?? 0;
        if (!SyncStorageFilter.isPlayProgressKey(key) || value.isEmpty) continue;
        final rows = await sqlite.query('hk_storage', where: 'storage_key = ?', whereArgs: [key], limit: 1);
        final localTs = rows.isEmpty
            ? 0
            : ((rows.first['updated_at'] as num?)?.toInt() ?? (rows.first['update_time'] as num?)?.toInt() ?? 0);
        if (rows.isEmpty || remoteTs > localTs) {
          await sqlite.insert(
            'hk_storage',
            {
              'storage_key': key,
              'storage_value': value,
              'update_time': remoteTs > 0 ? remoteTs : DateTime.now().millisecondsSinceEpoch,
              if (hasUpdatedAt) 'updated_at': remoteTs > 0 ? remoteTs : DateTime.now().millisecondsSinceEpoch,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }

  /// 合并普通 KV（跳过黑名单及分域专属键）
  static Future<void> mergeStorageKv(List<dynamic> remoteItems) async {
    final db = AppDatabase.instance;
    await db.runWithDb((sqlite) async {
      final cols = await WebDavRestoreHelper.getTableColumns(sqlite, 'hk_storage');
      final hasUpdatedAt = cols.contains('updated_at');
      for (final raw in remoteItems) {
        if (raw is! Map) continue;
        final key = '${raw['key'] ?? ''}'.trim();
        final value = '${raw['value'] ?? ''}';
        final remoteTs = (raw['updateTime'] as num?)?.toInt() ?? 0;
        if (key.isEmpty ||
            SyncStorageFilter.isLocalOnlyStorageKey(key) ||
            SyncStorageFilter.domainManagedStorageKeys.contains(key)) {
          continue;
        }
        final rows = await sqlite.query('hk_storage', where: 'storage_key = ?', whereArgs: [key], limit: 1);
        final localTs = rows.isEmpty
            ? 0
            : ((rows.first['updated_at'] as num?)?.toInt() ?? (rows.first['update_time'] as num?)?.toInt() ?? 0);
        if (rows.isEmpty || remoteTs > localTs) {
          await sqlite.insert(
            'hk_storage',
            {
              'storage_key': key,
              'storage_value': value,
              'update_time': remoteTs > 0 ? remoteTs : DateTime.now().millisecondsSinceEpoch,
              if (hasUpdatedAt) 'updated_at': remoteTs > 0 ? remoteTs : DateTime.now().millisecondsSinceEpoch,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }
}
