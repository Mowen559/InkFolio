import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/cloud_invite_quota_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_drive_service.dart';
import 'package:deepcloud_mobile/core/market/export/deepcloud_compact_backup_codec.dart';
import 'package:deepcloud_mobile/core/market/import/rule_command_classifier.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/market/rule_share_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_source.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_share_drive_page.dart';

class _StatefulCloudMockAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _StatefulCloudMockAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

String _buildTestJwt({required String sub, required String userName}) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final exp = DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
  return '${b64({'alg': 'RS256', 'typ': 'JWT'})}.${b64({
        'sub': sub,
        'userName': userName,
        'sid': 'test-sid',
        'jti': 'test-jti',
        'exp': exp,
      })}.sig';
}

const String _testRsaPublicKeyBase64 =
    'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCqGKukO1De7zhZj6+H0qtjTkVxwTCpvKe4eCZ0'
    'FPqri0cb2JZfXJ/DgYSF6vUpwmJG8wVQZKjeGcjDOL5UlsuusFncCzWBQ7RKNUSesmQRMSGkVb1'
    '/3j+skZ6UtW+5u09lHNsj6tQ51s1SPrCBkedbNf0Tp0GbMJDyR4e9T04ZZwIDAQAB';

ResponseBody _jsonOk(dynamic data, {String code = '200', int httpStatus = 200}) {
  final body = jsonEncode({'code': code, 'message': code == '200' ? 'success' : 'error', 'data': data});
  return ResponseBody.fromBytes(
    utf8.encode(body),
    httpStatus,
    headers: {Headers.contentTypeHeader: ['application/json']},
  );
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

  test('双轨分享分类器识别 dccloud:// 并区分墨海原生规则与旧海阔规则', () async {
    expect(RuleCommandClassifier.isRuleCommand('dccloud://ABCD2345'), isTrue);
    expect(RuleCommandClassifier.getRuleKindBadge('dccloud://ABCD2345@secret'), '墨海云空间分享');
    expect(RuleCommandClassifier.extractRuleTitlePreview('dccloud://ABCD2345'), '墨海云空间 ABCD2345');

    final deepApp = HikerRule(
      id: 'deepapp_demo',
      title: '墨海原生测试应用',
      url: 'deepapp://demo',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'demo', 'name': '墨海原生测试应用'},
        'pages': {
          'home': {'title': '首页', 'targets': ['mobile'], 'state': {}, 'root': {'id': 'r', 'type': 'Box'}},
        },
      }),
    );
    expect(deepApp.isDeepApp, isTrue);

    await CloudAuthService.instance.logout();
    await expectLater(
      () => RuleShareService.instance.generateShortCommand(deepApp),
      throwsA(isA<Exception>()),
    );
  });

  test('邀请码准入配置读取、带邀请码注册、个人额度零赠予与云盘 CRUD 完整闭环', () async {
    final db = await openIsolatedDb();
    final auth = CloudAuthService.instance;
    final recordedRequests = <String>[];
    String? lastSharePassword;
    String activeCode = 'INIT8899';
    bool deletedFlag = false;
    String storedTitle = '墨海原生测试应用';
    String storedJson = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'demo', 'name': storedTitle},
      'pages': {
        'home': {'title': '首页', 'targets': ['mobile'], 'state': {}, 'root': {'id': 'r', 'type': 'Box'}},
      },
    });
    int billedBytes = 420;

    final dio = Dio();
    dio.httpClientAdapter = _StatefulCloudMockAdapter((options) async {
      final path = options.uri.path;
      recordedRequests.add('${options.method} $path');

      if (path.endsWith('/api/v1/auth/register-config')) {
        return _jsonOk({
          'registerMode': 'INVITE_REQUIRED',
          'defaultStorageEnabled': false,
          'defaultStorageBytes': 0,
        });
      }
      if (path.endsWith('/api/v1/auth/public-key')) {
        return _jsonOk(_testRsaPublicKeyBase64);
      }
      if (path.endsWith('/api/v1/auth/register')) {
        final body = Map<String, dynamic>.from(options.data as Map);
        expect(body['inviteCode'], 'ADM5MB01');
        return _jsonOk(null);
      }
      if (path.endsWith('/api/v1/user/webdav')) {
        return _jsonOk(null);
      }
      if (path.endsWith('/api/v1/iam/invites/me') && options.method == 'GET') {
        return _jsonOk({
          'registerMode': 'INVITE_REQUIRED',
          'lifetimeQuota': 5,
          'usedInviteCount': 1,
          'remainingInviteQuota': 4,
          'inviteGrantBytes': 0,
          'effectiveStorageQuotaBytes': 5242880,
          'defaultStorageEnabled': false,
          'defaultStorageBytes': 0,
          'codes': [
            {
              'id': 1,
              'code': 'SELF0001',
              'adminIssued': false,
              'maxUses': 1,
              'usedCount': 0,
              'grantStorageBytes': 0,
              'status': 1,
            },
          ],
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares') && options.method == 'POST') {
        return _jsonOk({
          'id': 99,
          'fileType': 'NATIVE_RULE',
          'appId': 'demo',
          'title': storedTitle,
          'initialShareCode': 'INIT8899',
          'activeShareCode': activeCode,
          'shareUri': 'dccloud://$activeCode',
          'passwordProtected': false,
          'expired': false,
          'rawSizeBytes': 512,
          'billedSizeBytes': billedBytes,
          'downloadCount': 0,
          'resetCount': 0,
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/me')) {
        return _jsonOk({
          'usedBytes': deletedFlag ? 0 : billedBytes,
          'quotaBytes': 5242880,
          'remainingBytes': deletedFlag ? 5242880 : 5242880 - billedBytes,
          'quotaEnabled': true,
          'files': deletedFlag
              ? []
              : [
                  {
                    'id': 99,
                    'fileType': 'NATIVE_RULE',
                    'appId': 'demo',
                    'title': storedTitle,
                    'initialShareCode': 'INIT8899',
                    'activeShareCode': activeCode,
                    'shareUri': 'dccloud://$activeCode',
                    'passwordProtected': lastSharePassword != null,
                    'expired': false,
                    'rawSizeBytes': 512,
                    'billedSizeBytes': billedBytes,
                    'downloadCount': 1,
                    'resetCount': activeCode == 'INIT8899' ? 0 : 1,
                  },
                ],
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/99/file') && options.method == 'PUT') {
        billedBytes = 380;
        storedTitle = '墨海原生测试应用 v2';
        return _jsonOk({
          'id': 99,
          'fileType': 'NATIVE_RULE',
          'appId': 'demo',
          'title': storedTitle,
          'initialShareCode': 'INIT8899',
          'activeShareCode': activeCode,
          'shareUri': 'dccloud://$activeCode',
          'passwordProtected': lastSharePassword != null,
          'expired': false,
          'rawSizeBytes': 460,
          'billedSizeBytes': billedBytes,
          'downloadCount': 1,
          'resetCount': 0,
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/99/settings') && options.method == 'PATCH') {
        final d = Map<String, dynamic>.from(options.data as Map);
        if (d['clearPassword'] == true) {
          lastSharePassword = null;
        } else if (d['password'] != null) {
          lastSharePassword = d['password'].toString();
        }
        return _jsonOk({
          'id': 99,
          'fileType': 'NATIVE_RULE',
          'appId': 'demo',
          'title': storedTitle,
          'initialShareCode': 'INIT8899',
          'activeShareCode': activeCode,
          'shareUri': 'dccloud://$activeCode',
          'passwordProtected': lastSharePassword != null,
          'expired': false,
          'rawSizeBytes': 460,
          'billedSizeBytes': billedBytes,
          'downloadCount': 1,
          'resetCount': 0,
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/99/reset-code') && options.method == 'POST') {
        activeCode = 'RSET7766';
        return _jsonOk({
          'id': 99,
          'fileType': 'NATIVE_RULE',
          'appId': 'demo',
          'title': storedTitle,
          'initialShareCode': 'INIT8899',
          'activeShareCode': activeCode,
          'shareUri': 'dccloud://$activeCode',
          'passwordProtected': lastSharePassword != null,
          'expired': false,
          'rawSizeBytes': 460,
          'billedSizeBytes': billedBytes,
          'downloadCount': 1,
          'resetCount': 1,
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/99') && options.method == 'DELETE') {
        deletedFlag = true;
        return _jsonOk(null);
      }
      if (path.contains('/api/v1/market/cloud-shares/public/') && path.endsWith('/meta')) {
        return _jsonOk({
          'fileType': 'NATIVE_RULE',
          'appId': 'demo',
          'title': storedTitle,
          'ownerUsername': 'alice',
          'shareCode': activeCode,
          'passwordProtected': lastSharePassword != null,
          'expired': false,
          'rawSizeBytes': 460,
          'billedSizeBytes': billedBytes,
          'downloadCount': 1,
        });
      }
      if (path.contains('/api/v1/market/cloud-shares/public/') && path.endsWith('/pull')) {
        final d = Map<String, dynamic>.from(options.data as Map? ?? const {});
        if (lastSharePassword != null && d['password'] != lastSharePassword) {
          return _jsonOk(null, code: '403', httpStatus: 403);
        }
        return _jsonOk({
          'fileId': 99,
          'fileType': 'NATIVE_RULE',
          'appId': 'demo',
          'title': storedTitle,
          'ownerUsername': 'alice',
          'shareCode': activeCode,
          'contentFormat': 'DEEPAPP_JSON',
          'contentText': storedJson,
        });
      }
      return _jsonOk(null);
    });

    auth.dioForTesting = dio;
    addTearDown(() async {
      await auth.logout();
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });

    final cfg = await CloudInviteQuotaService.instance.fetchRegisterConfig();
    expect(cfg?.registerMode, 'INVITE_REQUIRED');
    expect(cfg?.defaultStorageEnabled, isFalse);

    final regOk = await auth.register(
      username: 'alice',
      password: 'Password123!',
      inviteCode: 'ADM5MB01',
    );
    expect(regOk, isTrue);

    await auth.applyLoginSession(
      token: _buildTestJwt(sub: '10', userName: 'alice'),
      refresh: 'ref-1',
      user: {'id': 10, 'username': 'alice'},
      fallbackUsername: 'alice',
    );

    final summary = await CloudInviteQuotaService.instance.fetchMyInviteSummary();
    expect(summary?.remainingInviteQuota, 4);
    expect(summary?.inviteGrantBytes, 0);

    final rule = HikerRule(
      id: 'deepapp_demo',
      title: storedTitle,
      url: 'deepapp://demo',
      type: 'deep_app',
      sourceJson: storedJson,
    );
    final shared = await RuleShareService.instance.generateShortCommand(rule);
    expect(shared.command, 'dccloud://INIT8899');

    final replaced = await CloudShareDriveService.instance.replaceWithRule(99, rule);
    expect(replaced.billedSizeBytes, 380);
    expect(replaced.initialShareCode, 'INIT8899');

    await CloudShareDriveService.instance.updateSettings(99, password: 'vip88');
    await expectLater(
      () => CloudShareDriveService.instance.pullPublicFile('dccloud://INIT8899'),
      throwsA(isA<CloudSharePasswordRequiredException>()),
    );
    final pulled = await CloudShareDriveService.instance.pullPublicFile('dccloud://INIT8899@vip88');
    expect(pulled.contentFormat, 'DEEPAPP_JSON');

    final reset = await CloudShareDriveService.instance.resetShareCode(99);
    expect(reset.initialShareCode, 'INIT8899');
    expect(reset.activeShareCode, 'RSET7766');

    await CloudShareDriveService.instance.deleteFile(99);
    expect(deletedFlag, isTrue);
  });

  test('紧凑全量备份编码裁剪去重与合并覆盖还原（不产生重复小程序）', () async {
    final db = await openIsolatedDb();
    addTearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });

    await AppDatabase.instance.insertOrUpdateRule(
      HikerRule(
        id: 'deepapp_cinema',
        title: '影院聚合',
        url: 'deepapp://cinema',
        type: 'deep_app',
        findRule: 'js: setResult([{title: "A"}])',
        sourceJson: jsonEncode({'kind': 'DeepApp', 'schemaVersion': '1.0', 'app': {'id': 'cinema', 'name': '影院聚合'}}),
      ),
    );
    await AppDatabase.instance.addRuleSource(
      const RuleSource(
        id: 'src_1',
        name: '自建仓库',
        url: 'https://example.com/rules.json',
        createdAt: 1700000000000,
      ),
    );
    await AppDatabase.instance.addFavorite(
      id: 'fav_1',
      ruleTitle: '影院聚合',
      title: '测试剧集',
      detailUrl: 'https://v.example.com/1',
    );
    await AppDatabase.instance.putVar('my:影院聚合:token', 'ok_token');
    await AppDatabase.instance.putVar('cloud_token', 'SHOULD_BE_EXCLUDED');

    final encoded = await DeepCloudCompactBackupCodec.encodeCurrentDatabaseGzip();
    expect(encoded.ruleCount, 1);
    expect(encoded.ruleSourceCount, 1);
    expect(encoded.favoriteCount, 1);
    final rawJsonMap = jsonDecode(utf8.decode(gzip.decode(encoded.gzipBytes))) as Map<String, dynamic>;
    final prefs = rawJsonMap['prefs'] as Map<String, dynamic>?;
    expect(prefs?.containsKey('cloud_token'), isFalse);
    expect(prefs?['my:影院聚合:token'], 'ok_token');

    // 同名规则覆盖导入验证：修改规则正文后再次导入，总量必须仍为 1 条
    final updatedJson = jsonEncode({
      'title': '影院聚合',
      'url': 'hiker://empty',
      'find_rule': 'js: setResult([{title: "UPDATED"}])',
    });
    final reimport = await RuleImportService.instance.parseAndImport(updatedJson);
    expect(reimport.success, isTrue);
    final allAfter = await AppDatabase.instance.getAllRules();
    expect(allAfter.length, 1);
    expect(allAfter.first.findRule, contains('UPDATED'));

    // 云端 BACKUP_JSON 拉取还原验证
    final restored = await DeepCloudCompactBackupCodec.restoreFromPull(
      contentFormat: 'BACKUP_JSON',
      contentText: jsonEncode(rawJsonMap),
    );
    expect(restored.success, isTrue);
    expect((await AppDatabase.instance.getAllRules()).length, 1);
  });

  testWidgets('CloudShareDrivePage 展示首次分享码并弹出删除失效强警告确认框', (tester) async {
    final auth = CloudAuthService.instance;
    final dio = Dio();
    dio.httpClientAdapter = _StatefulCloudMockAdapter((options) async {
      final path = options.uri.path;
      if (path.endsWith('/api/v1/user/webdav')) return _jsonOk(null);
      if (path.endsWith('/api/v1/market/cloud-shares/me')) {
        return _jsonOk({
          'usedBytes': 1024,
          'quotaBytes': 5242880,
          'remainingBytes': 5241856,
          'quotaEnabled': true,
          'files': [
            {
              'id': 7,
              'fileType': 'NATIVE_RULE',
              'appId': 'cinema',
              'title': '星际影视',
              'initialShareCode': 'FRST1111',
              'activeShareCode': 'CURR2222',
              'shareUri': 'dccloud://CURR2222',
              'passwordProtected': true,
              'expired': false,
              'rawSizeBytes': 2048,
              'billedSizeBytes': 1024,
              'downloadCount': 3,
              'resetCount': 1,
            },
          ],
        });
      }
      return _jsonOk(null);
    });
    auth.dioForTesting = dio;
    late Database db;
    await tester.runAsync(() async {
      db = await openIsolatedDb();
      await auth.applyLoginSession(
        token: _buildTestJwt(sub: '10', userName: 'alice'),
        refresh: 'r',
        user: {'id': 10, 'username': 'alice'},
        fallbackUsername: 'alice',
      );
    });

    await tester.pumpWidget(const MaterialApp(home: CloudShareDrivePage()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('星际影视'), findsOneWidget);
    expect(find.textContaining('FRST1111'), findsOneWidget);
    expect(find.textContaining('dccloud://CURR2222'), findsOneWidget);
    expect(find.textContaining('分享口令默认永久有效'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.textContaining('删除文件会导致对应的分享码'), findsOneWidget);

    await tester.runAsync(() async {
      await auth.logout();
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });
  });
}
