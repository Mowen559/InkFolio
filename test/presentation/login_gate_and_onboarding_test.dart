import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_vault_store.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_drive_service.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/core/market/user_rule_repo_bootstrap_service.dart';
import 'package:deepcloud_mobile/presentation/components/cloud_login_gate.dart';
import 'package:deepcloud_mobile/presentation/components/market_onboarding_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/market_version_history_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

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

  String makeJwt(int expSec) {
    String b64(Object obj) => base64Url.encode(utf8.encode(jsonEncode(obj))).replaceAll('=', '');
    return '${b64({'alg': 'RS256'})}.${b64({'sub': '88', 'username': 'mowen', 'exp': expSec})}.sig';
  }

  testWidgets('CloudLoginGate 仅拦截未登录设备，已登录过（含重开离线）直接放行，显式登出才重拦截', (tester) async {
    late Database db;
    late Directory tmpDir;
    await tester.runAsync(() async {
      db = await openIsolatedDb();
      tmpDir = await Directory.systemTemp.createTemp('dc_login_gate_');
      CloudAuthVaultStore.instance.setVaultPathForTesting(p.join(tmpDir.path, 'vault.json'));
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        CloudAuthService.instance.dioForTesting = Dio();
        CloudAuthVaultStore.instance.setVaultPathForTesting(null);
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
    });

    final auth = CloudAuthService.instance;
    auth.dioForTesting = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: {'code': 200, 'data': {'enabled': false, 'registerMode': 'INVITE_OPTIONAL'}},
        ));
      }));
    auth.setSessionForTesting(token: '', loggedIn: false, hasLoggedInOnce: false, sessionHydrated: true, notify: true);

    await tester.pumpWidget(
      const MaterialApp(
        home: CloudLoginGate(child: Scaffold(body: Text('HOME_READY'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('登录墨海云笈'), findsOneWidget);
    expect(find.text('HOME_READY'), findsNothing);

    // 模拟已登录一次，随后即使单令牌过期未连网（loggedIn=false 但 hasLoggedInOnce=true）仍直接进入主页
    auth.setSessionForTesting(
      token: makeJwt(DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600),
      loggedIn: true,
      hasLoggedInOnce: true,
      notify: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('HOME_READY'), findsOneWidget);

    auth.setSessionForTesting(token: '', loggedIn: false, hasLoggedInOnce: true, sessionHydrated: true, notify: true);
    await tester.pumpAndSettle();
    expect(find.text('HOME_READY'), findsOneWidget);

    // 显式登出 -> 重新拦截回登录门禁
    await tester.runAsync(() => auth.logout());
    await tester.pumpAndSettle();
    expect(find.text('登录墨海云笈'), findsOneWidget);
    expect(find.text('HOME_READY'), findsNothing);
  });

  test('UserRuleRepoBootstrapService 绑定服务端统一仓库 URL 并在引导完成后幂等跳过', () async {
    final db = await openIsolatedDb();
    final tmpDir = await Directory.systemTemp.createTemp('dc_repo_boot_');
    CloudAuthVaultStore.instance.setVaultPathForTesting(p.join(tmpDir.path, 'vault.json'));
    CloudAuthService.instance.setSessionForTesting(token: 'tk', userId: '77', loggedIn: true);

    final mockClient = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: jsonEncode({
            'version': '1.0.0',
            'total': 3,
            'rules': [
              {
                'id': 'tool:biecuile-shell-template',
                'title': '影客',
                'category': 'tool',
                'recommendTier': 'core',
                'sortOrder': 10,
                'version': '17',
                'description': '核心聚合壳',
                'ruleUrl': 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules/tool/biecuile-shell-template/rule.json',
                'versions': [
                  {
                    'version': '17',
                    'contentHash': 'abc123def456',
                    'updatedAt': '2026-12-09',
                    'ruleUrl': 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/history/tool/biecuile-shell-template/v17.json',
                  },
                ],
              },
              {
                'id': 'video:quark-admin',
                'title': 'Quark.简',
                'category': 'video',
                'recommendTier': 'recommended',
                'sortOrder': 200,
                'version': '35',
                'description': '网盘解析',
                'ruleUrl': 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules/video/quark-admin/rule.json',
              },
              {
                'id': 'video:normal',
                'title': '普通站',
                'category': 'video',
                'recommendTier': 'standard',
                'sortOrder': 600,
                'version': '1',
                'description': '普通站',
                'ruleUrl': 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules/video/normal/rule.json',
              },
            ],
          }),
        ));
      }));
    MarketService.instance.setDioForTesting(mockClient);

    final boot = UserRuleRepoBootstrapService.instance;
    boot.fetchBindingOverride = () async => const UserRuleRepoBinding(
          bound: true,
          repoUrl: 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json',
          repoName: '墨海官方规则库',
          onboardingCompleted: false,
        );
    var markedRemote = false;
    boot.markOnboardingRemoteOverride = () async => markedRemote = true;

    addTearDown(() async {
      boot.fetchBindingOverride = null;
      boot.markOnboardingRemoteOverride = null;
      MarketService.instance.setDioForTesting(null);
      CloudAuthVaultStore.instance.setVaultPathForTesting(null);
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    final prep = await boot.prepareOnboardingIfNeeded();
    expect(prep.repoUrl, 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json');
    expect(await MarketService.instance.getSubscriptionUrl(), prep.repoUrl);
    expect(prep.candidates.map((e) => e.id).toList(), [
      'tool:biecuile-shell-template',
      'video:quark-admin',
      'video:normal',
    ]);
    expect(prep.candidates.first.versions.single.version, '17');

    await boot.markOnboardingCompleted('77');
    expect(markedRemote, isTrue);
    final prepAgain = await boot.prepareOnboardingIfNeeded();
    expect(prepAgain.candidates, isEmpty);
  });

  testWidgets('MarketOnboardingDialog 按「影视→短剧→漫画→小说→音乐→听书→工具」分步引导并兼容窄屏 + MarketVersionHistorySheet', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final candidates = [
      MarketRuleItem.fromJson({
        'id': 'tool:core-1',
        'title': '影客核心服务',
        'category': 'tool',
        'recommendTier': 'core',
        'sortOrder': 10,
        'description': '基础播放聚合服务',
        'version': '17',
        'ruleUrl': 'https://example.com/core.json',
        'versions': [
          {'version': '17', 'contentHash': 'h17', 'updatedAt': '2026-12-10', 'ruleUrl': 'https://example.com/v17.json'},
          {'version': '16', 'contentHash': 'h16', 'updatedAt': '2026-12-01', 'ruleUrl': 'https://example.com/v16.json'},
        ],
      }),
      MarketRuleItem.fromJson({
        'id': 'short_drama:hongguo-duanju',
        'title': '红果短剧',
        'category': 'short_drama',
        'recommendTier': 'recommended',
        'sortOrder': 210,
        'description': '红果短剧聚合源',
        'version': '295',
        'ruleUrl': 'https://example.com/hongguo.json',
      }),
      MarketRuleItem.fromJson({
        'id': 'audio:music-1',
        'title': '枕音',
        'category': 'audio',
        'recommendTier': 'recommended',
        'sortOrder': 260,
        'description': '多源聚合音乐台',
        'version': '5',
        'ruleUrl': 'https://example.com/music.json',
      }),
      MarketRuleItem.fromJson({
        'id': 'audiobook:ting-1',
        'title': '书音FM听书',
        'category': 'audiobook',
        'recommendTier': 'recommended',
        'sortOrder': 265,
        'description': '有声小说与听书聚合',
        'version': '10',
        'ruleUrl': 'https://example.com/audiobook.json',
      }),
      MarketRuleItem.fromJson({
        'id': 'novel:book-1',
        'title': '墨海小说',
        'category': 'novel',
        'recommendTier': 'standard',
        'sortOrder': 400,
        'description': '小说书源聚合',
        'version': '1',
        'ruleUrl': 'https://example.com/novel.json',
      }),
      MarketRuleItem.fromJson({
        'id': 'comic:manga-1',
        'title': '阅动漫',
        'category': 'comic',
        'recommendTier': 'standard',
        'sortOrder': 720,
        'description': '漫画聚合浏览',
        'version': '2',
        'ruleUrl': 'https://example.com/comic.json',
      }),
      MarketRuleItem.fromJson({
        'id': 'video:opt-1',
        'title': '精选影视源',
        'category': 'video',
        'recommendTier': 'recommended',
        'sortOrder': 200,
        'description': '可选精选影视',
        'version': '3',
        'ruleUrl': 'https://example.com/opt.json',
      }),
      MarketRuleItem.fromJson({
        'id': 'video:std-1',
        'title': '普通影视站',
        'category': 'video',
        'recommendTier': 'standard',
        'sortOrder': 600,
        'description': '常规影视站点',
        'version': '1',
        'ruleUrl': 'https://example.com/std.json',
      }),
    ];

    final steps = MarketOnboardingDialog.buildCategorySteps(candidates);
    expect(steps.map((s) => s.label).toList(), ['影视', '短剧', '漫画', '小说', '音乐', '听书', '工具']);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarketOnboardingDialog(candidates: candidates),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 第 1 步：影视（默认勾选推荐项，可点击全选本类）
    expect(tester.takeException(), isNull);
    expect(find.text('第 1/7 步 · 影视 (2)'), findsOneWidget);
    expect(find.text('精选影视源'), findsOneWidget);
    expect(find.text('普通影视站'), findsOneWidget);
    expect(find.text('影客核心服务'), findsNothing);
    expect(find.text('安装并下一步 (1)'), findsOneWidget);

    await tester.tap(find.text('全选本类'));
    await tester.pumpAndSettle();
    expect(find.text('安装并下一步 (2)'), findsOneWidget);

    // 跳过当前「影视」进入第 2 步「短剧」
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(find.text('第 2/7 步 · 短剧 (1)'), findsOneWidget);
    expect(find.text('红果短剧'), findsOneWidget);
    expect(find.text('安装并下一步 (1)'), findsOneWidget);

    // 跳过「短剧」进入第 3 步「漫画」
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(find.text('第 3/7 步 · 漫画 (1)'), findsOneWidget);
    expect(find.text('阅动漫'), findsOneWidget);
    expect(find.text('下一步'), findsOneWidget);

    // 点「下一步」依次经过 小说 -> 音乐 -> 听书 -> 工具
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('第 4/7 步 · 小说 (1)'), findsOneWidget);
    expect(find.text('墨海小说'), findsOneWidget);

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('第 5/7 步 · 音乐 (1)'), findsOneWidget);
    expect(find.text('枕音'), findsOneWidget);
    expect(find.text('安装并下一步 (1)'), findsOneWidget);

    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(find.text('第 6/7 步 · 听书 (1)'), findsOneWidget);
    expect(find.text('书音FM听书'), findsOneWidget);
    expect(find.text('安装并下一步 (1)'), findsOneWidget);

    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(find.text('第 7/7 步 · 工具 (1)'), findsOneWidget);
    expect(find.text('影客核心服务'), findsOneWidget);
    expect(find.text('安装并完成 (1)'), findsOneWidget);

    // 上一步回退到「听书」
    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('第 6/7 步 · 听书 (1)'), findsOneWidget);

    // 验证历史版本快照切换抽屉可选中 v16 历史版本并替换 ruleUrl
    MarketRuleVersion? pickedVersion;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                pickedVersion = await MarketVersionHistorySheet.show(ctx, item: candidates.first, installedVersion: '17');
              },
              child: const Text('版本历史'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('版本历史'));
    await tester.pumpAndSettle();
    expect(find.text('使用中'), findsOneWidget);
    expect(find.text('安装此版'), findsOneWidget);
    await tester.tap(find.text('安装此版'));
    await tester.pumpAndSettle();
    expect(pickedVersion?.version, '16');
    final rolled = candidates.first.withVersionSnapshot(pickedVersion!);
    expect(rolled.version, '16');
    expect(rolled.ruleUrl, 'https://example.com/v16.json');
  });

  testWidgets('MarketOnboardingDialog 限制整个弹窗高度并在多条目时支持下拉滚动', (tester) async {
    tester.view.physicalSize = const Size(640, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final manyRules = List.generate(
      20,
      (i) => MarketRuleItem.fromJson({
        'id': 'video:many_$i',
        'title': '滚动测试规则_$i',
        'category': 'video',
        'recommendTier': i == 0 ? 'recommended' : 'standard',
        'sortOrder': 100 + i,
        'description': '用于验证限制弹窗高度与列表滚动的第 $i 条规则说明',
        'version': '1',
        'ruleUrl': 'https://example.com/$i.json',
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showDialog<void>(
                context: ctx,
                builder: (_) => MarketOnboardingDialog(candidates: manyRules),
              ),
              child: const Text('打开引导'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开引导'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final dialogCardSize = tester.getSize(
      find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first,
    );
    expect(dialogCardSize.height, lessThanOrEqualTo(350.0));
    await tester.scrollUntilVisible(find.text('滚动测试规则_19'), 120, scrollable: find.byType(Scrollable).last);
    expect(find.text('滚动测试规则_19'), findsOneWidget);
    await tester.tap(find.text('跳过全部'));
    await tester.pumpAndSettle();

    // 桌面高屏(1280x900)下总高度仍受 520px 上限约束
    tester.view.physicalSize = const Size(1280, 900);
    await tester.tap(find.text('打开引导'));
    await tester.pumpAndSettle();
    final tallDialogSize = tester.getSize(
      find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first,
    );
    expect(tallDialogSize.height, lessThanOrEqualTo(520.0));
    await tester.tap(find.text('跳过全部'));
    await tester.pumpAndSettle();
  });

  testWidgets('持久化记住离线模式且离线状态下 dccloud:// 免登录零墨水拉取', (tester) async {
    late Database db;
    late Directory tmpDir;
    await tester.runAsync(() async {
      db = await openIsolatedDb();
      tmpDir = await Directory.systemTemp.createTemp('dc_offline_gate_');
      CloudAuthVaultStore.instance.setVaultPathForTesting(p.join(tmpDir.path, 'vault.json'));
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        CloudAuthService.instance.dioForTesting = Dio();
        CloudAuthVaultStore.instance.setVaultPathForTesting(null);
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
    });

    final auth = CloudAuthService.instance;
    auth.dioForTesting = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        if (options.path.endsWith('/public/ABCD2345/meta')) {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': 200,
              'data': {
                'fileType': 'SHORT_TOKEN',
                'title': '测试口令',
                'shareCode': 'ABCD2345',
                'passwordProtected': false,
                'expired': false,
                'totalInkCost': 0,
              },
            },
          ));
          return;
        }
        if (options.path.endsWith('/public/ABCD2345/pull')) {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': 200,
              'data': {
                'fileId': 101,
                'fileType': 'SHORT_TOKEN',
                'title': '测试口令',
                'shareCode': 'ABCD2345',
                'contentFormat': 'SHORT_TOKEN',
                'contentText': '云6oooole/xxxxxx/free01\n小程序：离线提取',
                'inkCharged': 0,
                'unlockedByMe': true,
              },
            },
          ));
          return;
        }
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: {'code': 200, 'data': {'enabled': false, 'registerMode': 'INVITE_OPTIONAL'}},
        ));
      }));

    auth.setSessionForTesting(
      token: '',
      loggedIn: false,
      hasLoggedInOnce: false,
      offlineGuestMode: false,
      sessionHydrated: true,
      notify: true,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: CloudLoginGate(child: Scaffold(body: Text('HOME_READY'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂不登录，离线模式进入'), findsOneWidget);

    await tester.ensureVisible(find.text('暂不登录，离线模式进入'));
    await tester.tap(find.text('暂不登录，离线模式进入'));
    await tester.pumpAndSettle();
    expect(find.text('HOME_READY'), findsOneWidget);
    expect(auth.isOfflineGuestMode, isTrue);

    // 模拟冷重启：重置内存态再从本地持久层水合，离线模式仍持久化生效
    await tester.runAsync(() async {
      auth.setSessionForTesting(
        token: '',
        loggedIn: false,
        hasLoggedInOnce: false,
        offlineGuestMode: false,
        sessionHydrated: false,
      );
      await auth.hydrateLocalSession();
    });
    await tester.pumpAndSettle();
    expect(auth.isOfflineGuestMode, isTrue);
    expect(auth.canBypassLoginGate, isTrue);
    expect(find.text('HOME_READY'), findsOneWidget);

    // 离线未登录状态下直接拉取 dccloud:// 分享码：不报登录错误，不扣墨水
    late CloudSharePullResult pulled;
    await tester.runAsync(() async {
      pulled = await CloudShareDriveService.instance.pullPublicFile('dccloud://ABCD2345');
    });
    expect(pulled.contentFormat, 'SHORT_TOKEN');
    expect(pulled.contentText, contains('free01'));

    // 显式退出后恢复门禁拦截
    await tester.runAsync(() => auth.logout());
    await tester.pumpAndSettle();
    expect(auth.isOfflineGuestMode, isFalse);
    expect(find.text('登录墨海云笈'), findsOneWidget);
  });
}
