import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_freeform_lists_and_bars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('选择器事件携带直播目标类型和源地址', (tester) async {
    Map<String, dynamic>? selectedEvent;
    const node = DeepNodeDefinition(
      id: 'home_source_picker',
      type: 'SelectPill',
      onChange: [
        {'type': 'setState', 'patch': {'homeContentMode': r'${event.targetView}'}},
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DslSelectPill(
              node: node,
              props: const {
                'label': '切换资源',
                'sheetTitle': '选择影视或直播源',
                'value': '',
                'options': [
                  {
                    'value': 'vod-main',
                    'label': '影视源',
                    'targetView': 'vod',
                    'url': 'https://vod.example/api',
                  },
                  {
                    'value': 'live-main',
                    'label': '综合直播',
                    'targetView': 'live',
                    'url': 'https://live.example/list.m3u',
                  },
                ],
              },
              onTrigger: (actions, {item, index, event}) {
                selectedEvent = event;
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('切换资源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('综合直播'));
    await tester.pumpAndSettle();

    expect(selectedEvent?['value'], 'live-main');
    expect(selectedEvent?['targetView'], 'live');
    expect(selectedEvent?['url'], 'https://live.example/list.m3u');
  });
}
