import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/core/market/rule_repo_auto_registrar.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_app_capability_binding_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_capability_install_helper.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/toolkits/dsl_capability_providers_panel.dart';

class _RepoMockAdapter implements HttpClientAdapter {
  final Map<String, String> responses;
  _RepoMockAdapter(this.responses);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    for (final entry in responses.entries) {
      if (url.contains(entry.key)) {
        return ResponseBody.fromString(
          entry.value,
          200,
          headers: {Headers.contentTypeHeader: ['application/json']},
        );
      }
    }
    return ResponseBody.fromString('not found', 404);
  }
}

Map<String, dynamic> _sampleTrackerPkgJson() => {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'demo-tracker-ext', 'name': '演示追更组件', 'version': 2, 'entryPage': 'home'},
      'exports': {
        'pipelines': {
          'loadTracking': {'description': '读取追更'},
          'isTracked': {'description': '检测追更状态'},
        },
      },
      'contributes': {
        'providers': [
          {'id': 'tracker-a', 'role': 'tracker-provider', 'pipeline': 'loadTracking', 'description': '读取追更列表', 'priority': 10},
          {'id': 'tracker-b', 'role': 'tracker-provider', 'pipeline': 'isTracked', 'description': '检测追更状态', 'priority': 9},
        ],
      },
      'pipelines': {
        'loadTracking': {
          'steps': [
            {'op': 'hostQuery', 'target': 'static', 'value': [{'title': '追更返回项'}]},
          ],
        },
        'isTracked': {
          'steps': [
            {'op': 'hostQuery', 'target': 'static', 'value': {'tracked': true}},
          ],
        },
      },
      'pages': {
        'home': {'title': '追更组件', 'root': {'id': 'r', 'type': 'Page'}},
      },
    };

