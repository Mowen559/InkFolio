import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/sync/cloud_account_sync_service.dart';
import 'package:deepcloud_mobile/core/sync/sync_manager.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_domain_sync_service.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_state.dart';
import 'package:deepcloud_mobile/core/toolkits/capability_base_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

Future<Database> _openFreshDb(String path) => databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 9,
        singleInstance: false,
        onCreate: DatabaseSchemaMigrator.createDB,
        onOpen: DatabaseSchemaMigrator.onOpen,
      ),
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('WebDAV V2 Domain Sync & Multi-Account Cloud Sync', () {
    late Directory tempDir;
    late Database dbA;

    setUp(() async {
      HttpOverrides.global = null;
      tempDir = await Directory.systemTemp.createTemp('dc_domain_sync_');
      dbA = await _openFreshDb(p.join(tempDir.path, 'dev_a.db'));
      AppDatabase.instance.setDatabaseForTesting(dbA);
      CapabilityBaseRegistry.instance.resetForTesting();
    });

    tearDown(() async {
      CapabilityBaseRegistry.instance.resetForTesting();
      AppDatabase.instance.setDatabaseForTesting(null);
      await dbA.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('WebDAV V2 按域合并媒体源/历史/收藏/断点与单规则，无 ETag 与 PROPFIND 仍双端互不覆写', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => server.close(force: true));
      final files = <String, List<int>>{};
      final methodsSeen = <String>[];
      final getPaths = <String>[];

      server.listen((req) async {
        methodsSeen.add(req.method);
        final body = await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        final pth = req.uri.path;
        if (req.method == 'MKCOL') {
          req.response.statusCode = 201;
        } else if (req.method == 'PUT') {
          files[pth] = body;
          req.response.statusCode = 201;
        } else if (req.method == 'GET') {
          getPaths.add(pth);
          final hit = files[pth];
          req.response.statusCode = hit == null ? 404 : 200;
          if (hit != null) req.response.add(hit);
        } else {
          req.response.statusCode = 405;
        }
        await req.response.close();
      });

      final cfg = WebDavConfig(url: 'http://127.0.0.1:${server.port}/dav', remoteDir: '/deepcloud');

      // 设备 A 写入各类数据并首次 V2 同步
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(id: 'src_a', kind: 'cms', title: '设备A影视源', baseUrl: 'https://a.example'),
      );
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'rule_a', title: '扩展规则A', url: 'https://ra.example'),
      );
      await AppDatabase.instance.addFavorite(
        id: 'fav_a',
        ruleTitle: '扩展规则A',
        title: '收藏剧集A',
        detailUrl: 'https://fav.example/a',
      );
      await AppDatabase.instance.recordHistory(
        ruleTitle: '扩展规则A',
        seriesTitle: '示例连续剧',
        episodeTitle: '第1集',
        detailUrl: 'https://hist.example/1',
        videoUrl: 'https://cdn.example/1.m3u8',
        progress: 180000,
        duration: 600000,
      );
      await AppDatabase.instance.putVar('play_pos:ep1', '185');
      await AppSettings.instance.setEnableMultiLineAggregation(true);

      final resA = await WebDavDomainSyncService.instance.sync(cfg, migrateLegacyIfAbsent: false);
      expect(resA.success, isTrue);
      expect(methodsSeen, isNot(contains('PROPFIND')));
      expect(files.keys.any((k) => k.endsWith('/sync_v2/manifest.json')), isTrue);
      expect(files.keys.any((k) => k.endsWith('/sync_v2/domains/sources.json')), isTrue);
      expect(files.keys.any((k) => k.endsWith('/sync_v2/domains/play_progress.json')), isTrue);

      // 切换至设备 B（独立 SQLite），先写入自己的 src_b 再同步
      final dbB = await _openFreshDb(p.join(tempDir.path, 'dev_b.db'));
      addTearDown(() => dbB.close());
      AppDatabase.instance.setDatabaseForTesting(dbB);
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(id: 'src_b', kind: 'live_playlist', title: '设备B直播源', baseUrl: 'https://b.example/live.m3u'),
      );

      getPaths.clear();
      final resB = await WebDavDomainSyncService.instance.sync(cfg, migrateLegacyIfAbsent: false);
      expect(resB.success, isTrue);

      final mergedSources = await DslResourceSourceStore.loadAll();
      expect(mergedSources.map((e) => e.id).toSet(), {'src_a', 'src_b'});
      expect(await AppDatabase.instance.getRuleByTitle('扩展规则A'), isNotNull);
      expect(await AppDatabase.instance.isFavorite('fav_a'), isTrue);
      expect(await AppDatabase.instance.getVar('play_pos:ep1'), '185');
      final histB = await AppDatabase.instance.getHistoryList();
      expect(histB.any((h) => h['series_title'] == '示例连续剧'), isTrue);

      // 验证源删除墓碑在 V2 下传播不复活
      await DslResourceSourceStore.remove('src_a');
      final resB2 = await WebDavDomainSyncService.instance.sync(cfg, migrateLegacyIfAbsent: false);
      expect(resB2.success, isTrue);

      AppDatabase.instance.setDatabaseForTesting(dbA);
      final resA2 = await WebDavDomainSyncService.instance.sync(cfg, migrateLegacyIfAbsent: false);
      expect(resA2.success, isTrue);
      final afterDelete = await DslResourceSourceStore.loadAll();
      expect(afterDelete.map((e) => e.id), ['src_b']);

      // 再次同步若无变化，不触发单条规则重复下载
      getPaths.clear();
      await WebDavDomainSyncService.instance.sync(cfg, migrateLegacyIfAbsent: false);
      expect(getPaths.where((p) => p.contains('/domains/rules/')), isEmpty);
    });

    test('CloudAccountSyncService 只同步核心能力/收藏/设置，绝不上传历史或媒体源，且严格隔离多账号游标', () async {
      // 写入各类数据：包含不应上云的历史记录与重型媒体源，以及应上云的底座/收藏/设置
      await AppDatabase.instance.recordHistory(
        ruleTitle: '示例源',
        seriesTitle: '重型历史片',
        episodeTitle: '第10集',
        detailUrl: 'https://hist.example/10',
        videoUrl: 'https://cdn.example/10.m3u8',
      );
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(id: 'src_heavy', kind: 'cms', title: '重型媒体源', baseUrl: 'https://src.example'),
      );
      await AppDatabase.instance.addFavorite(
        id: 'fav_light_1',
        ruleTitle: '示例源',
        title: '轻收藏条目',
        detailUrl: 'https://fav.example/light1',
      );
      await CapabilityBaseRegistry.instance.upsertEntryFromSync(
        const CapabilityBaseEntry(key: 'cap_player', ruleId: 'cap_player', appId: 'cap_player', title: '核心播放器底座'),
      );

      final uploadedEntities = <String>[];
      final requestedCursors = <String>[];

      Future<Response<dynamic>?> mockReq(String method, String path, {dynamic data}) async {
        final opts = RequestOptions(path: path);
        if (method == 'GET' && path.startsWith('/api/v1/user/preferences')) {
          return Response(requestOptions: opts, statusCode: 200, data: {'code': '200', 'data': null});
        }
        if (method == 'PUT' && path == '/api/v1/user/preferences') {
          return Response(requestOptions: opts, statusCode: 200, data: {'code': '200', 'data': {'value': '{}'}});
        }
        if (method == 'GET' && path.startsWith('/api/v1/media/sync/pull')) {
          final uri = Uri.parse('http://mock$path');
          final cursor = uri.queryParameters['cursor'] ?? '0';
          requestedCursors.add(cursor);
          if (requestedCursors.length == 2 && cursor == '0') {
            // 账号 u202 首次拉取从游标 0 返回它自己的收藏
            return Response(
              requestOptions: opts,
              statusCode: 200,
              data: {
                'nextCursor': 99,
                'hasMore': false,
                'changes': [
                  {
                    'id': 'fav_u202',
                    'entity': 'media_favorite',
                    'updatedAt': 1766000000000,
                    'deleted': false,
                    'payload': {'id': 'fav_u202', 'ruleTitle': '测试', 'title': '账号B收藏', 'detailUrl': 'https://b.fav'},
                  }
                ],
              },
            );
          }
          return Response(requestOptions: opts, statusCode: 200, data: {'nextCursor': 42, 'hasMore': false, 'changes': []});
        }
        if (method == 'POST' && path == '/api/v1/media/sync/push') {
          final records = (data as Map)['records'] as List;
          for (final r in records) {
            uploadedEntities.add('${(r as Map)['entity']}');
          }
          return Response(requestOptions: opts, statusCode: 200, data: {'accepted': records.length, 'skipped': 0, 'serverSeq': 42});
        }
        return Response(requestOptions: opts, statusCode: 404);
      }

      // 账号 A (u101)
      final syncA = await CloudAccountSyncService.instance.syncForCurrentUser(
        userIdOverride: 'u101',
        loggedInOverride: true,
        requestOverride: mockReq,
      );
      expect(syncA.success, isTrue);
      expect(uploadedEntities.toSet(), {'capability_base', 'media_favorite'});
      expect(uploadedEntities.any((e) => e.contains('history') || e.contains('source')), isFalse);
      expect(await AppDatabase.instance.getVar(CloudAccountSyncService.cursorKeyForUser('u101')), '42');

      // 切换到账号 B (u202)：必须从 cursor=0 独立起始，且收到 u202 专属收藏
      final syncB = await CloudAccountSyncService.instance.syncForCurrentUser(
        userIdOverride: 'u202',
        loggedInOverride: true,
        requestOverride: mockReq,
      );
      expect(syncB.success, isTrue);
      expect(requestedCursors, ['0', '0']);
      expect(await AppDatabase.instance.isFavorite('fav_u202'), isTrue);
      expect(await AppDatabase.instance.getVar(CloudAccountSyncService.cursorKeyForUser('u202')), '99');
      expect(await AppDatabase.instance.getVar(CloudAccountSyncService.cursorKeyForUser('u101')), '42');
    });

    test('SyncManager resetSyncState 同步清理 V2 域哈希记录', () async {
      await WebDavSyncState.save(const WebDavSyncState(
        hasSyncedBefore: true,
        lastV2SyncedAt: 123456,
        syncV2Hashes: {'sources': 'abc'},
      ));
      await SyncManager.instance.resetSyncState();
      final state = await WebDavSyncState.load();
      expect(state.lastV2SyncedAt, 0);
      expect(state.syncV2Hashes, isEmpty);
    });
  });
}
