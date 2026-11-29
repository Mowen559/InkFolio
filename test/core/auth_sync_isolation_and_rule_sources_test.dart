import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_token_helper.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_vault_store.dart';
import 'package:deepcloud_mobile/core/auth/device_proof_signer.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/export/hiker_archive_export_service.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_import_service.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/sync_storage_filter.dart';
import 'package:deepcloud_mobile/domain/models/rule_source.dart';

String _makeJwt({required int expEpochSeconds, String sid = 'sess-1'}) {
  String b64(Map<String, dynamic> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({'sub': 'u1', 'sid': sid, 'exp': expEpochSeconds})}.sig';
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> openIsolatedDb() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 9,
        onCreate: DatabaseSchemaMigrator.createDB,
        onOpen: DatabaseSchemaMigrator.onOpen,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(db);
    return db;
  }

  group('登录凭据隔离、Token 自动续期与规则仓库同步测试', () {
    test('WebDAV 快照与增量导出/导入严格隔离本机登录态与设备凭据', () async {
      final db = await openIsolatedDb();
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      await AppDatabase.instance.putVar('cloud_token', 'my_local_access_token');
      await AppDatabase.instance.putVar('cloud_refresh_token', 'my_local_refresh_token');
      await AppDatabase.instance.putVar('cloud_user_info', '{"id":"1","username":"alice"}');
      await AppDatabase.instance.putVar('cloud_device_ec_keypair', '{"d":"1","x":"2","y":"3"}');
      await AppDatabase.instance.putVar('sys_webdav_config', '{"url":"https://dav.example"}');
      await AppDatabase.instance.putVar('MyRule@theme', 'dark');
      await AppDatabase.instance.setActiveRuleId('local_rule_mino');

      final snap = await AppDatabase.instance.exportSnapshot();
      final exportedKeys = (snap['storage'] as List).map((e) => (e as Map)['storage_key']).toSet();
      expect(exportedKeys, contains('MyRule@theme'));
      expect(exportedKeys, isNot(contains('__system_active_rule_id__')));
      for (final secretKey in SyncStorageFilter.localOnlyExactKeys) {
        expect(exportedKeys, isNot(contains(secretKey)));
      }

      final delta = await AppDatabase.instance.exportDelta(sinceTimestamp: 0);
      final deltaKeys = delta.storage.upserts.map((e) => e['storage_key']).toSet();
      expect(deltaKeys, contains('MyRule@theme'));
      expect(deltaKeys, isNot(contains('cloud_token')));
      expect(deltaKeys, isNot(contains('cloud_device_ec_keypair')));
      expect(deltaKeys, isNot(contains('__system_active_rule_id__')));

      // 模拟对端退登后的恶意/空凭据或跨设备激活规则快照导入本机
      await AppDatabase.instance.importSnapshot({
        'storage': [
          {'storage_key': 'cloud_token', 'storage_value': ''},
          {'storage_key': 'cloud_refresh_token', 'storage_value': ''},
          {'storage_key': 'cloud_device_ec_keypair', 'storage_value': 'foreign_key'},
          {'storage_key': 'sys_webdav_config', 'storage_value': '{}'},
          {'storage_key': '__system_active_rule_id__', 'storage_value': 'remote_rule_music'},
          {'storage_key': 'OtherRule@flag', 'storage_value': '1'},
        ],
      });

      expect(await AppDatabase.instance.getVar('cloud_token'), 'my_local_access_token');
      expect(await AppDatabase.instance.getVar('cloud_refresh_token'), 'my_local_refresh_token');
      expect(await AppDatabase.instance.getVar('cloud_device_ec_keypair'), '{"d":"1","x":"2","y":"3"}');
      expect(await AppDatabase.instance.getVar('sys_webdav_config'), '{"url":"https://dav.example"}');
      expect(await AppDatabase.instance.getActiveRuleId(), 'local_rule_mino');
      expect(await AppDatabase.instance.getVar('OtherRule@flag'), '1');
    });

    test('hk_rule_sources 完整纳入 WebDAV 快照、墓碑增量同步与激活保护', () async {
      final db = await openIsolatedDb();
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      await AppDatabase.instance.addRuleSource(const RuleSource(
        id: 'src_1',
        name: '仓库一',
        url: 'https://repo.example/one.json',
        description: '主仓库',
        isActive: true,
        createdAt: 1000,
      ));
      await AppDatabase.instance.addRuleSource(const RuleSource(
        id: 'src_2',
        name: '仓库二',
        url: 'https://repo.example/two.json',
        isActive: false,
        createdAt: 1001,
      ));

      final snap = await AppDatabase.instance.exportSnapshot();
      final snapSources = snap['rule_sources'] as List;
      expect(snapSources.length, 2);

      await AppDatabase.instance.deleteRuleSource('src_2');
      final delta = await AppDatabase.instance.exportDelta(sinceTimestamp: 0);
      expect(delta.ruleSources.upserts.length, 1);
      expect(delta.ruleSources.deletes.map((d) => d['id']), contains('src_2'));

      // 切换至全新数据库（已有本地激活仓库 local_src），导入快照不应抢占本机激活态
      await db.close();
      final db2 = await openIsolatedDb();
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db2.close();
      });

      await AppDatabase.instance.addRuleSource(const RuleSource(
        id: 'local_src',
        name: '本地优先仓库',
        url: 'https://repo.example/local.json',
        isActive: true,
        createdAt: 2000,
      ));
      await AppDatabase.instance.importSnapshot(snap);

      final allSources = await AppDatabase.instance.getRuleSources();
      expect(allSources.map((s) => s.url), containsAll(['https://repo.example/one.json', 'https://repo.example/two.json', 'https://repo.example/local.json']));
      final active = await AppDatabase.instance.getActiveRuleSource();
      expect(active?.id, 'local_src');

      // 应用来自其它设备的删除墓碑
      final deleteDelta = DeltaChangeSet(
        deviceId: 'other_device',
        sinceTimestamp: 0,
        timestamp: DateTime.now().millisecondsSinceEpoch + 10000,
        ruleSources: DeltaEntityGroup(
          deletes: [
            {'id': 'src_2', 'title': '仓库二', 'deleted_at': DateTime.now().millisecondsSinceEpoch + 10000},
          ],
        ),
      );
      await AppDatabase.instance.applyDelta(deleteDelta);
      final afterDelete = await AppDatabase.instance.getRuleSources();
      expect(afterDelete.map((s) => s.id), isNot(contains('src_2')));
    });

    test('.dcbackup 归档往返同步规则仓库且过滤认证凭据', () async {
      final db = await openIsolatedDb();
      final tempDir = await Directory.systemTemp.createTemp('dc_backup_src_');
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      await AppDatabase.instance.putVar('cloud_token', 'secret_token_never_export');
      await AppDatabase.instance.putVar('UserRule@pref', 'enabled');
      await AppDatabase.instance.addRuleSource(const RuleSource(
        id: 'src_dc',
        name: '备份仓库',
        url: 'https://repo.example/dc.json',
        isActive: true,
        createdAt: 3000,
      ));

      final backupPath = p.join(tempDir.path, 'test.dcbackup');
      final exportRes = await HikerArchiveExportService.instance.exportToFile(
        backupPath,
        sandboxRootOverride: tempDir.path,
      );
      expect(exportRes.success, isTrue);

      // 在新库还原，验证原新库登录态不被覆盖且规则仓库成功恢复
      await db.close();
      final db2 = await openIsolatedDb();
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db2.close();
      });
      await AppDatabase.instance.putVar('cloud_token', 'fresh_device_token');

      final importRes = await HikerArchiveImportService.instance.importFile(
        backupPath,
        sandboxRootOverride: tempDir.path,
      );
      expect(importRes.success, isTrue);
      expect(await AppDatabase.instance.getVar('cloud_token'), 'fresh_device_token');
      expect(await AppDatabase.instance.getVar('my:UserRule:pref'), 'enabled');
      final restoredSources = await AppDatabase.instance.getRuleSources();
      expect(restoredSources.map((s) => s.url), contains('https://repo.example/dc.json'));
    });

    test('JWT 过期识别与 /api/v1/auth/refresh 续期携带 refreshToken 和 DPoP 证明', () async {
      final db = await openIsolatedDb();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final expiredJwt = _makeJwt(expEpochSeconds: nowSec - 60);
      final freshJwt = _makeJwt(expEpochSeconds: nowSec + 3600);
      expect(CloudAuthTokenHelper.isJwtExpiredOrExpiringSoon(expiredJwt), isTrue);
      expect(CloudAuthTokenHelper.isJwtExpiredOrExpiringSoon(freshJwt), isFalse);

      String? capturedRefresh;
      bool hasProof = false;
      server.listen((req) async {
        if (req.uri.path == '/api/v1/auth/refresh') {
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
          capturedRefresh = body['refreshToken']?.toString();
          hasProof = (req.headers.value('X-Device-Proof') ?? '').isNotEmpty &&
              (req.headers.value('X-Device-Public-Key') ?? '').isNotEmpty;
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'code': 200,
            'data': {'accessToken': freshJwt, 'refreshToken': 'refresh_v2'},
          }));
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });

      final result = await CloudAuthTokenHelper.refreshTokens(
        dio: Dio(),
        serverBaseUrl: 'http://127.0.0.1:${server.port}',
        refreshToken: 'refresh_v1',
        currentAccessToken: expiredJwt,
      );

      expect(capturedRefresh, 'refresh_v1');
      expect(hasProof, isTrue);
      expect(result.accessToken, freshJwt);
      expect(result.refreshToken, 'refresh_v2');
      expect(result.authRejected, isFalse);
    });

    test('Flutter 桌面端独立客户端标识为 flutter-desktop / FLUTTER_PC，不与 Electron PC 互踢', () async {
      final db = await openIsolatedDb();
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      final ctx = await CloudAuthService.instance.resolveDeviceContextForTesting();
      final isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
      if (isDesktop) {
        expect(ctx.clientHeader, 'flutter-desktop');
        expect(ctx.device['type'], 'FLUTTER_PC');
        expect(ctx.device['name'].toString(), startsWith('DeepCloud Flutter'));
      } else {
        expect(ctx.clientHeader, 'native-phone');
        expect(ctx.device['type'], 'PHONE');
      }
    });

    test('pushWebDavConfigToCloud 遇到 401 时自动刷新令牌并重试一次', () async {
      final db = await openIsolatedDb();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        CloudAuthService.instance.dioForTesting = Dio();
        await server.close(force: true);
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final oldJwt = _makeJwt(expEpochSeconds: nowSec + 1800, sid: 'sid-a');
      final newJwt = _makeJwt(expEpochSeconds: nowSec + 3600, sid: 'sid-a');
      await AppDatabase.instance.putVar('cloud_token', oldJwt);
      await AppDatabase.instance.putVar('cloud_refresh_token', 'rt-1');
      await AppDatabase.instance.putVar('cloud_user_info', '{"id":"1","username":"alice"}');

      final auth = CloudAuthService.instance;
      await auth.init();

      final serverUrl = 'http://127.0.0.1:${server.port}';
      int pushAttempts = 0;
      int refreshAttempts = 0;
      String? refreshClientHeader;
      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/v1/media/sync/webdav' && req.method == 'POST') {
          pushAttempts++;
          final authHdr = req.headers.value('authorization') ?? '';
          if (authHdr.contains(oldJwt)) {
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.write(jsonEncode({'code': 401, 'message': '登录会话已过期'}));
          } else {
            req.response.statusCode = HttpStatus.ok;
            req.response.write(jsonEncode({'code': 200, 'data': true}));
          }
        } else if (req.uri.path == '/api/v1/auth/refresh') {
          refreshAttempts++;
          refreshClientHeader = req.headers.value('x-deepcloud-client');
          req.response.statusCode = HttpStatus.ok;
          req.response.write(jsonEncode({
            'code': 200,
            'data': {'accessToken': newJwt, 'refreshToken': 'rt-2'},
          }));
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });

      // Use custom Dio pointing loopback to mock server without mutating serverBaseUrl constant
      final loopDio = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          options.path = options.path.replaceFirst(CloudAuthService.defaultCloudServerUrl, serverUrl);
          handler.next(options);
        }));
      auth.dioForTesting = loopDio;

      final ok = await auth.pushWebDavConfigToCloud(const WebDavConfig(url: 'https://dav.example/user'));
      expect(ok, isTrue);
      expect(pushAttempts, 2);
      expect(refreshAttempts, 1);
      expect(refreshClientHeader, auth.currentClientHeader);
      expect(await AppDatabase.instance.getVar('cloud_token'), newJwt);
      expect(await AppDatabase.instance.getVar('cloud_refresh_token'), 'rt-2');
    });

    test('refreshAccessToken 被服务端拒绝(401)时自动清理失效登录态并保留 WebDAV 配置', () async {
      final db = await openIsolatedDb();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        CloudAuthService.instance.dioForTesting = Dio();
        await server.close(force: true);
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final staleJwt = _makeJwt(expEpochSeconds: nowSec - 120, sid: 'sid-dead');
      await AppDatabase.instance.putVar('cloud_token', staleJwt);
      await AppDatabase.instance.putVar('cloud_refresh_token', 'rt-dead');
      await AppDatabase.instance.putVar('cloud_user_info', '{"id":"1","username":"alice"}');
      await AppDatabase.instance.putVar('sys_webdav_config', '{"url":"https://dav.example/keep"}');

      server.listen((req) async {
        req.response.statusCode = HttpStatus.unauthorized;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'code': 401, 'message': 'Refresh Token 已失效，请重新登录'}));
        await req.response.close();
      });

      final serverUrl = 'http://127.0.0.1:${server.port}';
      final loopDio = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          options.path = options.path.replaceFirst(CloudAuthService.defaultCloudServerUrl, serverUrl);
          handler.next(options);
        }));
      final auth = CloudAuthService.instance;
      auth.dioForTesting = loopDio;

      await auth.init();

      expect(auth.isLoggedIn, isFalse);
      expect(auth.token, isNull);
      expect(auth.refreshToken, isNull);
      expect(auth.lastError, contains('失效'));
      expect(await AppDatabase.instance.getVar('cloud_token'), '');
      expect(await AppDatabase.instance.getVar('cloud_refresh_token'), '');
      expect(await AppDatabase.instance.getVar('sys_webdav_config'), '{"url":"https://dav.example/keep"}');
    });

    test('关闭重启后即使 SQLite 丢失会话与设备私钥，仍从 CloudAuthVaultStore 原子保险箱无损恢复且公钥不变', () async {
      final db1 = await openIsolatedDb();
      final tmpDir = await Directory.systemTemp.createTemp('dc_auth_vault_');
      final vaultFile = p.join(tmpDir.path, 'deepcloud_auth_vault.json');
      CloudAuthVaultStore.instance.setVaultPathForTesting(vaultFile);
      DeviceProofSigner.instance.resetMemoryCache();
      addTearDown(() async {
        CloudAuthVaultStore.instance.setVaultPathForTesting(null);
        DeviceProofSigner.instance.resetMemoryCache();
        AppDatabase.instance.setDatabaseForTesting(null);
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final validJwt = _makeJwt(expEpochSeconds: nowSec + 3600, sid: 'sid-persist');
      final origPubKey = await DeviceProofSigner.instance.getPublicKeyBase64();
      final auth = CloudAuthService.instance;
      auth.dioForTesting = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'code': 200, 'data': {}}));
        }));
      addTearDown(() => auth.dioForTesting = Dio());
      await auth.applyLoginSession(
        token: validJwt,
        refresh: 'rt-persist',
        user: const {'id': '42', 'username': 'mowen'},
        fallbackUsername: 'mowen',
      );
      await db1.close();

      // 模拟软件关闭重开且 SQLite WAL 未落盘（全新空库）+ 内存清空
      final db2 = await openIsolatedDb();
      addTearDown(() async => db2.close());
      DeviceProofSigner.instance.resetMemoryCache();
      auth.setSessionForTesting(token: '', refreshToken: null, userId: '', username: '', loggedIn: false);

      await auth.hydrateLocalSession();
      final restoredPubKey = await DeviceProofSigner.instance.getPublicKeyBase64();

      expect(auth.isLoggedIn, isTrue);
      expect(auth.token, validJwt);
      expect(auth.refreshToken, 'rt-persist');
      expect(auth.username, 'mowen');
      expect(restoredPubKey, origPubKey, reason: '设备 ECDSA 公钥必须保持一致，否则重启刷新会被服务端拒绝');
      expect(await AppDatabase.instance.getVar('cloud_token'), validJwt);
    });

    test('refreshAccessToken 遇到代理或防火墙 HTTP 403 时不误清本地登录态', () async {
      final db = await openIsolatedDb();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final tmpDir = await Directory.systemTemp.createTemp('dc_auth_403_');
      CloudAuthVaultStore.instance.setVaultPathForTesting(p.join(tmpDir.path, 'vault.json'));
      addTearDown(() async {
        CloudAuthService.instance.dioForTesting = Dio();
        CloudAuthVaultStore.instance.setVaultPathForTesting(null);
        await server.close(force: true);
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final expiringJwt = _makeJwt(expEpochSeconds: nowSec - 30, sid: 'sid-proxy403');
      await AppDatabase.instance.putVar('cloud_token', expiringJwt);
      await AppDatabase.instance.putVar('cloud_refresh_token', 'rt-keep');
      await AppDatabase.instance.putVar('cloud_user_info', '{"id":"9","username":"keeper"}');

      server.listen((req) async {
        req.response.statusCode = HttpStatus.forbidden;
        req.response.write('Proxy Forbidden');
        await req.response.close();
      });

      final serverUrl = 'http://127.0.0.1:${server.port}';
      final auth = CloudAuthService.instance;
      auth.dioForTesting = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          options.path = options.path.replaceFirst(CloudAuthService.defaultCloudServerUrl, serverUrl);
          handler.next(options);
        }));

      await auth.init();

      expect(auth.isLoggedIn, isTrue, reason: '非 401 的代理/防火墙 403 不得清空本地会话');
      expect(auth.token, expiringJwt);
      expect(auth.refreshToken, 'rt-keep');
      expect(await AppDatabase.instance.getVar('cloud_token'), expiringJwt);
    });
  });
}
