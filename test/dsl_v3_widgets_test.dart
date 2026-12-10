import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

void main() {
  testWidgets('DSL v3 renders TopTabs, If/Match/Repeat, 4 primitives, Switch coexistence, and custom slot + emitEvent', (tester) async {
    final triggered = <Map<String, dynamic>>[];
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'dslContract': 'v3',
      'app': {'id': 'v3-ui-test', 'name': 'V3 UI', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'bento', 'brandAccent': 'emerald'},
      'components': {
        'MiniCard': {
          'propsSchema': {'required': ['title'], 'defaults': {'pct': 50}},
          'events': ['onInspect'],
          'root': {
            'id': 'mc_box',
            'type': 'Box',
            'style': {'surface': 'card', 'radius': 'md', 'padding': 'sm'},
            'children': [
              {'id': 'mc_txt', 'type': 'Text', 'props': {'text': r'${props.title}'}},
              {'id': 'mc_prog', 'type': 'Progress', 'props': {'value': r'${props.pct}', 'max': 100, 'label': '完成度'}},
              {'id': 'mc_slot', 'type': 'Text', 'props': {'text': r'${slot.default}'}},
              {'id': 'mc_btn', 'type': 'ActionButton', 'props': {'label': '触发'}, 'onClick': [{'type': 'emitEvent', 'event': 'onInspect'}]},
            ],
          },
        },
      },
      'pages': {
        'home': {
          'title': '工作台',
          'state': {
            'tab': 'main',
            'tags': ['core'],
            'range': 40,
            'items': [
              {'id': '1', 'name': '任务一', 'pct': 80},
            ],
          },
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {
                'id': 'tabs',
                'type': 'TopTabs',
                'props': {'activeValue': r'${state.tab}', 'items': [{'key': 'main', 'label': '主看板'}]},
                'children': [
                  {
                    'id': 'pane_main',
                    'type': 'Column',
                    'props': {'viewKey': 'main'},
                    'children': [
                      {
                        'id': 'chips',
                        'type': 'ChipGroup',
                        'props': {'multiple': true, 'value': r'${state.tags}', 'options': [{'label': '核心', 'value': 'core'}, {'label': '接口', 'value': 'api'}]},
                        'onChange': [{'type': 'setState', 'patch': {'tags': r'${event.value}'}}],
                      },
                      {
                        'id': 'if_items',
                        'type': 'If',
                        'props': {'condition': {'notEmpty': r'${state.items}'}},
                        'thenChild': {
                          'id': 'rep',
                          'type': 'Repeat',
                          'bind': r'${state.items}',
                          'itemTemplate': {
                            'id': 'card_1',
                            'type': 'custom:MiniCard',
                            'props': {'title': r'${item.name}', 'pct': r'${item.pct}'},
                            'events': {'onInspect': [{'type': 'toast', 'message': r'inspected:${item.id}'}]},
                            'children': [{'id': 'slot_t', 'type': 'Text', 'props': {'text': r'Slot:${item.id}'}}],
                          },
                        },
                      },
                      {
                        'id': 'kv',
                        'type': 'KeyValue',
                        'props': {'items': [{'label': '版本', 'value': 'v3'}]},
                      },
                      {
                        'id': 'match_tab',
                        'type': 'Match',
                        'props': {'value': r'${state.tab}'},
                        'cases': {'main': {'id': 'm_main', 'type': 'Text', 'props': {'text': 'Match命中'}}},
                      },
                      {
                        'id': 'slider_1',
                        'type': 'Slider',
                        'props': {'label': '阈值调节', 'value': r'${state.range}', 'min': 0, 'max': 100},
                        'onChangeEnd': [{'type': 'setState', 'patch': {'range': r'${event.value}'}}],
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
            state: pkg.pages['home']!.state,
            onTriggerActions: (acts, {item, index, event}) {
              triggered.add({'acts': acts, 'item': item, 'event': event});
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('主看板'), findsOneWidget);
    expect(find.text('任务一'), findsOneWidget);
    expect(find.text('80%'), findsOneWidget);
    expect(find.text('Slot:1'), findsOneWidget);
    expect(find.text('Match命中'), findsOneWidget);
    expect(find.text('阈值调节'), findsOneWidget);
    expect(find.text('v3'), findsOneWidget);

    await tester.tap(find.text('接口'));
    await tester.pump();
    expect(triggered.last['event']['value'], ['core', 'api']);

    await tester.tap(find.text('触发'));
    await tester.pump();
    expect(triggered.last['acts'][0]['type'], 'toast');
    expect(triggered.last['item']['id'], '1');
  });

  testWidgets('Repeat truncates cleanly over 500 items with banner instead of crashing', (tester) async {
    final huge = List.generate(505, (i) => {'id': '$i', 'title': 'Row $i'});
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v3',
      'app': {'id': 'v3-trunc', 'name': 'Trunc', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': 'H',
          'state': {'items': huge},
          'root': {
            'id': 'r',
            'type': 'Page',
            'children': [
              {
                'id': 'rep',
                'type': 'Repeat',
                'bind': r'${state.items}',
                'itemTemplate': {'id': 't', 'type': 'Text', 'props': {'text': r'${item.title}'}},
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
            state: pkg.pages['home']!.state,
            onTriggerActions: (_, {item, index, event}) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('已安全截断剩余 5 项'), findsOneWidget);
  });
}
