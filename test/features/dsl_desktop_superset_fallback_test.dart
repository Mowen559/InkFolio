import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

void main() {
  testWidgets('Flutter DeepPageRenderer 响应式降级渲染 BentoBoard / ProDataTable / ChartCard', (tester) async {
    final pkg = DeepAppPackage.fromJson({
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'kind': 'DeepApp',
      'app': {'id': 'parity-demo', 'name': '双端对齐演示', 'version': 1},
      'entryPage': 'home',
      'pages': {
        'home': {
          'title': '首页',
          'state': {
            'rows': [
              {'name': '节点A', 'latency': '18ms'},
            ],
            'stats': [
              {'label': '命中率', 'value': 92},
            ],
          },
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {
                'id': 'bento',
                'type': 'BentoBoard',
                'props': {'columns': 2},
                'children': [
                  {
                    'id': 'tbl',
                    'type': 'ProDataTable',
                    'bind': '\${state.rows}',
                  },
                  {
                    'id': 'chart',
                    'type': 'ChartCard',
                    'props': {'title': '实时指标'},
                    'bind': '\${state.stats}',
                  },
                ],
              },
            ],
          },
        },
      },
    });

    final page = pkg.pages['home']!;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DeepPageRenderer(
          pkg: pkg,
          root: page.root,
          state: page.state,
          onTriggerActions: (actions, {event, item, index}) async {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('节点A'), findsOneWidget);
    expect(find.text('实时指标'), findsOneWidget);
    expect(find.text('命中率'), findsOneWidget);
  });
}
