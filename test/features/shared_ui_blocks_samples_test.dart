import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/host_capability_catalog.dart';
import 'package:deepcloud_mobile/core/agent/mcp_rule_dev_resources.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_block_ref_resolver.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_rule_validator.dart';
import 'package:deepcloud_mobile/core/ui_assets/external_ui_block_resolver.dart';
import 'package:deepcloud_mobile/core/ui_assets/ui_asset_catalog.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

Map<String, dynamic> _readExample(String fileName) {
  final file = File('../packages/deep-page-dsl/examples/$fileName');
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  final reg = ContributionRegistry.instance;
  setUp(reg.resetAllForTest);
  tearDown(reg.resetAllForTest);

  test('toolkit-ui-blocks-hub 通过 Flutter 校验且导出 12 个零诊断小组件', () {
    final hubJson = _readExample('toolkit-ui-blocks-hub.dcapp.json');
    final val = DeepAppRuleValidator.validatePackageMap(hubJson);
    expect(val.valid, isTrue, reason: val.errors.map((e) => e.message).join('; '));

    reg.registerDeepApp(DeepAppPackage.fromJson(hubJson));
    final catalog = UiAssetCatalog(packages: reg.uiAssetPackages);
    expect(catalog.diagnostics, isEmpty);
    final resolved = ExternalUiBlockResolver.resolve(reg);
    expect(resolved.length, 12);
    expect(resolved.keys, containsAll([
      'provider:toolkit-ui-blocks-hub:block:status-empty-retry',
      'provider:toolkit-ui-blocks-hub:block:info-kpi-card',
      'provider:toolkit-ui-blocks-hub:block:form-setting-switch-row',
      'provider:toolkit-ui-blocks-hub:block:media-meta-strip',
    ]));
  });

  for (final pair in [
    ('sample-media-portal-v3.dcapp.json', '媒体门户示范'),
    ('sample-workbench-dashboard-v3.dcapp.json', '进行中任务'),
    ('sample-settings-form-v3.dcapp.json', '自动拉取最新小组件'),
  ]) {
    testWidgets('v3 成型样本端到端校验与跨包 BlockRef 渲染: ${pair.$1}', (tester) async {
      final hubPkg = DeepAppPackage.fromJson(_readExample('toolkit-ui-blocks-hub.dcapp.json'));
      reg.registerDeepApp(hubPkg);

      final sampleJson = _readExample(pair.$1);
      final val = DeepAppRuleValidator.validatePackageMap(sampleJson);
      expect(val.valid, isTrue, reason: val.errors.map((e) => e.message).join('; '));
      expect(val.warnings.any((w) => w.message.contains('provider:toolkit-ui-blocks-hub:block:')), isTrue);

      final pkg = DeepAppPackage.fromJson(sampleJson);
      final home = pkg.pages[pkg.entryPage]!;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: home.root,
            state: home.state,
            onTriggerActions: (_, {item, index, event}) async {},
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.textContaining(pair.$2), findsWidgets);
    });
  }

  test('resolveDslBlockRefNode 支持 Slot 替换、children 注入、style 合并与事件透传', () {
    final slotTpl = <String, dynamic>{
      'id': 'wrap',
      'type': 'Column',
      'style': {'padding': 8},
      'children': [
        {'id': 'hdr', 'type': 'Text', 'props': {'text': '头部'}},
        {'id': 'slot_1', 'type': 'Slot'},
        {'id': 'ftr', 'type': 'Text', 'props': {'text': '底部'}},
      ],
    };
    final ref = DeepNodeDefinition.fromJson({
      'id': 'ref_a',
      'type': 'BlockRef',
      'style': {'marginTop': 12},
      'onClick': [{'type': 'toast', 'message': 'ok'}],
      'onRefresh': [{'type': 'fetchPipeline', 'pipeline': 'home'}],
      'props': {'block': 'provider:demo:block:wrap'},
      'children': [{'id': 'body_txt', 'type': 'Text', 'props': {'text': '插槽正文'}}],
    });
    final out = resolveDslBlockRefNode(ref, externalBlocks: {'provider:demo:block:wrap': slotTpl})!;
    expect(out.style['padding'], 8);
    expect(out.style['marginTop'], 12);
    expect(out.onClick.first['type'], 'toast');
    expect(out.onRefresh.first['type'], 'fetchPipeline');
    expect(out.children.map((c) => c.props['text']).toList(), ['头部', '插槽正文', '底部']);

    final secOut = resolveDslBlockRefNode(
      DeepNodeDefinition.fromJson({
        'id': 'sec_ref',
        'type': 'BlockRef',
        'props': {'block': 'provider:demo:block:sec'},
        'children': [{'id': 'inner', 'type': 'Text', 'props': {'text': '子节点'}}],
      }),
      externalBlocks: {'provider:demo:block:sec': {'id': 's', 'type': 'Section', 'props': {'title': '标题'}, 'children': []}},
    )!;
    expect(secOut.children.single.props['text'], '子节点');
  });

  test('DeepAppRuleValidator 拦截 BlockRef 指向不存在的 navigatePage 与 pipeline', () {
    final bad = DeepAppRuleValidator.validatePackageMap({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'demo-check', 'name': '校验示例', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': '首页',
          'root': {
            'id': 'r',
            'type': 'BlockRef',
            'props': {'block': 'poster-grid', 'navigatePage': 'missingPage', 'pipeline': 'missingPipe'},
          },
        },
      },
    });
    expect(bad.valid, isFalse);
    expect(bad.errors.any((e) => e.field.endsWith('.props.navigatePage')), isTrue);
    expect(bad.errors.any((e) => e.field.endsWith('.props.pipeline')), isTrue);
  });

  test('MCP external_ui_blocks 能力查询、schema 枚举与手册资源同步一致', () {
    final hubPkg = DeepAppPackage.fromJson(_readExample('toolkit-ui-blocks-hub.dcapp.json'));
    reg.registerDeepApp(hubPkg);

    final listTool = AgentToolCatalog.findByName('list_host_capabilities')!;
    final catEnum = listTool.inputSchema['properties']['category']['enum'] as List;
    expect(catEnum, contains('external_ui_blocks'));

    final queried = HostCapabilityCatalog.query(category: 'external_ui_blocks', registry: reg);
    final extList = (queried['externalUiBlocks'] as List).cast<Map<String, dynamic>>();
    expect(extList.length, 12);
    expect(extList.first['refSnippet'], contains('BlockRef'));
    expect(extList.first['id'], startsWith('provider:toolkit-ui-blocks-hub:block:'));

    final uiKitMd = HostCapabilityCatalog.buildMarkdownForUiKit(registry: reg);
    expect(uiKitMd, contains('external_ui_blocks'));
    expect(uiKitMd, contains('provider:toolkit-ui-blocks-hub:block:status-empty-retry'));

    final capMd = HostCapabilityCatalog.buildMarkdownForHostCapabilities(registry: reg);
    expect(capMd, contains('已安装跨规则动态 UI 小组件 (12)'));

    final quickstartMd = McpRuleDevResources.readMarkdown('deepcloud://docs/deep-app-dsl-quickstart')!;
    expect(quickstartMd, contains('external_ui_blocks'));
    expect(quickstartMd, contains('Slot'));
  });
}