Map<String, dynamic> _loadRuleJson(String slug) {
  final candidates = [
    p.join('..', 'deepcloud-rules', 'rules', 'tool', slug, 'rule.json'),
    p.join('deepcloud-rules', 'rules', 'tool', slug, 'rule.json'),
  ];
  return jsonDecode(candidates.map(File.new).firstWhere((f) => f.existsSync()).readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('内置 CapabilityProviders 双分区组件与影客按需隐藏测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      DslIsolateExecutor.evictAllForTest();
      DslAppCapabilityBindingStore.resetForTest();
      ContributionRegistry.instance.resetAllForTest();
      tempDir = await Directory.systemTemp.createTemp('dc_cap_providers_v2_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'cap_test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      await DatabaseSchemaMigrator.ensureTableColumns(testDb);
      AppDatabase.instance.setDatabaseForTesting(testDb);
      MarketService.instance.setDioForTesting(null);
      await MarketService.instance.setSubscriptionUrl(null);
    });

    tearDown(() async {
      MarketService.instance.setDioForTesting(null);
      DslAppCapabilityBindingStore.resetForTest();
      ContributionRegistry.instance.resetAllForTest();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    testWidgets('按小程序双分区展示：一对外导出 + 二插件按 appId 聚合，停用后本小程序隔离失效且卡片保留', (tester) async {
      final hostPkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'mini-consumer', 'name': '演示宿主', 'version': 1, 'entryPage': 'home'},
        'roles': ['searchable-source'],
        'pipelines': {
          'search': {'steps': [{'op': 'hostQuery', 'target': 'static', 'value': []}]},
          'checkTrack': {
            'steps': [{'op': 'callRole', 'role': 'tracker-provider', 'pipeline': 'isTracked', 'fallback': {'tracked': false}}],
          },
        },
        'pages': {
          'home': {
            'title': '能力面板',
            'root': {
              'id': 'root',
              'type': 'Page',
              'children': [
                {
                  'id': 'cap_widget',
                  'type': 'CapabilityProviders',
                  'props': {
                    'title': '演示宿主能力管理',
                    'dependencies': [
                      {
                        'appId': 'demo-tracker-ext',
                        'role': 'tracker-provider',
                        'title': '剧集追更插件',
                        'description': '提供追更列表和状态检查',
                      },
                      {
                        'appId': 'demo-meta-ext',
                        'role': 'metadata-provider',
                        'title': 'TMDB 刮削插件',
                        'description': '需要外部刮削支持',
                      },
                    ],
                  },
                },
              ],
            },
          },
        },
      });

      final trackerPkg = DeepAppPackage.fromJson(_sampleTrackerPkgJson());
      await tester.runAsync(() async {
        ContributionRegistry.instance.registerDeepApp(hostPkg);
        ContributionRegistry.instance.registerDeepApp(trackerPkg);
        await DslAppRepository.saveRawPackageJson(_sampleTrackerPkgJson());
        await DslAppCapabilityBindingStore.ensureLoaded('mini-consumer');
      });

      final openedApps = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: hostPkg,
              root: hostPkg.pages['home']!.root,
              state: hostPkg.pages['home']!.state,
              form: const {},
              onFormChanged: (_, __) {},
              onTriggerActions: (acts, {item, index, event}) {
                for (final a in acts) {
                  if (a['type'] == 'navigate' && a['app'] != null) openedApps.add('${a['app']}');
                }
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(DslCapabilityProvidersPanel), findsOneWidget);
      expect(find.text('一、当前小程序对外提供的能力（1）'), findsOneWidget);
      expect(find.textContaining('二、需要外部插件完善的功能（1/2 已就绪）'), findsOneWidget);
      // 同一插件导出的 2 个 provider 聚合为 1 张插件卡
      expect(find.text('剧集追更插件'), findsOneWidget);
      expect(find.text('v2'), findsOneWidget);
      expect(find.text('TMDB 刮削插件'), findsOneWidget);
      expect(find.text('未安装'), findsOneWidget);

      // 停用依赖插件前的 callRole 正常命中 trackerPkg
      final exec = DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById);
      final beforeRes = await tester.runAsync(() => exec.execute(hostPkg, 'checkTrack', const {}));
      expect(beforeRes?.data['tracked'], isTrue);

      // 关闭「剧集追更插件」（第 2 个 Switch 是依赖卡的开关）
      await tester.tap(find.byType(Switch).at(1));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(DslAppCapabilityBindingStore.isDisabledSync('mini-consumer', 'demo-tracker-ext'), isTrue);
      expect(find.text('已停用'), findsOneWidget);
      expect(find.text('剧集追更插件'), findsOneWidget);

      // 停用后 callRole 对本小程序走 fallback，不再调用该插件
      final afterRes = await tester.runAsync(() => exec.execute(hostPkg, 'checkTrack', const {}));
      expect(afterRes?.data['tracked'], isFalse);

      await tester.tap(find.text('剧集追更插件'));
      await tester.pump();
      expect(openedApps, contains('demo-tracker-ext'));
    });

    test('就地一键安装：外部清单 installUrl 与已配仓库均可原地直装，无源时拒兜底 client 硬编码地址', () async {
      // 1) 无配置仓库且无 installUrl -> 返回 needsManualImport: true
      const noSrcReq = CapabilityRequirement(appId: 'unknown-ext', role: 'tracker-provider', title: '未知插件');
      final noSrcRes = await DslCapabilityInstallHelper.installDependencyInPlace(noSrcReq, hostAppId: 'host-a');
      expect(noSrcRes.ok, isFalse);
      expect(noSrcRes.needsManualImport, isTrue);

      // 2) 外部 DeepApp 清单携带 installUrl -> 原地直接下载安装（不跳转规则仓库页面）
      final dio = Dio(BaseOptions(responseType: ResponseType.plain));
      dio.httpClientAdapter = _RepoMockAdapter({
        'demo-tracker-ext/rule.json': jsonEncode(_sampleTrackerPkgJson()),
      });
      MarketService.instance.setDioForTesting(dio);

      const urlReq = CapabilityRequirement(
        appId: 'demo-tracker-ext',
        role: 'tracker-provider',
        title: '演示追更组件',
        installUrl: 'https://repo.example.test/tools/demo-tracker-ext/rule.json',
      );
      final directRes = await DslCapabilityInstallHelper.installDependencyInPlace(urlReq, hostAppId: 'host-a');
      expect(directRes.ok, isTrue);
      expect(ContributionRegistry.instance.bundleFor('demo-tracker-ext'), isNotNull);

      // 3) 若未传 installUrl 但用户已配规则仓库 -> 从仓库自动匹配直装
      final dio2 = Dio(BaseOptions(responseType: ResponseType.plain));
      dio2.httpClientAdapter = _RepoMockAdapter({
        'rules-index.json': jsonEncode({
          'name': 'MockRepo',
          'rules': [
            {
              'id': 'tool:repo-meta-ext',
              'name': '仓库刮削包',
              'category': 'tool',
              'ruleUrl': 'https://repo.example.test/tools/repo-meta-ext.json',
            },
          ],
        }),
        'repo-meta-ext.json': jsonEncode({
          ..._sampleTrackerPkgJson(),
          'app': {'id': 'repo-meta-ext', 'name': '仓库刮削包', 'version': 1, 'entryPage': 'home'},
          'contributes': {
            'providers': [
              {'id': 'meta-p', 'role': 'metadata-provider', 'pipeline': 'loadTracking', 'description': '刮削'},
            ],
          },
        }),
      });
      MarketService.instance.setDioForTesting(dio2);
      await RuleRepoAutoRegistrar.registerOrActivate(url: 'https://repo.example.test/rules-index.json', name: 'MockRepo');

      const repoReq = CapabilityRequirement(appId: 'repo-meta-ext', role: 'metadata-provider', title: '仓库刮削包');
      final repoRes = await DslCapabilityInstallHelper.installDependencyInPlace(repoReq, hostAppId: 'host-a');
      expect(repoRes.ok, isTrue);
      expect(ContributionRegistry.instance.bundleFor('repo-meta-ext'), isNotNull);
    });

    testWidgets('影客 v15：侧边栏不展示能力组件；未装或停用网盘时设置页隐藏网盘分组，安装启用后立即显示', (tester) async {
      final yingkeJson = _loadRuleJson('biecuile-shell-template');
      final yingke = DeepAppPackage.fromJson(yingkeJson);
      final home = yingke.pages['home']!;

      // 1) 验证左侧 SidebarShell 不含「能力组件」
      final sections = home.root.props['sections'] as List;
      final sidebarText = jsonEncode(sections);
      expect(sidebarText.contains('能力组件'), isFalse);

      // 2) 未安装网盘组件时，capabilityStatus.hasNetdisk 为 false -> 设置页隐藏网盘分组与条目
      final exec = DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById);
      final capEmpty = await tester.runAsync(() => exec.execute(yingke, 'loadCapabilityStatus', const {}));
      expect(capEmpty?.data['hasNetdisk'], isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: yingke,
              root: home.root,
              state: {
                ...home.state,
                'activeView': 'settings',
                'capabilityStatus': capEmpty!.data,
              },
              form: const {},
              onFormChanged: (_, __) {},
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('能力组件与依赖插件'), findsOneWidget);
      expect(find.text('网盘服务'), findsNothing);
      expect(find.text('网盘账号'), findsNothing);
      expect(find.text('阿里云盘'), findsNothing);

      // 3) 安装网盘插件并同步后，capabilityStatus.hasNetdisk 变为 true -> 设置页显示网盘入口；若在影客内停用则再次隐藏
      await tester.runAsync(() async {
        await DslAppRepository.saveRawPackageJson(_loadRuleJson('toolkit-netdisk-accounts'));
        await DslAppRepository.syncContributions();
      });
      final capInstalled = await tester.runAsync(() => exec.execute(yingke, 'loadCapabilityStatus', const {}));
      expect(capInstalled?.data['hasNetdisk'], isTrue);

      await tester.runAsync(() => DslAppCapabilityBindingStore.setDependencyEnabled('biecuile-shell-template', 'toolkit-netdisk-accounts', false));
      final capDisabled = await tester.runAsync(() => exec.execute(yingke, 'loadCapabilityStatus', const {}));
      expect(capDisabled?.data['hasNetdisk'], isFalse);

      // 4) 独立 pages.capabilities 视图正常渲染双分区且不展示大框副标题，支持点击返回
      final capPage = yingke.pages['capabilities']!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: yingke,
              root: capPage.root,
              state: capPage.state,
              form: const {},
              onFormChanged: (_, __) {},
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(DslCapabilityProvidersPanel), findsOneWidget);
      expect(find.text('返回'), findsOneWidget);
      expect(find.textContaining('上区展示当前小程序向外提供的能力'), findsNothing);
      expect(find.text('网盘服务与账号登录'), findsOneWidget);
      expect(find.text('剧集追更服务'), findsOneWidget);

      // 5) 在 SidebarShell 内通过 backView: 'settings' 渲染时展示「返回设置」且点击可回调返回设置视图
      final homeEvents = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: yingke,
              root: home.root,
              state: {...home.state, 'activeView': 'capabilities'},
              form: const {},
              onFormChanged: (_, __) {},
              onTriggerActions: (acts, {item, index, event}) {
                for (final a in acts) {
                  if (a['type'] == 'setState' && a['patch'] is Map) {
                    homeEvents.add('${a['patch']['activeView'] ?? ''}');
                  }
                }
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('返回设置'), findsOneWidget);
      await tester.tap(find.text('返回设置'));
      await tester.pump();
      expect(homeEvents, contains('settings'));
    });
  });
}
