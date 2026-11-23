import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_service.dart';

void main() {
  setUp(() {
    HttpOverrides.global = null;
  });

  group('DeltaChangeSet 结构契约与序列化测试', () {
    test('1. DeltaChangeSet 序列化与反序列化双向一致性', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final original = DeltaChangeSet(
        schemaVersion: 2,
        deviceId: 'mobile_device_007',
        clientType: 'mobile',
        sinceTimestamp: now - 3600000,
        timestamp: now,
        rules: DeltaEntityGroup(
          upserts: [
            {
              'id': 'rule_100',
              'title': '测试规则',
              'find_rule': 'test',
              'updated_at': now - 1000,
            }
          ],
          deletes: [
            {
              'id': 'rule_99',
              'title': '被删规则',
              'deleted_at': now - 500,
            }
          ],
        ),
        history: DeltaEntityGroup(
          upserts: [
            {
              'id': 'hist_1',
              'rule_title': '测试规则',
              'title': '第 1 集',
              'detail_url': 'http://test.com/detail',
              'progress': 120000,
              'updated_at': now - 200,
            }
          ],
          deletes: [],
        ),
        favorites: const DeltaEntityGroup(),
        storage: const DeltaEntityGroup(),
      );

      final map = original.toMap();
      final jsonStr = jsonEncode(map);
      final restoredMap = jsonDecode(jsonStr) as Map<String, dynamic>;
      final restored = DeltaChangeSet.fromMap(restoredMap);

      expect(restored.schemaVersion, equals(2));
      expect(restored.deviceId, equals('mobile_device_007'));
      expect(restored.clientType, equals('mobile'));
      expect(restored.sinceTimestamp, equals(original.sinceTimestamp));
      expect(restored.timestamp, equals(original.timestamp));

      expect(restored.rules.upserts.length, equals(1));
      expect(restored.rules.upserts.first['title'], equals('测试规则'));
      expect(restored.rules.deletes.length, equals(1));
      expect(restored.rules.deletes.first['id'], equals('rule_99'));

      expect(restored.history.upserts.length, equals(1));
      expect(restored.history.upserts.first['progress'], equals(120000));
      expect(restored.history.deletes, isEmpty);
      expect(restored.favorites.isEmpty, isTrue);
    });

    test('2. 空变更包判定与容错', () {
      const emptyDelta = DeltaChangeSet(
        deviceId: 'dev_1',
        sinceTimestamp: 0,
        timestamp: 100,
      );
      expect(emptyDelta.isEmpty, isTrue);
      expect(emptyDelta.isNotEmpty, isFalse);
    });
  });

  group('WebDavSyncService 增量推送与拉取合流 HTTP 模拟测试', () {
    late HttpServer server;
    late String serverBaseUrl;

    setUp(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      serverBaseUrl = 'http://127.0.0.1:${server.port}/dav';
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('3. pushDelta 成功推送增量文件与兜底 latest', () async {
      final receivedFiles = <String>[];

      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.headers.contentType = ContentType('application', 'xml', charset: 'utf-8');
          req.response.write('<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:"/>');
          req.response.close();
        } else if (req.method == 'PUT') {
          receivedFiles.add(path);
          req.response.statusCode = 201;
          req.response.close();
        } else {
          req.response.statusCode = 200;
          req.response.close();
        }
      });

      // 预先写入一条测试数据，保证有增量可推
      await AppDatabase.instance.addFavorite(
        id: 'fav_push_test_${DateTime.now().millisecondsSinceEpoch}',
        ruleTitle: '测试规则',
        title: '测试收藏项目',
        detailUrl: 'http://test.com/fav',
      );

      final syncRes = await WebDavSyncService.instance.pushDelta(
        WebDavConfig(
          url: serverBaseUrl,
          username: 'user',
          password: 'pwd',
          remoteDir: '/deepcloud',
        ),
        sinceTimestamp: 0,
      );

      expect(syncRes.success, isTrue);
      expect(syncRes.message, contains('已成功推送'));
      // 验证收到了增量 delta 文件
      final hasDelta = receivedFiles.any((f) => f.contains('delta_'));
      expect(hasDelta, isTrue);
    });

    test('4. pullDelta 成功扫描远端增量文件并按序合流', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final fakeDelta = DeltaChangeSet(
        schemaVersion: 2,
        deviceId: 'peer_desktop_pc', // 来自对端桌面设备的增量
        clientType: 'desktop',
        sinceTimestamp: now - 10000,
        timestamp: now,
        rules: DeltaEntityGroup(
          upserts: [
            {
              'id': 'rule_peer_1',
              'title': '对端桌面同步过来的规则',
              'find_rule': 'test',
              'updated_at': now,
            }
          ],
          deletes: [],
        ),
        history: const DeltaEntityGroup(),
        favorites: const DeltaEntityGroup(),
        storage: const DeltaEntityGroup(),
      );

      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (req.method == 'PROPFIND') {
          // 模拟 PROPFIND /deltas/ 目录列表，返回一个来自 peer 的 delta 文件
          req.response.statusCode = 207;
          req.response.headers.contentType = ContentType('application', 'xml', charset: 'utf-8');
          req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/deepcloud/deltas/</D:href>
    <D:propstat><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/deepcloud/deltas/delta_peer_desktop_pc_${now}.json</D:href>
    <D:propstat>
      <D:prop>
        <D:getcontentlength>512</D:getcontentlength>
        <D:getlastmodified>Mon, 23 Nov 2026 12:00:00 GMT</D:getlastmodified>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
  </D:response>
</D:multistatus>''');
          req.response.close();
        } else if (req.method == 'GET' && path.contains('delta_peer_desktop_pc')) {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
          req.response.write(jsonEncode(fakeDelta.toMap()));
          req.response.close();
        } else {
          req.response.statusCode = 200;
          req.response.close();
        }
      });

      final pullRes = await WebDavSyncService.instance.pullDelta(
        WebDavConfig(
          url: serverBaseUrl,
          username: 'user',
          password: 'pwd',
          remoteDir: '/deepcloud',
        ),
        sinceTimestamp: now - 5000, // 本地上次同步在 5 秒前
      );

      expect(pullRes.success, isTrue);
      expect(pullRes.message, contains('增量合流完成'));

      // 验证本地数据库已合流成功
      final localRule = await AppDatabase.instance.getRuleById('rule_peer_1');
      expect(localRule, isNotNull);
      expect(localRule?.title, equals('对端桌面同步过来的规则'));
    });

    test('5. 墓碑机制生效：远端删除同步到本地并永久防僵尸复活', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      // 1. 本地先添加一条规则
      await (await AppDatabase.instance.database).insert('hk_rules', {
        'id': 'rule_to_be_deleted',
        'title': '即将被其他端删除的规则',
        'find_rule': 'test',
        'updated_at': now - 10000,
      });

      var local = await AppDatabase.instance.getRuleById('rule_to_be_deleted');
      expect(local, isNotNull);

      // 2. 收到对端发送的包含墓碑删除的 delta
      final deleteDelta = DeltaChangeSet(
        schemaVersion: 2,
        deviceId: 'other_device',
        clientType: 'desktop',
        sinceTimestamp: now - 5000,
        timestamp: now - 100,
        rules: DeltaEntityGroup(
          upserts: [],
          deletes: [
            {
              'id': 'rule_to_be_deleted',
              'title': '即将被其他端删除的规则',
              'deleted_at': now - 200,
            }
          ],
        ),
      );

      final mergedCount = await AppDatabase.instance.applyDelta(deleteDelta);
      expect(mergedCount, greaterThan(0));

      // 3. 验证本地规则已被物理删除
      local = await AppDatabase.instance.getRuleById('rule_to_be_deleted');
      expect(local, isNull);

      // 4. 再次收到包含该规则的旧 upsert (模拟旧设备迟到的旧快照尝试复活它)
      final reviveAttemptDelta = DeltaChangeSet(
        schemaVersion: 2,
        deviceId: 'old_device',
        clientType: 'mobile',
        sinceTimestamp: 0,
        timestamp: now - 500, // 时间早于删除时间
        rules: DeltaEntityGroup(
          upserts: [
            {
              'id': 'rule_to_be_deleted',
              'title': '即将被其他端删除的规则',
              'find_rule': 'test',
              'updated_at': now - 500, // 早于 deleted_at (now - 200)
            }
          ],
        ),
      );

      await AppDatabase.instance.applyDelta(reviveAttemptDelta);

      // 5. 验证墓碑成功拦截，绝不复活！
      local = await AppDatabase.instance.getRuleById('rule_to_be_deleted');
      expect(local, isNull);
    });

    test('6. 播放历史防倒退保护：新设备小进度不覆盖本地大进度', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final db = await AppDatabase.instance.database;

      // 1. 本地观看到第 1800 秒 (30 分钟)
      await db.delete('hk_history', where: 'detail_url = ?', whereArgs: ['http://video.com/ep1']);
      await db.insert('hk_history', {
        'rule_title': '防倒退剧集',
        'series_title': '测试剧集',
        'episode_title': '第 1 集',
        'detail_url': 'http://video.com/ep1',
        'video_url': 'http://stream.mp4',
        'progress': 1800000, // 30 分钟
        'duration': 3600000,
        'update_time': now - 5000,
        'updated_at': now - 5000,
      });

      // 2. 收到对端发送的进度只有 100 秒的同步记录（例如在另一台机器上刚刚打开看了两眼）
      final backwardDelta = DeltaChangeSet(
        schemaVersion: 2,
        deviceId: 'other_device',
        clientType: 'tv',
        sinceTimestamp: now - 10000,
        timestamp: now,
        history: DeltaEntityGroup(
          upserts: [
            {
              'rule_title': '防倒退剧集',
              'series_title': '测试剧集',
              'episode_title': '第 1 集',
              'detail_url': 'http://video.com/ep1',
              'video_url': 'http://stream.mp4',
              'progress': 100000, // 仅 100 秒
              'duration': 3600000,
              'update_time': now - 2000,
              'updated_at': now - 2000,
            }
          ],
        ),
      );

      await AppDatabase.instance.applyDelta(backwardDelta);

      // 3. 验证本地播放进度受到保护，依然维持 1800 秒
      final historyList = await AppDatabase.instance.getHistoryList(limit: 10);
      final item = historyList.firstWhere((h) => h['detail_url'] == 'http://video.com/ep1');
      expect(item['progress'], equals(1800000));
    });
  });
}
