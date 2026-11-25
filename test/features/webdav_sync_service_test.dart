import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/sync/sync_manager.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/webdav_subpage.dart';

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
}
