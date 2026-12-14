import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/market/rule_merge_strategy.dart';
import 'package:deepcloud_mobile/core/sync/sync_manager.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_service.dart';
import 'package:deepcloud_mobile/core/sync/webdav_restore_helper.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/webdav_subpage.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/webdav_sync_policy_card.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('1. WebDavSyncService 上传/下载超时不低于 120 秒且 URL 防重拼接正确', () {
    expect(WebDavSyncService.defaultTransferTimeout.inSeconds, greaterThanOrEqualTo(120));
    expect(WebDavSyncService.defaultConnectTimeout.inSeconds, greaterThanOrEqualTo(15));

    final svc = WebDavSyncService.instance;
    expect(
      svc.resolveUrl('https://dav.jianguoyun.com/dav/', '/deepcloud', 'deepcloud_sync_latest.json'),
      equals('https://dav.jianguoyun.com/dav/deepcloud/deepcloud_sync_latest.json'),
    );
    expect(
      svc.resolveUrl('https://dav.jianguoyun.com/dav/deepcloud/', '/deepcloud', 'a.json'),
      equals('https://dav.jianguoyun.com/dav/deepcloud/a.json'),
    );
  });

  test('2. CloudAuthService.logout 同时清除登录态与本机 WebDAV 凭据', () async {
    await AppDatabase.instance.putVar('cloud_token', 'fake_token');
    await AppDatabase.instance.putVar('cloud_refresh_token', 'fake_refresh');
    await AppDatabase.instance.putVar('cloud_user_info', '{"id":"1","username":"demo"}');
    await AppDatabase.instance.putVar('sys_last_sync_timestamp', '123456789');
    await SyncManager.instance.saveWebDavConfig(
      const WebDavConfig(
        url: 'https://dav.jianguoyun.com/dav/',
        username: 'user@example.com',
        password: 'app-secret-password',
        remoteDir: '/deepcloud',
      ),
      syncToCloud: false,
    );

    await CloudAuthService.instance.logout();

    expect(CloudAuthService.instance.isLoggedIn, isFalse);
    expect(await AppDatabase.instance.getVar('cloud_token'), anyOf(isNull, isEmpty));
    expect(await AppDatabase.instance.getVar('cloud_refresh_token'), anyOf(isNull, isEmpty));
    expect(await AppDatabase.instance.getVar('cloud_user_info'), anyOf(isNull, isEmpty));
    expect(await AppDatabase.instance.getVar('sys_webdav_config'), anyOf(isNull, isEmpty));
    expect(await AppDatabase.instance.getVar('sys_last_sync_timestamp'), anyOf(isNull, isEmpty));
    expect(SyncManager.instance.webDavConfig.url, isEmpty);
    expect(SyncManager.instance.webDavConfig.password, isEmpty);
  });

  testWidgets('3. WebDavSubpage 手机端单列布局且支持登录自动回填与注销自动清空', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.runAsync(() => SyncManager.instance.clearLocalWebDavConfig());
    await tester.pumpWidget(const MaterialApp(home: WebDavSubpage()));
    await tester.pumpAndSettle();

    expect(find.text('WebDAV 服务器地址'), findsOneWidget);
    expect(find.text('用户名 / 账号'), findsOneWidget);
    expect(find.text('密码 / 第三方应用密码'), findsOneWidget);
    expect(find.text('远端存储目录'), findsOneWidget);
    expect(find.text('保存配置（自动验证连接）'), findsOneWidget);
    expect(find.text('测试连接'), findsNothing);

    final userRect = tester.getRect(find.byType(TextField).at(1));
    final passRect = tester.getRect(find.byType(TextField).at(2));
    expect(passRect.top, greaterThan(userRect.bottom));

    // 模拟登录拉取云端 WebDAV 凭据后自动回填表单
    await tester.runAsync(
      () => SyncManager.instance.saveWebDavConfig(
        const WebDavConfig(
          url: 'https://dav.jianguoyun.com/dav/',
          username: 'user@example.com',
          password: 'app-secret-password',
          remoteDir: '/deepcloud',
        ),
        syncToCloud: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      (tester.widget<TextField>(find.byType(TextField).at(0))).controller?.text,
      equals('https://dav.jianguoyun.com/dav/'),
    );
    expect(
      (tester.widget<TextField>(find.byType(TextField).at(1))).controller?.text,
      equals('user@example.com'),
    );
    expect(
      (tester.widget<TextField>(find.byType(TextField).at(2))).controller?.text,
      equals('app-secret-password'),
    );

    // 模拟退出登录：表单同步清空
    await tester.runAsync(() => CloudAuthService.instance.logout());
    await tester.pumpAndSettle();

    expect(
      (tester.widget<TextField>(find.byType(TextField).at(0))).controller?.text,
      isEmpty,
    );
    expect(
      (tester.widget<TextField>(find.byType(TextField).at(2))).controller?.text,
      isEmpty,
    );
  });

  test('4. WebDavRestoreHelper 安全字段清洗与别名兼容对齐', () {
    const validRuleCols = {'id', 'title', 'preRule', 'find_rule', 'rule_group', 'create_time'};
    final dirtyRule = {
      'title': '测试规则',
      'pre_rule': 'console.log("hello");',
      'findRule': 'body&&text',
      'group': '影视',
      'unknown_custom_col': 'should_be_stripped',
    };

    final cleaned = WebDavRestoreHelper.cleanRuleItem(dirtyRule, validRuleCols);
    expect(cleaned, isNotNull);
    expect(cleaned!['title'], equals('测试规则'));
    expect(cleaned['preRule'], equals('console.log("hello");'));
    expect(cleaned['find_rule'], equals('body&&text'));
    expect(cleaned['rule_group'], equals('影视'));
    expect(cleaned.containsKey('unknown_custom_col'), isFalse);

    const validHistoryCols = {'id', 'rule_title', 'detail_url', 'progress', 'update_time'};
    final dirtyHistory = {
      'id': 9999, // 应该被移除，防止与本地自增主键冲突
      'rule_title': '海阔测试',
      'detail_url': 'https://example.com/play/1',
      'extra_bogus': 'bad',
    };
    final cleanedHistory = WebDavRestoreHelper.cleanHistoryItem(dirtyHistory, validHistoryCols);
    expect(cleanedHistory, isNotNull);
    expect(cleanedHistory!.containsKey('id'), isFalse);
    expect(cleanedHistory['rule_title'], equals('海阔测试'));
    expect(cleanedHistory.containsKey('extra_bogus'), isFalse);

    const validStorageCols = {'storage_key', 'storage_value', 'update_time'};
    final dirtyStorage = {
      'storage_key': 'user_cookie',
      'storage_value': 123456, // 应当转为 String '123456'
    };
    final cleanedStorage = WebDavRestoreHelper.cleanStorageItem(dirtyStorage, validStorageCols);
    expect(cleanedStorage, isNotNull);
    expect(cleanedStorage!['storage_value'], equals('123456'));
  });

  test('5. WebDavRestoreHelper.parsePropfindXml 支持 .json 与 .zip 备份包解析与时间倒序', () {
    const xml = '''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/deepcloud/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/deepcloud/deepcloud_backup_20261125_215741.json</D:href>
    <D:propstat><D:prop><D:getlastmodified>Wed, 25 Nov 2026 13:57:41 GMT</D:getlastmodified></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/deepcloud/backup-2026-11-25-V8.66-q.zip</D:href>
    <D:propstat><D:prop><D:getlastmodified>Wed, 25 Nov 2026 14:00:00 GMT</D:getlastmodified></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/deepcloud/ignore_other.txt</D:href>
    <D:propstat><D:prop><D:getlastmodified>Wed, 25 Nov 2026 12:00:00 GMT</D:getlastmodified></D:prop></D:propstat>
  </D:response>
</D:multistatus>''';

    final files = WebDavRestoreHelper.parsePropfindXml(xml, '/dav/deepcloud');
    expect(files.length, equals(2));
    expect(files[0].fileName, equals('backup-2026-11-25-V8.66-q.zip'));
    expect(files[1].fileName, equals('deepcloud_backup_20261125_215741.json'));
  });

  test('6. DeepApp 防腐蚀守卫拦截残缺快照并阻止增量合流降级完整载荷', () {
    const validRuleCols = {'id', 'title', 'type', 'url', 'source_json', 'rule_group'};
    final validDeepAppJson = jsonEncode({
      'kind': 'DeepApp',
      'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵'},
      'pages': {
        'home': {
          'title': '首页',
          'onLoad': [
            {'action': 'runPipeline', 'pipeline': 'fetchHome'}
          ],
        },
      },
      'pipelines': {'fetchHome': []},
    });
    final flattenedCorruptedJson = jsonEncode({
      'id': 'deepapp_ysc-vod-matrix',
      'title': '影视仓多源直连矩阵',
      'url': 'deepapp://ysc-vod-matrix',
      'type': 'deep_app',
    });

    // 6.1 声明为 deep_app / deepapp:// 但缺少 kind/app/pages 的残缺快照必须被 cleanRuleItem 拦截
    expect(
      WebDavRestoreHelper.cleanRuleItem({
        'id': 'deepapp_ysc-vod-matrix',
        'title': '影视仓多源直连矩阵',
        'type': 'deep_app',
        'url': 'deepapp://ysc-vod-matrix',
        'source_json': flattenedCorruptedJson,
      }, validRuleCols),
      isNull,
    );
    expect(
      WebDavRestoreHelper.cleanRuleItem({
        'id': 'deepapp_ysc-vod-matrix',
        'title': '影视仓多源直连矩阵',
        'url': 'deepapp://ysc-vod-matrix',
        'source_json': '',
      }, validRuleCols),
      isNull,
    );

    // 6.2 完整 DeepApp 快照应正常放行（含 sourceJson 驼峰别名映射）
    final cleanedValid = WebDavRestoreHelper.cleanRuleItem({
      'id': 'deepapp_ysc-vod-matrix',
      'title': '影视仓多源直连矩阵',
      'type': 'deep_app',
      'url': 'deepapp://ysc-vod-matrix',
      'sourceJson': validDeepAppJson,
    }, validRuleCols);
    expect(cleanedValid, isNotNull);
    expect(cleanedValid!['source_json'], equals(validDeepAppJson));

    // 6.3 RuleMergeStrategy 禁止残缺 incoming 覆盖本机已有的完整 DeepApp sourceJson 与 pages
    final existing = HikerRule(
      id: 'deepapp_ysc-vod-matrix',
      title: '影视仓多源直连矩阵',
      url: 'deepapp://ysc-vod-matrix',
      type: 'deep_app',
      group: '影视',
      pages: '{"home":{}}',
      sourceJson: validDeepAppJson,
    );
    final corruptedIncoming = HikerRule(
      id: 'deepapp_ysc-vod-matrix',
      title: '影视仓多源直连矩阵',
      url: 'deepapp://ysc-vod-matrix',
      type: 'deep_app',
      pages: '',
      sourceJson: flattenedCorruptedJson,
    );
    final mergedGuarded = RuleMergeStrategy.merge(
      incoming: corruptedIncoming,
      existing: existing,
    );
    expect(mergedGuarded.sourceJson, equals(validDeepAppJson));
    expect(mergedGuarded.pages, equals('{"home":{}}'));

    // 6.4 合法新版 DeepApp 仍可正常更新覆盖
    final upgradedJson = jsonEncode({
      'kind': 'DeepApp',
      'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵 v2'},
      'pages': {'home': {'title': '新首页'}},
    });
    final upgradedIncoming = HikerRule(
      id: 'deepapp_ysc-vod-matrix',
      title: '影视仓多源直连矩阵',
      url: 'deepapp://ysc-vod-matrix',
      type: 'deep_app',
      pages: '{"home":{"title":"新首页"}}',
      sourceJson: upgradedJson,
    );
    final mergedUpgraded = RuleMergeStrategy.merge(
      incoming: upgradedIncoming,
      existing: existing,
    );
    expect(mergedUpgraded.sourceJson, equals(upgradedJson));
    expect(mergedUpgraded.pages, equals('{"home":{"title":"新首页"}}'));
  });

  testWidgets('7. WebDavSyncPolicySection 在 375px 与 340px 手机窄屏下零像素溢出', (tester) async {
    for (final width in [375.0, 340.0]) {
      await tester.binding.setSurfaceSize(Size(width, 760));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: WebDavSyncPolicySection(
                key: ValueKey('policy_$width'),
                busy: false,
                autoSyncOnStartup: false,
                autoPushEnabled: true,
                wifiOnly: true,
                allowSelfSignedCert: false,
                syncIntervalMinutes: 15,
                snapshotIntervalHours: 0,
                showCloudDeletedBanner: false,
                onAutoSyncChanged: (_) {},
                onAutoPushChanged: (_) {},
                onWifiOnlyChanged: (_) {},
                onAllowSelfSignedCertChanged: (_) {},
                onSyncIntervalChanged: (_) {},
                onSnapshotIntervalChanged: (_) {},
                onReuploadSnapshot: () {},
                onResetSyncState: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('自动同步频率'), findsOneWidget);
      expect(find.text('全量兜底周期'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });
}
