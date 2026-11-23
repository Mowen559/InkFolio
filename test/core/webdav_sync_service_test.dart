import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_service.dart';

void main() {
  setUp(() {
    HttpOverrides.global = null;
  });

  group('WebDavSyncService URL 解析与清洗测试', () {
    final s = WebDavSyncService.instance;

    test('1. 基础路径规范拼接', () {
      expect(
        s.resolveUrl('https://dav.jianguoyun.com/dav/', '/hiker', 'deepcloud_sync_latest.json'),
        equals('https://dav.jianguoyun.com/dav/hiker/deepcloud_sync_latest.json'),
      );
      expect(
        s.resolveUrl('https://dav.jianguoyun.com/dav', 'hiker', 'deepcloud_sync_latest.json'),
        equals('https://dav.jianguoyun.com/dav/hiker/deepcloud_sync_latest.json'),
      );
    });

    test('2. 防重复目录重叠拼接 (防 /hiker/hiker)', () {
      expect(
        s.resolveUrl('https://dav.jianguoyun.com/dav/hiker', '/hiker', 'deepcloud_sync_latest.json'),
        equals('https://dav.jianguoyun.com/dav/hiker/deepcloud_sync_latest.json'),
      );
      expect(
        s.resolveUrl('https://dav.jianguoyun.com/dav/hiker/', 'hiker', 'deepcloud_sync_latest.json'),
        equals('https://dav.jianguoyun.com/dav/hiker/deepcloud_sync_latest.json'),
      );
      expect(
        s.resolveUrl('https://dav.jianguoyun.com/dav/deepcloud', '/deepcloud', 'deepcloud_sync_latest.json'),
        equals('https://dav.jianguoyun.com/dav/deepcloud/deepcloud_sync_latest.json'),
      );
    });

    test('3. 根目录与空目录拼接', () {
      expect(
        s.resolveUrl('https://dav.jianguoyun.com/dav/', '/', 'deepcloud_sync_latest.json'),
        equals('https://dav.jianguoyun.com/dav/deepcloud_sync_latest.json'),
      );
      expect(
        s.resolveUrl('https://dav.jianguoyun.com/dav', '', 'deepcloud_sync_latest.json'),
        equals('https://dav.jianguoyun.com/dav/deepcloud_sync_latest.json'),
      );
    });

    test('4. WebDavConfig 默认目录及旧路径迁移为 /deepcloud', () {
      const cfgDefault = WebDavConfig();
      expect(cfgDefault.remoteDir, equals('/deepcloud'));

      final cfgEmpty = WebDavConfig.fromMap({});
      expect(cfgEmpty.remoteDir, equals('/deepcloud'));

      final cfgHiker = WebDavConfig.fromMap({'remoteDir': '/hiker'});
      expect(cfgHiker.remoteDir, equals('/deepcloud'));

      final cfgCustom = WebDavConfig.fromMap({'remoteDir': '/my_cloud'});
      expect(cfgCustom.remoteDir, equals('/my_cloud'));
    });
  });

  group('WebDavSyncService 真实 HTTP 行为与容错模拟测试', () {
    late HttpServer server;
    late String serverBaseUrl;

    setUp(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      serverBaseUrl = 'http://127.0.0.1:${server.port}/dav';
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('4. 连通性测试：401 凭据错误精确识别', () async {
      server.listen((req) {
        req.response.statusCode = 401;
        req.response.write('Unauthorized');
        req.response.close();
      });

      final result = await WebDavSyncService.instance.testConnectionDetailed(
        WebDavConfig(
          url: serverBaseUrl,
          username: 'wrong_user',
          password: 'wrong_password',
          remoteDir: '/hiker',
        ),
      );

      expect(result.success, isFalse);
      expect(result.statusCode, equals(401));
      expect(result.message, contains('认证失败'));
    });

    test('5. 连通性测试：根路径正常但目标目录不存在且禁止自动 MKCOL (坚果云场景 403 友好提示)', () async {
      server.listen((req) {
        if (req.method == 'PROPFIND') {
          if (req.uri.path == '/dav') {
            req.response.statusCode = 207;
            req.response.write('<?xml version="1.0"?><D:multistatus xmlns:D="DAV:"/>');
          } else {
            // 目录不存在
            req.response.statusCode = 404;
          }
        } else if (req.method == 'MKCOL') {
          // 坚果云根目录创建报 403
          req.response.statusCode = 403;
        } else {
          req.response.statusCode = 200;
        }
        req.response.close();
      });

      final result = await WebDavSyncService.instance.testConnectionDetailed(
        WebDavConfig(
          url: serverBaseUrl,
          username: 'user@test.com',
          password: 'app_password',
          remoteDir: '/hiker',
        ),
      );

      expect(result.success, isFalse);
      expect(result.statusCode, equals(403));
      expect(result.message, contains('手动创建该文件夹'));
    });

    test('6. 连通性测试：目录已存在时顺利通过', () async {
      server.listen((req) {
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.write('<?xml version="1.0"?><D:multistatus xmlns:D="DAV:"/>');
        } else {
          req.response.statusCode = 200;
        }
        req.response.close();
      });

      final result = await WebDavSyncService.instance.testConnectionDetailed(
        WebDavConfig(
          url: serverBaseUrl,
          username: 'user@test.com',
          password: 'app_password',
          remoteDir: '/hiker',
        ),
      );

      expect(result.success, isTrue);
      expect(result.dirExists, isTrue);
      expect(result.message, contains('已就绪'));
    });

    test('7. 拉取快照自愈：latest.json 404 时自动 PROPFIND 扫描目录并拉取最新可用快照', () async {
      server.listen((req) {
        if (req.method == 'GET' && req.uri.path.endsWith('deepcloud_sync_latest.json')) {
          req.response.statusCode = 404;
          req.response.close();
        } else if (req.method == 'PROPFIND') {
          // 目录扫描返回一个历史备份
          req.response.statusCode = 207;
          req.response.headers.contentType = ContentType('application', 'xml');
          req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/hiker/</D:href>
    <D:propstat><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/hiker/deepcloud_backup_20261120_120000.json</D:href>
    <D:propstat>
      <D:prop>
        <D:getcontentlength>128</D:getcontentlength>
        <D:getlastmodified>Fri, 20 Nov 2026 12:00:00 GMT</D:getlastmodified>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
  </D:response>
</D:multistatus>''');
          req.response.close();
        } else if (req.method == 'GET' && req.uri.path.endsWith('deepcloud_backup_20261120_120000.json')) {
          req.response.statusCode = 200;
          req.response.write(jsonEncode({
            'version': 1,
            'rules': [
              {'title': '测试规则', 'find_rule': 'test'}
            ],
            'history': [],
            'favorites': [],
          }));
          req.response.close();
        } else {
          req.response.statusCode = 200;
          req.response.close();
        }
      });

      final syncRes = await WebDavSyncService.instance.pullBackup(
        WebDavConfig(
          url: serverBaseUrl,
          username: 'user@test.com',
          password: 'app_password',
          remoteDir: '/hiker',
        ),
      );

      // 自愈扫描成功命中备份并恢复
      expect(syncRes.success, isTrue);
      expect(syncRes.ruleCount, equals(1));
      expect(syncRes.message, contains('已成功从 WebDAV 同步合流'));
    });
  });
}
