import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_page_lifecycle_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_v2_action_helper.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

void main() {
  test('v2 setAppState, parallel, errorTo/onError, navigate mode/onReturn & navigateBack', () async {
    DslIsolateExecutor.evictAllForTest();
    var networkHits = 0;
    final exec = DslIsolateExecutor();
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'dslContract': 'v2',
      'app': {'id': 'v2-contract-test', 'name': 'V2测试', 'version': 2, 'entryPage': 'home'},
      'appState': {'token': 'init'},
      'functions': {
        'makeAlpha': {'code': 'return {items: ["A1"]};'},
        'makeBeta': {'code': 'return {items: ["B1"]};'},
        'failPipe': {'code': 'throw new Error("boom-net");'},
      },
      'pipelines': {
        'loadAlpha': {
          'cachePolicy': 'memory',
          'cacheTtlMs': 60000,
          'steps': [
            {'op': 'http', 'url': 'https://v2.example.invalid/alpha'}
          ],
        },
        'loadUncached': {
          'cachePolicy': 'network-only',
          'steps': [
            {'op': 'http', 'url': 'https://v2.example.invalid/uncached'}
          ],
        },
        'brokenPipe': {
          'steps': [
            {'op': 'callFunction', 'fn': 'failPipe'}
          ],
        },
      },
      'pages': {
        'home': {'title': '首页', 'root': {'id': 'h_root', 'type': 'Page'}},
        'detail': {
          'title': '详情',
          'paramsSchema': {'required': ['id']},
          'root': {'id': 'd_root', 'type': 'Page'},
        },
      },
    });

    expect(pkg.isV2Contract, isTrue);
    expect(pkg.appState['token'], 'init');
    expect(pkg.pages['detail']!.paramsSchema['required'], ['id']);

    Future<({int status, String body, String finalUrl})> fakeHttp(Map<String, dynamic> req) async {
      networkHits++;
      return (status: 200, body: '{"hit":$networkHits}', finalUrl: '${req['url']}');
    }

    await exec.execute(pkg, 'loadAlpha', {'state': const {}, 'route': const {}, 'form': const {}}, customHttpAdapter: fakeHttp);
    await exec.execute(pkg, 'loadAlpha', {'state': const {}, 'route': const {}, 'form': const {}}, customHttpAdapter: fakeHttp);
    expect(networkHits, 1, reason: 'cachePolicy=memory hits cache on repeat');

    await exec.execute(pkg, 'loadUncached', {'state': const {}, 'route': const {}, 'form': const {}}, customHttpAdapter: fakeHttp);
    await exec.execute(pkg, 'loadUncached', {'state': const {}, 'route': const {}, 'form': const {}}, customHttpAdapter: fakeHttp);
    expect(networkHits, 3, reason: 'cachePolicy=network-only always skips cache');

    final actionExec = DslActionExecutor(
      pipelineExecutor: DslIsolateExecutor(
        customFunctionRunner: (fn, code, params, input) {
          if (fn == 'failPipe') throw StateError('boom-net');
          return null;
        },
      ),
    );

    var state = <String, dynamic>{'err': null, 'parA': '', 'parB': '', 'recovered': false};
    var appState = Map<String, dynamic>.from(pkg.appState);
    final navEvents = <String>[];
    final backEvents = <String>[];

    await actionExec.executeActions(
      actions: [
        {'type': 'setAppState', 'patch': {'token': 'updated'}},
        {
          'type': 'parallel',
          'actions': [
            {'type': 'setState', 'patch': {'parA': 'okA'}},
            {'type': 'setState', 'patch': {'parB': 'okB'}},
          ],
        },
        {
          'type': 'fetchPipeline',
          'pipeline': 'brokenPipe',
          'errorTo': 'state.err',
          'onError': [
            {'type': 'setState', 'patch': {'recovered': true}}
          ],
        },
        {
          'type': 'navigate',
          'page': 'detail',
          'mode': 'replace',
          'params': {'id': '99'},
          'onReturn': [
            {'type': 'setState', 'patch': {'backData': r'${event.selected}'}}
          ],
        },
        {
          'type': 'navigateBack',
          'delta': 1,
          'result': {'selected': 'ok'},
        },
      ],
      pkg: pkg,
      state: state,
      appState: appState,
      route: const {},
      form: const {},
      onStateUpdated: (next) => state = next,
      onAppStateUpdated: (next) => appState = next,
      onNavigate: (page, params) => navEvents.add('basic:$page'),
      onNavigateEx: (page, params, mode, onReturn) => navEvents.add('$mode:$page:${params['id']}:${onReturn?.length ?? 0}'),
      onNavigateBack: (delta, result) => backEvents.add('$delta:${result?['selected']}'),
    );

    expect(appState['token'], 'updated');
    expect(state['parA'], 'okA');
    expect(state['parB'], 'okB');
    expect((state['err'] as Map)['message'], contains('boom-net'));
    expect(state['recovered'], isTrue);
    expect(navEvents, ['replace:detail:99:1']);
    expect(backEvents, ['1:ok']);
  });

  test('v2 DslPageLifecycleHelper handles explicit cursor pagination & dedup', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v2',
      'app': {'id': 'pag-v2', 'name': '分页', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'feed': {
          'steps': [
            {'op': 'http', 'url': 'https://pag.example.invalid/feed?c=${r'${params.cursor}'}'}
          ],
        },
      },
      'pages': {
        'home': {
          'title': '首页',
          'state': {'items': [{'id': '1', 'title': 'A'}], 'cursor': 'c1'},
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {
                'id': 'dl',
                'type': 'DataList',
                'bind': r'${state.items}',
                'pagination': {
                  'mode': 'cursor',
                  'pipeline': 'feed',
                  'assignTo': 'state.items',
                  'paramKey': 'cursor',
                  'cursorPath': 'nextCursor',
                  'hasMorePath': 'hasMore',
                },
              },
            ],
          },
        },
      },
    });

    final exec = DslIsolateExecutor();
    final spec = DslV2ActionHelper.resolvePagePagination(pkg, pkg.pages['home']!, pkg.pages['home']!.state);
    expect(spec, isNotNull);
    expect(spec!.mode, 'cursor');

    final seeded = await DslPageLifecycleHelper.seedInitialStateWithPrefs(pkg, pkg.pages['home']!.state);
    expect((seeded['items'] as List).length, 1);

    final v2NoPagPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v2',
      'app': {'id': 'pag-none', 'name': '无分页', 'version': 1, 'entryPage': 'home'},
      'pipelines': {'feed': {'steps': []}},
      'pages': {
        'home': {
          'title': '首页',
          'onLoad': [{'type': 'fetchPipeline', 'pipeline': 'feed', 'assignTo': 'state.items'}],
          'root': {'id': 'root', 'type': 'Page'},
        },
      },
    });
    expect(DslV2ActionHelper.resolvePagePagination(v2NoPagPkg, v2NoPagPkg.pages['home']!, const {}), isNull);
    exec.evictPipelineCache('pag-v2', 'feed');
  });

  testWidgets('DataList renders title, subtitle, badge and trailing props', (tester) async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v2',
      'app': {'id': 'dl-render', 'name': 'DataList', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': '列表',
          'state': {
            'rows': [
              {'name': '环境探测', 'detail': 'Android + JVM 双核就绪', 'tag': '已就绪', 'extra': 'v4.0'},
            ],
          },
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {
                'id': 'rows_list',
                'type': 'DataList',
                'bind': r'${state.rows}',
                'props': {
                  'title': r'${item.name}',
                  'subtitle': r'${item.detail}',
                  'badge': r'${item.tag}',
                  'trailing': r'${item.extra}',
                },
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
            route: const {},
            form: const {},
            onTriggerActions: (_, {item, index, event}) {},
          ),
        ),
      ),
    );

    expect(find.text('环境探测'), findsOneWidget);
    expect(find.text('Android + JVM 双核就绪'), findsOneWidget);
    expect(find.text('已就绪'), findsOneWidget);
    expect(find.text('v4.0'), findsOneWidget);
  });

  testWidgets('DataList truncates ultra-long badge and trailing without ListTile or RenderFlex overflow', (tester) async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v2',
      'app': {'id': 'dl-overflow', 'name': 'DataList', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': '列表',
          'state': {
            'rows': List.generate(
              5,
              (i) => {
                'title': '第${i + 1}首歌曲 · 超长曲目标题测试文本',
                'subtitle': '歌手名称 · 副标题信息',
                'badge': '超级无敌长的专辑名称导致原本 ListTile trailing 撑满整行并触发 RenderFlex 右侧溢出的回归用例 $i',
                'trailing': '附加超长状态描述文本_$i',
              },
            ),
          },
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {
                'id': 'rows_list',
                'type': 'DataList',
                'bind': r'${state.rows}',
              },
            ],
          },
        },
      },
    });

    await tester.binding.setSurfaceSize(const Size(300, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: pkg.pages['home']!.root,
            state: pkg.pages['home']!.state,
            route: const {},
            form: const {},
            onTriggerActions: (_, {item, index, event}) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('第1首歌曲'), findsOneWidget);
  });
}
