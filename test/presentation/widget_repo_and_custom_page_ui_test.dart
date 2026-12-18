import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_freeform_lists_and_bars.dart';
import 'package:deepcloud_mobile/presentation/toolkits/custom_page_editor_page.dart';
import 'package:deepcloud_mobile/presentation/toolkits/widget_repo_hub_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('WidgetRepoHubPage 展示全端通用组件、仓库导入、自定义页面与 TMDB 能力入口', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WidgetRepoHubPage()));
    await tester.pumpAndSettle();

    expect(find.text('组件'), findsOneWidget);
    expect(find.text('全端通用组件'), findsOneWidget);
    expect(find.text('从地址导入'), findsOneWidget);
    expect(find.text('从本地文件导入'), findsOneWidget);
    expect(find.text('新建页面'), findsOneWidget);
    expect(find.text('自定义页面'), findsOneWidget);
  });

  testWidgets('DslSelectPill 按 group 分组渲染「自定义组件」弹窗菜单并触发切换事件', (tester) async {
    Map<String, dynamic>? capturedEvent;
    const node = DeepNodeDefinition(
      id: 'pill_source',
      type: 'SelectPill',
      props: {'icon': 'code', 'label': '数据源', 'value': ''},
      onChange: [
        {'type': 'setState', 'patch': {'activeSourceId': r'${event.value}'}},
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DslSelectPill(
              node: node,
              props: const {
                'icon': 'code',
                'label': '数据源',
                'value': '',
                'options': [
                  {'id': 'custom_page:p1', 'value': 'custom_page:p1', 'label': '我的轮播页', 'group': '自定义组件'},
                  {'id': 'emby_1', 'value': 'emby_1', 'label': '家庭 Emby', 'group': '媒体服务器'},
                ],
              },
              onTrigger: (actions, {item, index, event}) {
                capturedEvent = event;
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('数据源'));
    await tester.pumpAndSettle();

    expect(find.text('自定义组件'), findsOneWidget);
    expect(find.text('媒体服务器'), findsOneWidget);
    expect(find.text('我的轮播页'), findsOneWidget);

    await tester.tap(find.text('我的轮播页'));
    await tester.pumpAndSettle();

    expect(capturedEvent?['value'], 'custom_page:p1');
    expect(capturedEvent?['label'], '我的轮播页');
  });

  testWidgets('CustomPageEditorPage 在 360x812 手机窄屏打开「添加组件区块」弹窗下拉框零溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: CustomPageEditorPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('添加区块'));
    await tester.pumpAndSettle();

    expect(find.text('添加组件区块'), findsOneWidget);
    expect(find.text('TMDB 刮削工具包模块'), findsOneWidget);
    expect(find.text('TMDB 今日流行总榜'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Flutter DSL 完整渲染 Form/Input/Select/Switch/RichText 与多控件 openModal', (tester) async {
    final formState = <String, dynamic>{};
    var submitted = false;
    final formNode = DeepNodeDefinition.fromJson({
      'id': 'demo_form',
      'type': 'Form',
      'props': {
        'title': '规则与接口参数配置',
        'subtitle': '支持文本、下拉与开关',
        'submitLabel': '提交参数配置',
      },
      'onSubmit': [
        {'type': 'toast', 'message': 'ok'},
      ],
      'children': [
        {
          'id': 'f_title',
          'type': 'Input',
          'props': {'field': 'title', 'label': '规则名称', 'placeholder': '输入名称'},
        },
        {
          'id': 'f_mode',
          'type': 'Select',
          'props': {
            'field': 'mode',
            'label': '解析引擎模式',
            'defaultValue': 'json',
            'options': [
              {'label': 'JSON API 直连解析', 'value': 'json'},
              {'label': 'HTML CSS 选择器', 'value': 'html'},
            ],
          },
        },
        {
          'id': 'f_cache',
          'type': 'Switch',
          'props': {'field': 'enabled', 'label': '开启智能本地缓存', 'defaultValue': false},
        },
        {
          'id': 'f_rich',
          'type': 'RichText',
          'props': {'title': 'BlockRef 片段', 'text': '{"type":"BlockRef"}'},
        },
      ],
    });
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'test-form', 'name': '表单测试', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': '表单测试',
          'root': formNode.toJson(),
        },
      },
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: formNode,
            state: const {},
            appState: const {},
            route: const {},
            form: formState,
            loading: false,
            onFormChanged: (k, v) => formState[k] = v,
            onTriggerActions: (acts, {item, index, event}) {
              if (acts.isNotEmpty) submitted = true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('规则与接口参数配置'), findsOneWidget);
    expect(find.text('规则名称'), findsOneWidget);
    expect(find.text('解析引擎模式'), findsOneWidget);
    expect(find.text('JSON API 直连解析'), findsOneWidget);
    expect(find.text('开启智能本地缓存'), findsOneWidget);
    expect(find.text('BlockRef 片段'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(formState['enabled'], isTrue);

    await tester.tap(find.text('提交参数配置'));
    await tester.pumpAndSettle();
    expect(submitted, isTrue);

    // 验证 DslHostBridge.showDslModal 支持 select 与 switch 字段
    Map<String, dynamic>? modalResult;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                modalResult = await DslHostBridge.showDslModal(ctx, {
                  'title': '弹窗表单示例',
                  'submitLabel': '保存配置',
                  'fields': [
                    {'field': 'key', 'label': '规则名称', 'defaultValue': 'demo'},
                    {
                      'field': 'protocol',
                      'type': 'select',
                      'label': '传输协议',
                      'defaultValue': 'https',
                      'options': [
                        {'label': 'HTTPS TLS 1.3', 'value': 'https'},
                        {'label': 'HTTP/2 多路复用', 'value': 'h2'},
                      ],
                    },
                    {'field': 'autoRetry', 'type': 'switch', 'label': '失败自动重试', 'defaultValue': true},
                  ],
                });
              },
              child: const Text('打开弹窗'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开弹窗'));
    await tester.pumpAndSettle();
    expect(find.text('传输协议'), findsOneWidget);
    expect(find.text('失败自动重试'), findsOneWidget);
    await tester.tap(find.text('保存配置'));
    await tester.pumpAndSettle();
    expect(modalResult, {'key': 'demo', 'protocol': 'https', 'autoRetry': true});
  });
}
