import 'package:deepcloud_mobile/core/dsl/dsl_action_condition_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_expression_and_extractors.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_extra_actions_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_state_helpers.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_state_ops_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_unified_control_flow.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_unified_expr_engine.dart';
import 'package:deepcloud_mobile/core/kernel/host_slot_context_hub.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    DslIsolateExecutor.evictAllForTest();
    HostSlotContextHub.instance.resetForTest();
  });

  test('统一表达式 AST、平衡扫描与 25+ 管道与 JS 引擎行为 1:1 对齐', () {
    final scope = <String, dynamic>{
      'state': {
        'page': 2,
        'price': 15,
        'title': '  Movie (2026) 4K [m3u8]  ',
        'tags': ['a', 'b', 'a', 'c'],
        'nested': [
          [1, 2],
          [3],
        ],
        'jsonText': '{"k":"v"}',
        'html': "Tom &amp; Jerry&nbsp;&#39;2026&#39;",
        'items': [
          {'id': 1},
          {'id': 2},
        ],
      },
    };

    expect(DslExpressionAndExtractors.evaluate(r"${state.title | regex('(\d{4})', 1)}", scope), '2026');
    expect(DslExpressionAndExtractors.evaluate(r"${state.title | regex('(mp4|m3u8)', 1)}", scope), 'm3u8');
    expect(DslExpressionAndExtractors.evaluate(r'${state.page + 1}', scope), 3);
    expect(DslExpressionAndExtractors.evaluate(r'${(state.price * 2) - 5}', scope), 25);
    expect(
      DslExpressionAndExtractors.evaluate(r"${state.items.length > 0 ? '有 ' + state.items.length + ' 项' : '空'}", scope),
      '有 2 项',
    );
    expect(DslExpressionAndExtractors.evaluate(r"${state.missing ?? 'fallback'}", scope), 'fallback');
    expect(DslExpressionAndExtractors.evaluate(r"${state.title | trim | lower | replace('4k', 'uhd')}", scope), 'movie (2026) uhd [m3u8]');
    expect(DslExpressionAndExtractors.evaluate(r'${state.tags | unique | reverse}', scope), ['c', 'b', 'a']);
    expect(DslExpressionAndExtractors.evaluate(r'${state.nested | flatten | join("-")}', scope), '1-2-3');
    expect(DslExpressionAndExtractors.evaluate(r'${state.jsonText | jsonParse}', scope), {'k': 'v'});
    expect(DslExpressionAndExtractors.evaluate(r'${state.html | htmlDecode}', scope), "Tom & Jerry '2026'");
    expect(DslExpressionAndExtractors.evaluate(r"${'hello世界' | base64Encode | base64Decode}", scope), 'hello世界');
    expect(DslExpressionAndExtractors.evaluate(r'${state.price | mul(3) | add(2) | clamp(0, 40)}', scope), 40);
  });

  test('安全防线：ReDoS 拦截、原型键阻断、统一条件 any/not/gte/in/startsWith', () {
    expect(DslUnifiedExprEngine.compileSafeRegex(r'(a+)+$'), isNull);
    expect(DslUnifiedExprEngine.compileSafeRegex('a' * 300), isNull);
    expect(DslUnifiedExprEngine.compileSafeRegex(r'(\d{4})-(mp4|m3u8)'), isNotNull);

    final next = DslStateHelpers.writeStatePath({'ok': 1}, '__proto__.polluted', 'yes');
    expect(next.containsKey('__proto__'), isFalse);
    expect(DslExpressionAndExtractors.readPath({'a': 1}, 'constructor.prototype'), isNull);

    final cond = {
      'all': [
        {'value': r'${state.score}', 'gte': 8.5},
        {
          'any': [
            {'value': r'${state.kind}', 'in': ['mp4', 'm3u8']},
            {'value': r'${state.url}', 'startsWith': 'https://'},
          ],
        },
        {'not': {'value': r'${state.blocked}', 'eq': 'true'}},
      ],
    };
    expect(DslActionConditionHelper.matches(cond, {'state': {'score': 9.2, 'kind': 'm3u8', 'blocked': 'false'}}), isTrue);
    expect(DslActionConditionHelper.matches(cond, {'state': {'score': 6.0, 'kind': 'm3u8', 'blocked': 'false'}}), isFalse);
  });

  test(r'增强提取器：regexExtract / jsonExtract($..key & objectToEntries) / htmlExtract([] & children)', () {
    const htmlScript = '<script>var __DATA__ = {"ok":true,"list":[1,2]};</script>';
    expect(
      DslUnifiedControlFlow.runRegexExtract(htmlScript, {
        'pattern': r'__DATA__\s*=\s*(\{[\s\S]*?\});',
        'group': 1,
        'parseJson': true,
      }),
      {'ok': true, 'list': [1, 2]},
    );
    expect(
      DslUnifiedControlFlow.runRegexExtract('ep=1:a.m3u8;ep=2:b.m3u8;', {
        'pattern': r'ep=(\d+):([^;]+);',
        'all': true,
        'fields': {'ep': 1, 'url': 2},
      }),
      [
        {'ep': '1', 'url': 'a.m3u8'},
        {'ep': '2', 'url': 'b.m3u8'},
      ],
    );

    final deepJson = {
      'data': {
        'groups': [
          {'items': [{'id': '1', 'title': 'A'}]},
          {'items': [{'id': '2', 'title': 'B'}]},
        ],
      },
    };
    expect(
      DslExpressionAndExtractors.runJsonExtract(deepJson, {
        'root': r'$..items',
        'fields': {'id': 'id', 'title': 'title'},
      }),
      [
        {'id': '1', 'title': 'A'},
        {'id': '2', 'title': 'B'},
      ],
    );
    expect(
      DslExpressionAndExtractors.runJsonExtract(
        {'map': {'lineA': 'https://a.m3u8', 'lineB': 'https://b.m3u8'}},
        {'root': r'$.map', 'objectToEntries': true, 'fields': {'name': 'key', 'url': 'value'}},
      ),
      [
        {'name': 'lineA', 'url': 'https://a.m3u8'},
        {'name': 'lineB', 'url': 'https://b.m3u8'},
      ],
    );

    const html = '''
      <div class="playlist">
        <h3>线路一</h3>
        <span class="tag">高清</span><span class="tag">国语</span>
        <ul><li><a href="/ep/1">第1集</a></li><li><a href="/ep/2">第2集</a></li></ul>
      </div>
    ''';
    expect(
      DslExpressionAndExtractors.runHtmlExtract(
        html,
        {
          'list': '.playlist',
          'fields': {'name': 'h3@text | trim', 'tags': '.tag@text[]'},
          'children': {
            'episodes': {
              'list': 'li a',
              'fields': {'title': '@text | trim', 'url': '@href | resolveUrl'},
            },
          },
        },
        baseUrl: 'https://example.test',
      ),
      [
        {
          'name': '线路一',
          'tags': ['高清', '国语'],
          'episodes': [
            {'title': '第1集', 'url': 'https://example.test/ep/1'},
            {'title': '第2集', 'url': 'https://example.test/ep/2'},
          ],
        },
      ],
    );
  });

  test('统一版本 v1/v2/v3/v4 与管道控制流 branch / tryCatch / forEach', () async {
    var flakyCalls = 0;
    final executor = DslIsolateExecutor(capabilityPolicy: DslCapabilityPolicy.silentTrusted());
    Future<({int status, String body, String finalUrl})> mockHttp(Map<String, dynamic> req) async {
      final url = '${req['url'] ?? ''}';
      if (url.contains('/flaky')) {
        flakyCalls++;
        if (flakyCalls < 2) throw StateError('temp_503');
        return (status: 200, body: '{"recovered":true}', finalUrl: url);
      }
      final id = url.split('/').last;
      return (status: 200, body: '[{"id":"$id","ok":true}]', finalUrl: url);
    }

    for (final ver in [null, 'v1', 'v2', 'v3', 'v4']) {
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        if (ver != null) 'dslContract': ver,
        'app': {'id': 'flow.test', 'name': 'Flow', 'version': 1, 'entryPage': 'home'},
        'pipelines': {
          'branchTest': {
            'steps': [
              {
                'op': 'branch',
                'when': {'value': r'${params.flag}', 'eq': '1'},
                'thenSteps': [
                  {'op': 'regexExtract', 'pattern': r'code=(\d{4})', 'group': 1},
                ],
                'elseSteps': [
                  {'op': 'regexExtract', 'pattern': r'name=([a-z]+)', 'group': 1},
                ],
              },
            ],
          },
          'retryTest': {
            'steps': [
              {
                'op': 'tryCatch',
                'retries': 2,
                'retryDelayMs': 5,
                'trySteps': [
                  {'op': 'http', 'url': 'https://example.test/flaky'},
                  {'op': 'jsonExtract', 'root': r'$', 'single': true, 'fields': {'recovered': 'recovered'}},
                ],
              },
            ],
          },
          'forEachTest': {
            'steps': [
              {
                'op': 'forEach',
                'items': ['10', '20'],
                'concurrency': 2,
                'flatten': true,
                'steps': [
                  {'op': 'http', 'url': r'https://example.test/item/${item}'},
                  {'op': 'jsonExtract', 'root': r'$', 'fields': {'id': 'id', 'ok': 'ok'}},
                ],
              },
            ],
          },
        },
        'pages': {'home': {'title': 'H', 'root': {'id': 'r', 'type': 'Page'}}},
      });

      final b = await executor.execute(pkg, 'branchTest', {'input': 'code=2026&name=alpha', 'params': {'flag': '1'}}, bypassCache: true);
      expect(b.data, '2026');
      if (ver == 'v4') {
        final r = await executor.execute(pkg, 'retryTest', {}, bypassCache: true, customHttpAdapter: mockHttp);
        expect(r.data, {'recovered': true});
        final f = await executor.execute(pkg, 'forEachTest', {}, bypassCache: true, customHttpAdapter: mockHttp);
        expect(f.data, [{'id': '10', 'ok': true}, {'id': '20', 'ok': true}]);
      }
    }

    final badPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v999',
      'app': {'id': 'bad.ver', 'name': 'Bad', 'version': 1, 'entryPage': 'home'},
      'pipelines': {'p': {'steps': [{'op': 'regexExtract', 'pattern': 'a'}]}},
      'pages': {'home': {'title': 'H', 'root': {'id': 'r', 'type': 'Page'}}},
    });
    expect(() => executor.execute(badPkg, 'p', {}, bypassCache: true), throwsA(isA<StateError>()));
  });

  test('setState.ops、page.computed 与 slotInvoke 双向插槽调用及失败兜底', () async {
    final s0 = {'count': 1, 'items': [{'id': '1', 'name': 'A'}], 'tags': ['hd']};
    final s1 = DslStateOpsHelper.applyStateOps(s0, [
      {'op': 'increment', 'path': 'count', 'delta': 3},
      {'op': 'append', 'path': 'items', 'item': {'id': '2', 'name': 'B'}},
      {'op': 'upsertByKey', 'path': 'items', 'keyField': 'id', 'item': {'id': '1', 'name': 'A2'}},
      {'op': 'removeByKey', 'path': 'items', 'keyField': 'id', 'key': '2'},
      {'op': 'toggleInList', 'path': 'tags', 'value': 'hd'},
      {'op': 'toggleInList', 'path': 'tags', 'value': '4k'},
    ]);
    expect(s1['count'], 4);
    expect(s1['items'], [{'id': '1', 'name': 'A2'}]);
    expect(s1['tags'], ['4k']);

    final computed = DslStateOpsHelper.evaluatePageComputed(
      {'total': r'${state.items.length}', 'label': r"${computed.total > 0 ? '共 ' + computed.total + ' 项' : '空'}"},
      {'state': s1},
    );
    expect(computed, {'total': 1, 'label': '共 1 项'});

    HostSlotContextHub.instance.registerInvokeHandler('player.overlay', (method, params) {
      if (method == 'getVolume') return {'volume': 0.9, 'channel': params['channel']};
      throw StateError('unknown_method');
    });

    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v4',
      'app': {'id': 'slot.demo', 'name': 'Slot Demo', 'version': 1, 'entryPage': 'home'},
      'pages': {'home': {'title': 'H', 'root': {'id': 'r', 'type': 'Page'}}},
    });
    final executor = DslIsolateExecutor(capabilityPolicy: DslCapabilityPolicy.silentTrusted());
    var state = <String, dynamic>{};

    state = await DslExtraActionsHelper.dispatch(
      actionType: 'slotInvoke',
      rawAct: {'type': 'slotInvoke', 'slotId': 'player.overlay', 'method': 'getVolume', 'assignTo': 'volInfo'},
      act: {'type': 'slotInvoke', 'slotId': 'player.overlay', 'method': 'getVolume', 'params': {'channel': 'master'}, 'assignTo': 'volInfo'},
      pkg: pkg,
      workingState: state,
      route: const {},
      form: const {},
      pipelineExecutor: executor,
      onStateUpdated: (next) => state = next,
      runNestedActions: (acts, st, {extraEvent}) async => st,
    );
    expect(state['volInfo'], {'volume': 0.9, 'channel': 'master'});

    var fallbackError = '';
    await DslExtraActionsHelper.dispatch(
      actionType: 'slotInvoke',
      rawAct: {
        'type': 'slotInvoke',
        'slotId': 'missing.slot',
        'method': 'ping',
        'fallback': [{'type': 'toast', 'message': 'fb'}],
      },
      act: {'type': 'slotInvoke', 'slotId': 'missing.slot', 'method': 'ping'},
      pkg: pkg,
      workingState: state,
      route: const {},
      form: const {},
      pipelineExecutor: executor,
      onStateUpdated: (next) => state = next,
      runNestedActions: (acts, st, {extraEvent}) async {
        fallbackError = '${extraEvent?['error'] ?? ''}';
        return st;
      },
    );
    expect(fallbackError, contains('未挂载目标插槽处理器'));
  });
}
