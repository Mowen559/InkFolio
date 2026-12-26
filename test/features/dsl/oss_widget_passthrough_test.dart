import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/host_capability_catalog.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_rule_validator.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/kit/oss_widgets_registry.g.dart';

void main() {
  group('OSS widget codegen pass-through', () {
    test('validator accepts registered oss widgets and rejects unknown ones', () {
      Map<String, dynamic> makeRule(String nodeType) => {
            'kind': 'DeepApp',
            'schemaVersion': '1.0',
            'app': {
              'id': 'demo.oss.test',
              'name': 'OSS 测试',
              'version': 1,
              'entryPage': 'home',
            },
            'pages': {
              'home': {
                'title': '首页',
                'root': {
                  'id': 'root',
                  'type': 'Page',
                  'children': [
                    {'id': 'w1', 'type': nodeType, 'props': {'label': 'Hi'}},
                  ],
                },
              },
            },
          };

      final ok = DeepAppRuleValidator.validatePackageMap(makeRule('oss:shadcn:ShadButton'));
      expect(ok.errors, isEmpty, reason: ok.errors.map((e) => '${e.field}: ${e.message}').join('; '));

      final bad = DeepAppRuleValidator.validatePackageMap(makeRule('oss:unknown:Foo'));
      expect(bad.errors.any((e) => e.message.contains('oss:unknown:Foo')), isTrue);
    });

    test('HostCapabilityCatalog exposes oss_widgets and library metadata', () {
      final res = HostCapabilityCatalog.query(category: 'oss_widgets', query: 'Button');
      final widgets = res['ossWidgets'] as List;
      final libs = res['ossLibraries'] as List;
      expect(libs.length, 4);
      expect(libs.any((l) => (l as Map)['id'] == 'cupertino' && '${l['note']}'.contains('macos_ui')), isTrue);
      expect(widgets.isNotEmpty, isTrue);
      expect(widgets.every((w) => '${(w as Map)['type']}'.startsWith('oss:')), isTrue);
      expect(DslOssWidgetRegistry.isRegistered('oss:shadcn:ShadButton'), isTrue);
      expect(DslOssWidgetRegistry.isRegistered('oss:forui:FCard'), isTrue);
      expect(DslOssWidgetRegistry.isRegistered('oss:fluent:InfoBar'), isTrue);
      expect(DslOssWidgetRegistry.isRegistered('oss:cupertino:CupertinoSwitch'), isTrue);
    });

    testWidgets('DeepPageRenderer renders all 4 OSS library scopes and fires onClick', (tester) async {
      final triggered = <List<Map<String, dynamic>>>[];
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'demo.oss.render', 'name': 'OSS 渲染', 'version': '1.0.0'},
        'pages': {
          'home': {
            'title': '首页',
            'root': {
              'id': 'root',
              'type': 'Page',
              'children': [
                {
                  'id': 'btn_shad',
                  'type': 'oss:shadcn:ShadButton',
                  'props': {'label': 'Shad 点我', 'variant': 'secondary'},
                  'onClick': [{'type': 'toast', 'message': 'ok'}],
                },
                {
                  'id': 'card_forui',
                  'type': 'oss:forui:FCard',
                  'props': {'title': 'Forui 卡片', 'subtitle': '原厂主题域'},
                },
                {
                  'id': 'info_fluent',
                  'type': 'oss:fluent:InfoBar',
                  'props': {'title': 'Fluent 提示', 'content': 'Win11 风'},
                },
                {
                  'id': 'sw_cup',
                  'type': 'oss:cupertino:CupertinoSwitch',
                  'props': {'value': true},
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
              onTriggerActions: (acts, {item, index, event}) => triggered.add(acts),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Shad 点我'), findsOneWidget);
      expect(find.text('Forui 卡片'), findsOneWidget);
      expect(find.text('Fluent 提示'), findsOneWidget);

      await tester.tap(find.text('Shad 点我'));
      await tester.pump();
      expect(triggered.length, 1);
      expect(triggered.first.first['type'], 'toast');
    });
  });
}
