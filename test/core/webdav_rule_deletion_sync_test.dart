import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/export/hiker_archive_export_service.dart';
import 'package:deepcloud_mobile/core/sync/sync_manager.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_restore_helper.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('WebDAV 规则删除同步与墓碑防复活复现测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      HttpOverrides.global = null;
      tempDir = await Directory.systemTemp.createTemp('webdav_del_sync_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'sync_test.db'),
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
      SyncManager.instance.asyncPushDebounce = const Duration(seconds: 3);
      await SyncManager.instance.clearLocalWebDavConfig();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('场景1: 未登录云通行证但已配置 WebDAV 时，删除规则应触发自动推送到 WebDAV', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      final received = <String, List<int>>{};
      final sub = server.listen((req) async {
        final body = await req.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.write('<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:"/>');
        } else if (req.method == 'PUT') {
          received[req.uri.path] = body;
          req.response.statusCode = 201;
        } else {
          req.response.statusCode = 200;
        }
        await req.response.close();
      });

      try {
        SyncManager.instance.asyncPushDebounce = const Duration(milliseconds: 50);
        AppDatabase.instance.onUserDataChanged = SyncManager.instance.scheduleAsyncWebDavPush;
        await SyncManager.instance.saveWebDavConfig(
          WebDavConfig(
            url: 'http://127.0.0.1:${server.port}/dav',
            username: 'u',
            password: 'p',
            remoteDir: '/deepcloud',
          ),
          syncToCloud: false,
        );

        await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'r_auto_del', title: '待删规则A', url: 'https://a.example'));
        await AppDatabase.instance.putVar('sys_last_sync_timestamp', '${DateTime.now().millisecondsSinceEpoch - 500}');
        await Future<void>.delayed(const Duration(milliseconds: 250));
        while (SyncManager.instance.isSyncing) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        received.clear();

        await AppDatabase.instance.deleteRule('r_auto_del');
        for (var i = 0; i < 40; i++) {
          if (received.keys.any((k) => k.contains('/deltas/delta_')) && !SyncManager.instance.isSyncing) break;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }

        expect(
          received.keys.any((k) => k.contains('/deltas/delta_')),
          isTrue,
          reason: '删除规则后应自动向 WebDAV 推送 delta 墓碑; received=${received.keys.toList()}, last=${SyncManager.instance.lastSyncResult?.message}, isSyncing=${SyncManager.instance.isSyncing}',
        );
        final deltaPath = received.keys.firstWhere((k) => k.contains('/deltas/delta_'));
        final deltaJson = jsonDecode(utf8.decode(received[deltaPath]!)) as Map<String, dynamic>;
        final deletes = ((deltaJson['changes'] as Map)['rules'] as Map)['deletes'] as List;
        expect(deletes.any((d) => d['title'] == '待删规则A'), isTrue);
      } finally {
        await sub.cancel();
        await server.close(force: true);
      }
    });

    test('场景2: 本地已删除规则后，从 WebDAV 拉取旧 JSON 或 .dcbackup 快照绝不复活该规则', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final staleTime = now - 60000;
      final rule = HikerRule(id: 'r_no_revive', title: '不可复活规则', url: 'https://r.example');
      await AppDatabase.instance.insertOrUpdateRule(rule);

      // 导出删除前的旧 .dcbackup 与 JSON 快照
      final backupFile = p.join(tempDir.path, 'stale.dcbackup');
      await HikerArchiveExportService.instance.exportToFile(
        backupFile,
        sandboxRootOverride: p.join(tempDir.path, 'sandbox'),
      );
      final staleZipBytes = await File(backupFile).readAsBytes();
      final staleSnapRaw = await AppDatabase.instance.exportSnapshot();
      final staleSnapshot = jsonDecode(jsonEncode(staleSnapRaw)) as Map<String, dynamic>;
      (staleSnapshot['rules'] as List).first['updated_at'] = staleTime;

      // 删除规则，写入墓碑
      await AppDatabase.instance.deleteRule(rule.id);
      expect(await AppDatabase.instance.getRuleByTitle('不可复活规则'), isNull);

      // 用旧 JSON 快照恢复（模拟拉取到滞后快照）
      await AppDatabase.instance.importSnapshot(staleSnapshot);
      expect(await AppDatabase.instance.getRuleByTitle('不可复活规则'), isNull, reason: 'importSnapshot 必须拦截已删除墓碑规则');

      // 用旧 .dcbackup 压缩包经 WebDavRestoreHelper 恢复
      await WebDavRestoreHelper.restoreFromZipBytes(
        staleZipBytes,
        'deepcloud_sync_latest.dcbackup',
        sandboxRootOverride: p.join(tempDir.path, 'sandbox'),
      );
      expect(await AppDatabase.instance.getRuleByTitle('不可复活规则'), isNull, reason: 'WebDAV .dcbackup 恢复必须尊重本地删除墓碑');
    });

    test('场景3: 端 A 删除规则并推送全量快照 (JSON/.dcbackup) 后，端 B (不同 ID 但同 title) 拉取恢复后必须同步删除', () async {
      // 模拟端 A 有 rule_a，删除后导出快照和 .dcbackup
      await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'id_device_a', title: '跨端同名规则', url: 'https://x.example'));
      await AppDatabase.instance.deleteRule('id_device_a');
      final exportedFromA = await AppDatabase.instance.exportSnapshot();
      expect((exportedFromA['rules'] as List), isEmpty);
      expect((exportedFromA['tombstones'] as List?), isNotNull);

      final dcPath = p.join(tempDir.path, 'from_a.dcbackup');
      await HikerArchiveExportService.instance.exportToFile(
        dcPath,
        sandboxRootOverride: p.join(tempDir.path, 'sandbox_a'),
      );
      final dcBytesFromA = await File(dcPath).readAsBytes();

      // 切换为端 B 数据库：端 B 拥有同名但不同 id 的规则（时间戳早于端 A 的删除时间）
      final dbB = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'sync_test_b.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      try {
        final olderTs = DateTime.now().millisecondsSinceEpoch - 60000;
        AppDatabase.instance.setDatabaseForTesting(dbB);
        await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'id_device_b', title: '跨端同名规则', url: 'https://x.example'));
        await dbB.update('hk_rules', {'updated_at': olderTs, 'create_time': olderTs}, where: 'id = ?', whereArgs: ['id_device_b']);
        expect(await AppDatabase.instance.getRuleByTitle('跨端同名规则'), isNotNull);

        // 端 B 通过 importSnapshot 恢复
        await AppDatabase.instance.importSnapshot(exportedFromA);
        expect(await AppDatabase.instance.getRuleByTitle('跨端同名规则'), isNull, reason: '端 B 应按快照 tombstones 按 title 同步删除');

        // 重放至端 B 并改用 WebDAV .dcbackup 恢复
        await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'id_device_b2', title: '跨端同名规则', url: 'https://x.example'));
        await dbB.update('hk_rules', {'updated_at': olderTs, 'create_time': olderTs}, where: 'id = ?', whereArgs: ['id_device_b2']);
        await WebDavRestoreHelper.restoreFromZipBytes(
          dcBytesFromA,
          'deepcloud_sync_latest.dcbackup',
          sandboxRootOverride: p.join(tempDir.path, 'sandbox_b'),
        );
        expect(await AppDatabase.instance.getRuleByTitle('跨端同名规则'), isNull, reason: '端 B 恢复 .dcbackup 时也应应用其中的 tombstones 删除');
      } finally {
        await dbB.close();
      }
    });

    test('场景4: 删除后重新保存/导入同名规则，updated_at 应刷新且不被旧墓碑误杀', () async {
      await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'reimport_1', title: '重装规则', url: 'https://re.example'));
      await AppDatabase.instance.deleteRule('reimport_1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'reimport_1', title: '重装规则', url: 'https://re.example/v2'));

      final delta = await AppDatabase.instance.exportDelta(sinceTimestamp: 0);
      final reimported = delta.rules.upserts.firstWhere((r) => r['title'] == '重装规则');
      expect((reimported['updated_at'] as num?)?.toInt() ?? 0, greaterThan(0));

      // 对端曾收到旧墓碑，再收到新的 reimported 增量，应允许更新复活
      final olderDel = (await AppDatabase.instance.exportDelta(sinceTimestamp: 0));
      final stalePeerDelta = DeltaChangeSet(
        deviceId: 'peer_dev',
        sinceTimestamp: 0,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        rules: DeltaEntityGroup(
          upserts: [reimported],
          deletes: olderDel.rules.deletes,
        ),
      );
      await AppDatabase.instance.applyDelta(
        DeltaChangeSet(
          deviceId: 'other_dev',
          sinceTimestamp: 0,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          rules: DeltaEntityGroup(
            deletes: [
              {
                'id': 'reimport_1',
                'title': '重装规则',
                'deleted_at': ((reimported['updated_at'] as num).toInt()) - 10,
              }
            ],
          ),
        ),
      );
      await AppDatabase.instance.applyDelta(
        DeltaChangeSet(
          deviceId: 'origin_dev',
          sinceTimestamp: 0,
          timestamp: stalePeerDelta.timestamp,
          rules: DeltaEntityGroup(upserts: [reimported]),
        ),
      );
      final restored = await AppDatabase.instance.getRuleByTitle('重装规则');
      expect(restored?.url, 'https://re.example/v2');
    });

    test('场景5: pullDelta / pushBackup 完整 HTTP 往返下删除规则同步生效', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      final files = <String, List<int>>{};
      final sub = server.listen((req) async {
        final pth = req.uri.path;
        final body = await req.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          final items = files.keys
              .where((k) => pth.endsWith('/deltas/') ? k.contains('/deltas/') : !k.contains('/deltas/'))
              .map((k) => '<D:response><D:href>$k</D:href><D:propstat><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>')
              .join();
          req.response.write('<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:">$items</D:multistatus>');
        } else if (req.method == 'PUT') {
          files[pth] = body;
          req.response.statusCode = 201;
        } else if (req.method == 'GET') {
          final hit = files[pth];
          if (hit == null) {
            req.response.statusCode = 404;
          } else {
            req.response.statusCode = 200;
            req.response.add(hit);
          }
        } else {
          req.response.statusCode = 200;
        }
        await req.response.close();
      });

      try {
        final cfg = WebDavConfig(url: 'http://127.0.0.1:${server.port}/dav', username: 'u', password: 'p', remoteDir: '/deepcloud');
        await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'r_e2e', title: '端到端删规', url: 'https://e.example'));
        await WebDavSyncService.instance.pushBackup(cfg);

        // 删除并推送增量
        await AppDatabase.instance.putVar('sys_last_sync_timestamp', '${DateTime.now().millisecondsSinceEpoch - 100}');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await AppDatabase.instance.deleteRule('r_e2e');
        final filesBeforeDelta = Map<String, List<int>>.from(files);
        final pushRes = await WebDavSyncService.instance.pushDelta(cfg);
        expect(pushRes.success, isTrue);

        // 验证 pushDelta 仅上传轻量 delta 墓碑（不重复重传全量 JSON/.dcbackup 浪费流量），且拉取快照会自动重放 delta 删除规则
        final deltaKeys = files.keys.where((k) => k.contains('/deltas/delta_') && !filesBeforeDelta.containsKey(k)).toList();
        expect(deltaKeys, isNotEmpty);
        final deltaMap = jsonDecode(utf8.decode(files[deltaKeys.first]!)) as Map<String, dynamic>;
        final deletes = ((deltaMap['changes'] as Map)['rules'] as Map)['deletes'] as List;
        expect(deletes.any((d) => d['title'] == '端到端删规'), isTrue);

        // 对端 DB B 全量拉取（pullBackup）后，也应自动重放 /deltas/ 同步删掉自己库里的同名规则
        final dbB = await databaseFactoryFfi.openDatabase(
          p.join(tempDir.path, 'sync_e2e_b.db'),
          options: OpenDatabaseOptions(version: 9, singleInstance: false, onCreate: DatabaseSchemaMigrator.createDB, onOpen: DatabaseSchemaMigrator.onOpen),
        );
        try {
          final olderTs = DateTime.now().millisecondsSinceEpoch - 60000;
          AppDatabase.instance.setDatabaseForTesting(dbB);
          await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'r_e2e_other_id', title: '端到端删规', url: 'https://e.example'));
          await dbB.update('hk_rules', {'updated_at': olderTs, 'create_time': olderTs}, where: 'id = ?', whereArgs: ['r_e2e_other_id']);
          final pullRes = await WebDavSyncService.instance.pullBackup(cfg);
          expect(pullRes.success, isTrue);
          expect(await AppDatabase.instance.getRuleByTitle('端到端删规'), isNull);
        } finally {
          await dbB.close();
        }
      } finally {
        await sub.cancel();
        await server.close(force: true);
      }
    });
  });
}
