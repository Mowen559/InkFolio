import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/sync/sync_manager.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_network_guard.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_service.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_state.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('WebDAV 生命周期、流量守卫与云端删除检测测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      HttpOverrides.global = null;
      WebDavNetworkGuard.statusResolverOverride = null;
      tempDir = await Directory.systemTemp.createTemp('webdav_lifecycle_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'lifecycle.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      WebDavNetworkGuard.statusResolverOverride = null;
      SyncManager.instance.asyncPushDebounce = const Duration(seconds: 3);
      await SyncManager.instance.clearLocalWebDavConfig();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('1. pushDelta 仅上传轻量增量 JSON，绝不在每次编辑时重传全量快照或 .dcbackup', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      final uploadedPaths = <String>[];
      final sub = server.listen((req) async {
        await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.write('<?xml version="1.0"?><D:multistatus xmlns:D="DAV:"/>');
        } else if (req.method == 'PUT') {
          uploadedPaths.add(req.uri.path);
          req.response.statusCode = 201;
        } else {
          req.response.statusCode = 200;
        }
        await req.response.close();
      });

      try {
        final cfg = WebDavConfig(url: 'http://127.0.0.1:${server.port}/dav', remoteDir: '/deepcloud');
        await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'r1', title: '轻量规则', url: 'https://r1.test'));
        final res = await WebDavSyncService.instance.pushDelta(cfg);
        expect(res.success, isTrue);
        expect(uploadedPaths.length, equals(1));
        expect(uploadedPaths.first, contains('/deltas/delta_'));
        expect(uploadedPaths.any((p) => p.contains('deepcloud_sync_latest') || p.contains('.dcbackup')), isFalse);
      } finally {
        await sub.cancel();
        await server.close(force: true);
      }
    });

    test('2. 远端文件被删除后，再次拉取必须返回 cloudDeleted=true 并清晰提示', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      final files = <String, List<int>>{};
      bool rootDirDeleted = false;
      final sub = server.listen((req) async {
        final pth = req.uri.path;
        final body = await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        if (req.method == 'PROPFIND') {
          if (rootDirDeleted) {
            req.response.statusCode = 404;
          } else {
            req.response.statusCode = 207;
            final entries = files.keys
                .where((k) => pth.endsWith('/deltas/') ? k.contains('/deltas/') : !k.contains('/deltas/'))
                .map((k) => '<D:response><D:href>$k</D:href></D:response>')
                .join();
            req.response.write('<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">$entries</D:multistatus>');
          }
        } else if (req.method == 'PUT') {
          files[pth] = body;
          req.response.statusCode = 201;
        } else if (req.method == 'GET') {
          final hit = files[pth];
          req.response.statusCode = hit == null ? 404 : 200;
          if (hit != null) req.response.add(hit);
        } else {
          req.response.statusCode = 200;
        }
        await req.response.close();
      });

      try {
        final cfg = WebDavConfig(url: 'http://127.0.0.1:${server.port}/dav', remoteDir: '/deepcloud');
        await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'r_keep', title: '本地保留规则', url: 'https://k.test'));
        final pushRes = await WebDavSyncService.instance.pushBackup(cfg, includeCompanionZip: false);
        expect(pushRes.success, isTrue);

        // 模拟服务端删除全部备份文件
        files.clear();
        final pullDeltaRes = await WebDavSyncService.instance.pullDelta(cfg);
        expect(pullDeltaRes.success, isFalse);
        expect(pullDeltaRes.cloudDeleted, isTrue);
        expect(pullDeltaRes.message, contains('已被删除'));

        // 模拟整目录返回 404 时手动拉取恢复也应提示云端已删除
        rootDirDeleted = true;
        final pullBackupRes = await WebDavSyncService.instance.pullBackup(cfg);
        expect(pullBackupRes.success, isFalse);
        expect(pullBackupRes.cloudDeleted, isTrue);

        // 本地规则必须完整保留
        expect(await AppDatabase.instance.getRuleByTitle('本地保留规则'), isNotNull);

        // 重置游标后应清除 cloudDeleted 告警状态
        await WebDavSyncState.resetAllCursorsAndState(remoteDir: cfg.remoteDir);
        expect((await WebDavSyncState.load()).isCloudDeleted, isFalse);
      } finally {
        await sub.cancel();
        await server.close(force: true);
      }
    });

    test('3. Wi-Fi 守卫生效：开启 wifiOnly 且处于蜂窝网络时，非回环地址自动同步被阻止且不消耗流量', () async {
      WebDavNetworkGuard.statusResolverOverride = () async => const WebDavNetworkStatus(
            isConnected: true,
            isWifiOrEthernet: false,
            isMetered: true,
          );
      const cellularCfg = WebDavConfig(url: 'https://dav.jianguoyun.com/dav/', wifiOnly: true, autoSyncOnStartup: true);
      final guard = await WebDavNetworkGuard.canAutoSync(cellularCfg);
      expect(guard.allowed, isFalse);
      expect(guard.reason, contains('Wi-Fi'));

      const allowCellularCfg = WebDavConfig(url: 'https://dav.jianguoyun.com/dav/', wifiOnly: false);
      expect((await WebDavNetworkGuard.canAutoSync(allowCellularCfg)).allowed, isTrue);
    });

    test('4. 独立推拉游标：本端先 pushDelta 刷新推送游标后，仍能拉取对端更早生成的未读增量', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      final now = DateTime.now().millisecondsSinceEpoch;
      final peerDeltaTs = now - 30000;
      final peerDelta = DeltaChangeSet(
        deviceId: 'peer_pc',
        clientType: 'desktop',
        sinceTimestamp: 0,
        timestamp: peerDeltaTs,
        rules: DeltaEntityGroup(upserts: [
          {'id': 'r_peer_late', 'title': '迟到但未读的对端规则', 'url': 'https://p.test', 'updated_at': peerDeltaTs},
        ]),
      );

      final sub = server.listen((req) async {
        final pth = req.uri.path;
        await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          if (pth.endsWith('/deltas/')) {
            req.response.write('<?xml version="1.0"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>/dav/deepcloud/deltas/delta_peer_pc_$peerDeltaTs.json</D:href></D:response></D:multistatus>');
          } else {
            req.response.write('<?xml version="1.0"?><D:multistatus xmlns:D="DAV:"/>');
          }
        } else if (req.method == 'GET' && pth.contains('delta_peer_pc_')) {
          req.response.statusCode = 200;
          req.response.write(jsonEncode(peerDelta.toMap()));
        } else if (req.method == 'PUT') {
          req.response.statusCode = 201;
        } else {
          req.response.statusCode = 200;
        }
        await req.response.close();
      });

      try {
        final cfg = WebDavConfig(url: 'http://127.0.0.1:${server.port}/dav', remoteDir: '/deepcloud');
        await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'r_local', title: '本端先推规则', url: 'https://l.test'));
        final pushRes = await WebDavSyncService.instance.pushDelta(cfg);
        expect(pushRes.success, isTrue);

        // pushDelta 后 pullCursor 仍应停留在 0，从而不漏掉 peer_pc 更早时间戳的 delta
        final pullRes = await WebDavSyncService.instance.pullDelta(cfg);
        expect(pullRes.success, isTrue);
        expect(await AppDatabase.instance.getRuleByTitle('迟到但未读的对端规则'), isNotNull);
      } finally {
        await sub.cancel();
        await server.close(force: true);
      }
    });

    test('5. 导入远端快照后抑制反向推送回调，且收藏与订阅源墓碑同样阻断复活', () async {
      int callbackCount = 0;
      AppDatabase.instance.onUserDataChanged = () => callbackCount++;
      AppDatabase.instance.onUrgentUserDataChanged = () => callbackCount++;

      await AppDatabase.instance.addFavorite(id: 'fav_del_1', ruleTitle: 'r', title: '待删收藏', detailUrl: 'https://fav/1');
      await AppDatabase.instance.removeFavorite('fav_del_1');
      callbackCount = 0;

      await AppDatabase.instance.importSnapshot({
        'version': 1,
        'favorites': [
          {'id': 'fav_del_1', 'rule_title': 'r', 'title': '待删收藏', 'detail_url': 'https://fav/1', 'create_time': 1000},
        ],
      });
      expect(callbackCount, equals(0), reason: '拉取快照期间不应触发 onUserDataChanged 反弹推送');
      expect(await AppDatabase.instance.isFavorite('fav_del_1'), isFalse, reason: '收藏墓碑应阻止快照复活已删收藏');
    });
  });
}
