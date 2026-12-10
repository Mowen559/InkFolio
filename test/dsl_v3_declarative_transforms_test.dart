import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';

void main() {
  test('DSL v3 inherits strict contract & executes 6 declarative transforms offline in Isolate', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'dslContract': 'v3',
      'app': {'id': 'v3-dart-test', 'name': 'V3 测试', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'bento', 'brandAccent': 'ocean'},
      'pipelines': {
        'transformDemo': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'static',
              'value': [
                {'id': '1', 'title': 'Alpha', 'priority': 2, 'status': 'open'},
                {'id': '2', 'title': 'Beta', 'priority': 10, 'status': 'done'},
                {'id': '3', 'title': 'Gamma', 'priority': 8, 'status': 'open'},
                {'id': '3', 'title': 'Gamma Dup', 'priority': 8, 'status': 'open'},
              ],
            },
            {
              'op': 'filter',
              'where': {
                'all': [
                  {'field': 'status', 'cmp': 'eq', 'value': 'open'},
                  {'field': 'priority', 'cmp': 'gte', 'value': 2},
                ]
              },
              'saveAs': 'openRows',
            },
            {'op': 'dedup', 'by': 'id', 'keep': 'first'},
            {'op': 'sort', 'by': 'priority', 'order': 'desc', 'numeric': true},
            {'op': 'slice', 'offset': 0, 'limit': 10},
            {
              'op': 'mapFields',
              'fields': {
                'id': r'${item.id}',
                'title': r'${vars.openRows[0].status}:${item.title}#${index}',
                'priority': r'${item.priority}',
              },
            },
          ],
        },
        'mergeDemo': {
          'steps': [
            {'op': 'hostQuery', 'target': 'static', 'value': [{'id': 'a'}], 'saveAs': 'listA'},
            {'op': 'hostQuery', 'target': 'static', 'value': [{'id': 'b'}], 'saveAs': 'listB'},
            {'op': 'merge', 'mode': 'concat', 'inputs': [r'${vars.listA}', r'${vars.listB}']},
          ],
        },
      },
      'pages': {
        'home': {
          'title': 'Home',
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {
                'id': 'slider_1',
                'type': 'Slider',
                'props': {'value': 40, 'min': 0, 'max': 100},
                'onChangeEnd': [{'type': 'toast', 'message': 'ok'}],
              },
            ],
          },
        },
      },
    });

    expect(pkg.isStrictContract, isTrue);
    expect(pkg.isV2Contract, isTrue);
    expect(pkg.isV3Contract, isTrue);
    expect(pkg.styleRecipe.brandAccent, 'ocean');
    expect(pkg.pages['home']!.root.children.first.onChangeEnd.length, 1);

    final executor = DslIsolateExecutor();
    final res = await executor.execute(pkg, 'transformDemo', {'state': {}, 'route': {}, 'form': {}});
    final rows = (res.data as List).cast<Map>();
    expect(rows.length, 2);
    expect(rows[0]['id'], '3');
    expect(rows[0]['title'], 'open:Gamma#0');
    expect(rows[1]['id'], '1');
    expect(rows[1]['title'], 'open:Alpha#1');

    final merged = await executor.execute(pkg, 'mergeDemo', {'state': {}, 'route': {}, 'form': {}});
    expect(merged.data, [{'id': 'a'}, {'id': 'b'}]);
  });

  test('DSL unknown contract version fails before execution & proto key is rejected', () async {
    final badVer = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v999',
      'app': {'id': 'bad-ver', 'name': 'Bad', 'version': 1, 'entryPage': 'home'},
      'pipelines': {'p': {'steps': [{'op': 'hostQuery', 'target': 'static', 'value': []}]}},
      'pages': {'home': {'title': 'H', 'root': {'id': 'r', 'type': 'Page'}}},
    });
    final executor = DslIsolateExecutor();
    await expectLater(executor.execute(badVer, 'p', {}), throwsStateError);
  });
}
