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
      'app': {'id': 'demo-tracker-ext', 'name': '演示追更组件', 'version': 1, 'entryPage': 'home'},
      'contributes': {
        'providers': [
          {
            'id': 'tracker-main',
            'role': 'tracker-provider',
            'pipeline': 'loadTracking',
            'description': '演示追更提供方',
            'priority': 10,
          },
        ],
      },
      'pipelines': {
        'loadTracking': {
          'steps': [
            {'op': 'hostQuery', 'target': 'static', 'value': []},
          ],
        },
      },
      'pages': {
        'home': {
          'title': '追更组件',
          'root': {'id': 'r', 'type': 'Page'},
        },
      },
    };

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('内置 CapabilityProviders 组件与影客独立能力页面测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      DslIsolateExecutor.evictAllForTest();
      ContributionRegistry.instance.resetAllForTest();
      tempDir = await Directory.systemTemp.createTemp('dc_cap_providers_test_');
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
      ContributionRegistry.instance.resetAllForTest();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    testWidgets('小程序独立引用 CapabilityProviders 并注册能力：区分已就绪/未装载，停用后仍保留可恢复', (tester) async {
      final hostPkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'mini-consumer', 'name': '示例消费端小程序', 'version': 1, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '能力面板',
            'state': {
              'dynamicReqs': [
                {'role': 'metadata-provider', 'title': '动态刮削扩展', 'suggestedAppId': 'demo-meta'},
              ],
            },
            'root': {
              'id': 'root',
              'type': 'Page',
              'children': [
                {
                  'id': 'cap_widget',
                  'type': 'CapabilityProviders',
                  'bind': r'${state.dynamicReqs}',
                  'props': {
                    'title': '自定义小程序能力中心',
                    'registry': [
                      {
                        'role': 'tracker-provider',
                        'title': '剧集追更服务',
                        'suggestedAppId': 'demo-tracker-ext',
                        'required': true,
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
      ContributionRegistry.instance.registerDeepApp(trackerPkg);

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
      expect(find.text('自定义小程序能力中心'), findsOneWidget);
      expect(find.text('剧集追更服务'), findsOneWidget);
      expect(find.text('已就绪 · 1 个提供方'), findsOneWidget);
      expect(find.text('动态刮削扩展'), findsOneWidget);
      expect(find.text('未装载'), findsOneWidget);

      // 停用已安装提供方：状态切为已停用，但行条目依然保留便于再次开启
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(find.text('已停用'), findsOneWidget);
      expect(find.text('演示追更提供方'), findsOneWidget);
      expect(ContributionRegistry.instance.providers.isEnabled('demo-tracker-ext::tracker-main'), isFalse);

      // 点击行跳转到对应提供方小程序
      await tester.tap(find.text('演示追更提供方'));
      await tester.pump();
      expect(openedApps, contains('demo-tracker-ext'));
    });

    test('纯白盒快速安装：未配仓库不兜底任何 URL；已配仓库精准匹配安装并导入即生效', () async {
      const req = CapabilityRequirement(
        role: 'tracker-provider',
        title: '剧集追更服务',
        suggestedAppId: 'demo-tracker-ext',
        keywords: ['tracker', '追更'],
      );

      // 1) 未配置外部规则仓库时明确拒绝（无内置硬编码地址）
      final noRepoRes = await DslCapabilityInstallHelper.tryInstallFromConfiguredRepo(req);
      expect(noRepoRes.ok, isFalse);
      expect(noRepoRes.repoConfigured, isFalse);

      // 2) 配置模拟规则仓库后，自动按 suggestedAppId 匹配并安装入库 + 同步 ContributionRegistry
      final dio = Dio(BaseOptions(responseType: ResponseType.plain));
      dio.httpClientAdapter = _RepoMockAdapter({
        'rules-index.json': jsonEncode({
          'name': 'MockHub',
          'rules': [
            {
              'id': 'tool:demo-tracker-ext',
              'name': '演示追更组件',
              'category': 'tool',
              'description': '提供追更能力',
              'ruleUrl': 'https://repo.example.test/rules/demo-tracker-ext.json',
            },
          ],
        }),
        'demo-tracker-ext.json': jsonEncode(_sampleTrackerPkgJson()),
      });
      MarketService.instance.setDioForTesting(dio);
      await RuleRepoAutoRegistrar.registerOrActivate(
        url: 'https://repo.example.test/rules-index.json',
        name: 'MockHub',
      );

      final okRes = await DslCapabilityInstallHelper.tryInstallFromConfiguredRepo(req);
      expect(okRes.ok, isTrue);
      expect(
        ContributionRegistry.instance.providers.listByRole('tracker-provider').any((p) => p.providerId == 'demo-tracker-ext'),
        isTrue,
      );

      // 3) 支持直接通过文本/JSON 快速导入新组件并即时注册能力
      final directJson = jsonEncode({
        ..._sampleTrackerPkgJson(),
        'app': {'id': 'quick-json-meta', 'name': '快速刮削包', 'version': 1, 'entryPage': 'home'},
        'contributes': {
          'providers': [
            {'id': 'meta-p', 'role': 'metadata-provider', 'pipeline': 'loadTracking', 'description': '快速刮削提供方'},
          ],
        },
      });
      final impRes = await DslCapabilityInstallHelper.importFromText(directJson);
      expect(impRes.ok, isTrue);
      expect(
        ContributionRegistry.instance.providers.listByRole('metadata-provider').any((p) => p.providerId == 'quick-json-meta'),
        isTrue,
      );
    });

    testWidgets('影客独立 pages.capabilities 页面可独立挂载并渲染注册的能力提供方', (tester) async {
      final candidates = [
        p.join('..', 'deepcloud-rules', 'rules', 'tool', 'biecuile-shell-template', 'rule.json'),
        p.join('deepcloud-rules', 'rules', 'tool', 'biecuile-shell-template', 'rule.json'),
      ];
      final raw = jsonDecode(candidates.map(File.new).firstWhere((f) => f.existsSync()).readAsStringSync())
          as Map<String, dynamic>;
      final yingke = DeepAppPackage.fromJson(raw);

      expect(yingke.pages.containsKey('capabilities'), isTrue);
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
      expect(find.text('片源检索与跨源目录'), findsOneWidget);
      expect(find.text('剧集追更服务'), findsOneWidget);
      expect(find.text('TMDB 元数据刮削'), findsOneWidget);
    });
  });
}
