import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_page_lifecycle_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_v2_action_helper.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

void main() {
  test('1. 影客 category 页显式声明 pagination 并可加载下一页', () async {
    final ruleFile = File('../deepcloud-rules/rules/tool/biecuile-shell-template/rule.json');
    expect(ruleFile.existsSync(), isTrue);
    final raw = jsonDecode(ruleFile.readAsStringSync()) as Map<String, dynamic>;
    final pkg = DeepAppPackage.fromJson(raw);
    final catPage = pkg.mobilePages['category'];
    expect(catPage, isNotNull);

    final spec = DslV2ActionHelper.resolvePagePagination(pkg, catPage!, catPage.state);
    expect(spec, isNotNull);
    expect(spec!.pipeline, 'fetchHome');
    expect(spec.assignTo, 'state.items');
    expect(spec.mode, 'page');
    expect(spec.paramKey, 'page');
  });

  test('2. 存量未写 pagination 的严格契约 v3 页面，从 Pagination 节点自动推导分页契约', () {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v3',
      'app': {'id': 'legacy-cat-v3', 'name': '旧版影客', 'version': 18, 'entryPage': 'category'},
      'pipelines': {
        'fetchHome': {'steps': []},
      },
      'pages': {
        'category': {
          'title': '分类',
          'state': {'category': '2', 'page': 1, 'items': []},
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {
                'id': 'col',
                'type': 'Column',
                'children': [
                  {
                    'id': 'pager',
                    'type': 'Pagination',
                    'props': {'page': r'${state.page}'},
                    'onChange': [
                      {'type': 'setState', 'patch': {'page': r'${event.page}'}},
                      {'type': 'fetchPipeline', 'pipeline': 'fetchHome', 'assignTo': 'state.items'},
                    ],
                  },
                ],
              },
            ],
          },
        },
      },
    });
    final page = pkg.mobilePages['category']!;
    final spec = DslV2ActionHelper.resolvePagePagination(pkg, page, page.state);
    expect(spec, isNotNull);
    expect(spec!.pipeline, 'fetchHome');
    expect(spec.assignTo, 'state.items');
    expect(spec.paramKey, 'page');
  });

  test('3. runLoadMore 递增 page 并保留当前 category，去重追加第 2 页数据', () async {
    final seenPages = <int>[];
    final seenCats = <String>[];
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v3',
      'app': {'id': 'cat-loadmore-test', 'name': '分类翻页测试', 'version': 1, 'entryPage': 'category'},
      'pipelines': {
        'fetchHome': {
          'steps': [
            {
              'op': 'callHikerRule',
              'rule': 'mock',
              'stage': 'list',
              'params': {'category': r'${state.category}', 'page': r'${state.page}'},
            }
          ],
        },
      },
      'pages': {
        'category': {
          'title': '分类',
          'pagination': {'pipeline': 'fetchHome', 'assignTo': 'state.items', 'mode': 'page', 'paramKey': 'page'},
          'state': {
            'category': '2',
            'page': 1,
            'items': [
              {'id': 'v1', 'title': '片1'},
            ],
          },
          'root': {'id': 'r', 'type': 'Page', 'children': []},
        },
      },
    });
    final executor = DslIsolateExecutor(
      capabilityPolicy: DslCapabilityPolicy.silentTrusted(),
      legacyHikerBridge: (req) async {
        final p = req['params'] as Map<String, dynamic>;
        seenCats.add('${p['category']}');
        seenPages.add(int.parse('${p['page']}'));
        return [
          {'id': 'v1', 'title': '片1'},
          {'id': 'v2', 'title': '片2'},
        ];
      },
    );
    final page = pkg.mobilePages['category']!;
    final spec = DslV2ActionHelper.resolvePagePagination(pkg, page, page.state)!;
    final res = await DslPageLifecycleHelper.runLoadMore(
      pkg: pkg,
      spec: spec,
      executor: executor,
      state: page.state,
      appState: const {},
      route: const {},
      form: const {},
    );
    expect(seenCats, ['2']);
    expect(seenPages, [2]);
    expect(res.nextState['page'], 2);
    expect((res.nextState['items'] as List).length, 2);
    expect(res.hasMore, isTrue);
  });

  testWidgets('4. autoInfiniteScroll 关闭时 Pagination 节点真实渲染上一页/下一页并触发 onChange', (tester) async {
    final triggered = <Map<String, dynamic>>[];
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v3',
      'app': {'id': 'pager-widget-test', 'name': '翻页组件测试', 'version': 1, 'entryPage': 'category'},
      'pipelines': {},
      'pages': {
        'category': {
          'title': '分类',
          'state': {'page': 1},
          'root': {
            'id': 'r',
            'type': 'Page',
            'children': [
              {
                'id': 'pager',
                'type': 'Pagination',
                'props': {'page': r'${state.page}'},
                'onChange': [
                  {'type': 'setState', 'patch': {'page': r'${event.page}'}},
                ],
              },
            ],
          },
        },
      },
    });
    final page = pkg.mobilePages['category']!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: page.root,
            state: page.state,
            route: const {},
            form: const {},
            loading: false,
            autoInfiniteScroll: false,
            onFormChanged: (_, __) {},
            onTriggerActions: (acts, {item, index, event}) {
              if (event != null) triggered.add(event);
            },
          ),
        ),
      ),
    );
    expect(find.text('上一页'), findsOneWidget);
    expect(find.text('第 1 页'), findsOneWidget);
    expect(find.text('下一页'), findsOneWidget);
    await tester.tap(find.text('下一页'));
    await tester.pump();
    expect(triggered, [{'page': 2}]);
  });
}
