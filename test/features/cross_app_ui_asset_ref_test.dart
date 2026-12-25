import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/hiker_adapter.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_rule_validator.dart';
import 'package:deepcloud_mobile/core/ui_assets/external_ui_block_resolver.dart';
import 'package:deepcloud_mobile/core/ui_assets/ui_asset_catalog.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

DeepAppPackage _providerApp(String text, {int version = 1}) => DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'app-a', 'name': '提供方A', 'version': version, 'entryPage': 'home'},
      'contributes': {
        'uiAssets': [
          {
            'id': 'notice',
            'kind': 'block',
            'title': '通用提示条',
            'template': {
              'id': 'root_notice',
              'type': 'Text',
              'props': {'text': text},
            },
          },
        ],
      },
      'pages': {
        'home': {'title': '首页', 'root': {'id': 'p', 'type': 'Page'}},
      },
    });

Map<String, dynamic> _consumerJson(Map<String, dynamic> refProps) => {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'app-b', 'name': '消费方B', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': '首页',
          'root': {
            'id': 'page_root',
            'type': 'Column',
            'children': [
              {'id': 'ext_1', 'type': 'BlockRef', 'props': refProps},
            ],
          },
        },
      },
    };

void main() {
  setUp(() => ContributionRegistry.instance.resetAllForTest());
  tearDown(() => ContributionRegistry.instance.resetAllForTest());

  test('空 uiAssets 的海阔规则不会污染 uiAssetPackages 或产生 INVALID_ASSET_MANIFEST 诊断', () {
    final reg = ContributionRegistry.instance;
    HikerAdapter.syncRules(reg, [
      HikerRule(id: 'rule_plain_1', title: '普通规则', url: 'https://example.invalid', findRule: 'js:setResult([])'),
    ]);
    expect(reg.uiAssetPackages, isEmpty);
    final catalog = UiAssetCatalog(packages: reg.uiAssetPackages);
    expect(catalog.diagnostics, isEmpty);
  });

  test('ExternalUiBlockResolver 缓存命中并在升级/禁用/卸载后实时刷新', () async {
    final reg = ContributionRegistry.instance;
    reg.registerDeepApp(_providerApp('初始提示 v1', version: 1));
    final first = ExternalUiBlockResolver.resolve(reg);
    final second = ExternalUiBlockResolver.resolve(reg);
    expect(identical(first, second), isTrue);
    expect(first['provider:app-a:block:notice']?['props']?['text'], '初始提示 v1');

    reg.registerDeepApp(_providerApp('升级提示 v2', version: 2));
    final upgraded = ExternalUiBlockResolver.resolve(reg);
    expect(identical(first, upgraded), isFalse);
    expect(upgraded['provider:app-a:block:notice']?['props']?['text'], '升级提示 v2');

    await reg.setPackageEnabled('app-a', false);
    expect(ExternalUiBlockResolver.resolve(reg), isEmpty);

    await reg.setPackageEnabled('app-a', true);
    expect(ExternalUiBlockResolver.resolve(reg).containsKey('provider:app-a:block:notice'), isTrue);

    reg.unregisterPackage('app-a');
    expect(ExternalUiBlockResolver.resolve(reg), isEmpty);
  });

  testWidgets('DeepPageRenderer 运行期动态展开跨包 BlockRef、支持 props 覆写、热升级与禁用降级', (tester) async {
    final reg = ContributionRegistry.instance;
    reg.registerDeepApp(_providerApp('默认来自 A 的文案', version: 1));

    final consumerDefault = DeepAppPackage.fromJson(_consumerJson({'block': 'provider:app-a:block:notice'}));
    final consumerOverride = DeepAppPackage.fromJson(_consumerJson({
      'block': 'provider:app-a:block:notice',
      'props': {'text': '来自 B 的覆写文案'},
    }));

    Future<void> pumpConsumer(DeepAppPackage pkg) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              key: UniqueKey(),
              pkg: pkg,
              root: pkg.pages['home']!.root,
              state: const {},
              onTriggerActions: (_, {item, index, event}) async {},
            ),
          ),
        ));

    await pumpConsumer(consumerDefault);
    expect(find.text('默认来自 A 的文案'), findsOneWidget);

    await pumpConsumer(consumerOverride);
    expect(find.text('来自 B 的覆写文案'), findsOneWidget);

    reg.registerDeepApp(_providerApp('热升级到 A v2', version: 2));
    await pumpConsumer(consumerDefault);
    expect(find.text('热升级到 A v2'), findsOneWidget);

    await reg.setPackageEnabled('app-a', false);
    await pumpConsumer(consumerDefault);
    expect(find.textContaining('外部组件未就绪: provider:app-a:block:notice'), findsOneWidget);
  });

  test('DeepAppRuleValidator 校验 BlockRef.props.block 格式并标记外部依赖告警', () {
    final missing = DeepAppRuleValidator.validatePackageMap(_consumerJson({}));
    expect(missing.valid, isFalse);

    final invalid = DeepAppRuleValidator.validatePackageMap(_consumerJson({'block': 'provider:bad'}));
    expect(invalid.valid, isFalse);

    final validExt = DeepAppRuleValidator.validatePackageMap(_consumerJson({'block': 'provider:app-a:block:notice'}));
    expect(validExt.valid, isTrue);
    expect(validExt.warnings.any((w) => w.message.contains('provider:app-a:block:notice')), isTrue);
  });
}
