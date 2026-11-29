import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_freeform_lists_and_bars.dart';
import 'package:deepcloud_mobile/presentation/toolkits/widget_repo_hub_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('WidgetRepoHubPage 展示全端组件引擎、仓库导入、自定义页面与 TMDB 能力入口', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WidgetRepoHubPage()));
    await tester.pumpAndSettle();

    expect(find.text('组件'), findsOneWidget);
    expect(find.text('全端组件引擎已就绪（桌面与移动端通用）'), findsOneWidget);
    expect(find.text('从地址导入'), findsOneWidget);
    expect(find.text('从本地文件导入'), findsOneWidget);
    expect(find.text('新建页面'), findsOneWidget);
    expect(find.text('TMDB 刮削凭据与代理设置'), findsOneWidget);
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
}
