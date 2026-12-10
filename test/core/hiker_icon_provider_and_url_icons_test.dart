import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_provider_invoker.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_role_dispatcher.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/hiker_adapter.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_capability_install_helper.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

const String _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    ContributionRegistry.instance.resetAllForTest();
    DslHikerProviderInvoker.debugExecuteOverride = null;
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    DslHikerProviderInvoker.debugExecuteOverride = null;
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  test('HikerAdapter 上行投影应用图标库并在 syncContributions 后通过 callRole 清洗输出纯图标数据', () async {
    final iconRule = HikerRule(
      id: 'rule_iconlib_test',
      title: '应用图标库',
      author: '灵梦',
      url: 'hiker://empty',
      type: 'tool',
      findRule: 'js:\$.require("iconlib").home()',
      searchUrl: 'hiker://empty##fypage##**',
      searchFind: 'js:\$.require("iconlib").search()',
      pages: jsonEncode([
        {'path': 'iconlib', 'name': '图标引擎', 'col_type': 'text_1', 'rule': 'js:\$.exports={};'},
      ]),
    );
    await AppDatabase.instance.insertOrUpdateRule(iconRule);

    expect(HikerAdapter.isIconProviderRule(iconRule), isTrue);

    String? capturedCode;
    String? capturedKeyword;
    DslHikerProviderInvoker.debugExecuteOverride = ({
      required rule,
      required currentUrl,
      required page,
      required keyword,
      required codeToExecute,
      required myType,
    }) async {
      capturedCode = codeToExecute;
      capturedKeyword = keyword;
      return [
        RuleItem(title: '搜索框', url: 'hiker://empty', colType: ArticleColType.input),
        RuleItem(title: '小米', url: 'hiker://empty', colType: ArticleColType.flexButton),
        RuleItem(title: '提示文字', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(
          title: '微信',
          desc: '小米 · com.tencent.mm',
          img: 'https://img.example.org/wechat.png',
          url: r'$(["复制地址"],1).select()',
        ),
        RuleItem(
          title: '无图条',
          desc: '无效',
          img: '',
          url: 'hiker://empty',
        ),
      ];
    };

    await DslAppRepository.syncContributions();

    final iconProviders = ContributionRegistry.instance.providers.listByRole('icon-provider', onlyEnabled: true);
    expect(iconProviders.map((e) => e.providerId), contains('hiker:rule_iconlib_test'));
    expect(ContributionRegistry.instance.providers.listByRole('searchable-source'), isEmpty);

    final out = await DslRoleDispatcher.executeCallRole(
      {
        'op': 'callRole',
        'role': 'icon-provider',
        'pipeline': 'searchIcons',
        'params': {'keyword': '微信', 'source': 'mi'},
      },
      DslIsolateExecutor(),
    );

    expect(capturedKeyword, '微信');
    expect(capturedCode, contains('putMyVar("src","mi")'));
    expect(out, isA<List>());
    final list = out as List;
    expect(list.length, 1);
    final item = list.first as Map<String, dynamic>;
    expect(item['title'], '微信');
    expect(item['source'], '小米');
    expect(item['pkg'], 'com.tencent.mm');
    expect(item['cover'], 'https://img.example.org/wechat.png');
    expect(item['iconUrl'], 'https://img.example.org/wechat.png');
    expect(item['url'], 'https://img.example.org/wechat.png');
  });

  test('CapabilityProviders 识别已安装的 hiker: icon-provider 角色依赖', () async {
    await AppDatabase.instance.insertOrUpdateRule(HikerRule(
      id: 'rule_iconlib_cap',
      title: '应用图标库',
      url: 'hiker://empty',
      type: 'tool',
      findRule: 'js:\$.require("iconlib").home()',
    ));
    await DslAppRepository.syncContributions();

    final consumer = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {
        'id': 'dsl-consumer-demo',
        'name': '消费端小程序',
        'version': 1,
        'entryPage': 'home',
      },
      'pages': {'home': {'title': '首页', 'root': {'id': 'r', 'type': 'Page'}}},
    });

    final snapshot = DslCapabilityInstallHelper.buildSnapshot(
      hostPkg: consumer,
      hostAppId: consumer.id,
      requirements: const [CapabilityRequirement(role: 'icon-provider', title: '应用图标库')],
    );
    expect(snapshot.dependencies.length, 1);
    expect(snapshot.dependencies.first.installed, isTrue);
    expect(snapshot.dependencies.first.resolvedAppId, 'hiker:rule_iconlib_cap');
  });

  testWidgets('SidebarShell、ListRow 与 ActionButton 原生兼容图片 URL 与 data:image 图标', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const dataUri = 'data:image/png;base64,$_tinyPngBase64';
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'icon-url-ui-demo', 'name': '图标混排演示', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'light'},
      'pages': {
        'home': {
          'title': '首页',
          'root': {
            'id': 'sh',
            'type': 'SidebarShell',
            'props': {
              'brandTitle': '测试',
              'activeValue': 'home',
              'sections': [
                {
                  'items': [
                    {'label': '首页', 'value': 'home', 'icon': 'tune'},
                    {'label': '网络图', 'value': 'web', 'icon': dataUri},
                  ],
                },
              ],
            },
            'children': [
              {
                'id': 'col',
                'type': 'Column',
                'children': [
                  {
                    'id': 'btn1',
                    'type': 'ActionButton',
                    'props': {'label': '图片按钮', 'icon': dataUri},
                  },
                  {
                    'id': 'lg',
                    'type': 'ListGroup',
                    'children': [
                      {
                        'id': 'row1',
                        'type': 'ListRow',
                        'props': {'title': '图片行', 'icon': dataUri, 'trailing': '已选'},
                      },
                    ],
                  },
                ],
              },
            ],
          },
        },
      },
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: pkg.pages['home']!.root,
            state: const {},
            onTriggerActions: (_, {item, index, event}) {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
    expect(find.byType(HikerImage), findsNWidgets(3));
  });
}
