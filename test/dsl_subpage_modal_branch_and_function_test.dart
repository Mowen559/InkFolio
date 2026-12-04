import 'package:deepcloud_mobile/core/dsl/dsl_action_condition_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_function_runner.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('DslActionConditionHelper evaluates eq, contains, regex, notEmpty, empty', () {
    final scope = {
      'item': {'url': 'https://pan.quark.cn/s/abc123', 'type': 'share'},
      'state': {'emptyStr': ''},
    };
    expect(DslActionConditionHelper.matches({'value': r'${item.url}', 'contains': 'pan.quark.cn'}, scope), isTrue);
    expect(DslActionConditionHelper.matches({'value': r'${item.url}', 'contains': 'alipan.com'}, scope), isFalse);
    expect(DslActionConditionHelper.matches({'value': r'${item.url}', 'regex': r'quark\.cn/s/'}, scope), isTrue);
    expect(DslActionConditionHelper.matches({'value': r'${item.type}', 'eq': 'share'}, scope), isTrue);
    expect(DslActionConditionHelper.matches({'value': r'${item.type}', 'neq': 'share'}, scope), isFalse);
    expect(DslActionConditionHelper.matches({'value': r'${state.emptyStr}', 'empty': true}, scope), isTrue);
    expect(DslActionConditionHelper.matches({'value': r'${state.emptyStr}', 'notEmpty': true}, scope), isFalse);
  });

  test('DslIsolateExecutor executes callFunction and validates outputContract', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'fn-demo', 'name': 'Fn Demo', 'version': 1, 'entryPage': 'home'},
      'functions': {
        'normalize': {'returns': 'MediaItem[]', 'code': 'return input;'},
        'broken': {'returns': 'MediaItem[]', 'code': 'return [{ id: "1" }];'},
      },
      'pipelines': {
        'okPipe': {
          'steps': [
            {'op': 'callFunction', 'fn': 'normalize', 'params': {'kw': r'${state.kw}'}}
          ],
        },
        'badPipe': {
          'steps': [
            {'op': 'callFunction', 'fn': 'broken'}
          ],
        },
      },
      'pages': {
        'home': {'title': 'Home', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });

    final executor = DslIsolateExecutor(
      customFunctionRunner: (fnName, code, params, input) {
        if (fnName == 'normalize') {
          return [
            {'id': '1', 'title': '命中:${params['kw']}'},
          ];
        }
        return [
          {'id': '1'}
        ];
      },
    );

    final ok = await executor.execute(pkg, 'okPipe', {'state': {'kw': '凡人'}, 'route': const {}, 'form': const {}});
    expect(ok.data, isA<List>());
    expect((ok.data as List).first['title'], '命中:凡人');

    expect(
      () => executor.execute(pkg, 'badPipe', {'state': const {}, 'route': const {}, 'form': const {}}),
      throwsA(isA<FormatException>()),
    );
  });

  test('DslActionExecutor runs when branching, params/route alias, and navigate(app) fallback', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'branch-demo', 'name': 'Branch', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {'title': 'Home', 'root': {'id': 'r', 'type': 'Page'}},
        'folder': {'title': 'Folder', 'root': {'id': 'f', 'type': 'Page'}},
      },
    });

    final executor = DslActionExecutor(pipelineExecutor: DslIsolateExecutor());
    final navigated = <String>[];
    var latestState = <String, dynamic>{};

    await executor.executeActions(
      actions: [
        {
          'type': 'setState',
          'when': {'value': r'${params.kw}', 'eq': 'ok'},
          'patch': {'matched': r'${route.kw}'},
        },
        {
          'type': 'navigate',
          'when': {'value': r'${params.kw}', 'eq': 'no'},
          'page': 'folder',
        },
        {
          'type': 'navigate',
          'app': 'uninstalled-app',
          'page': 'home',
          'fallback': [
            {'type': 'navigate', 'page': 'folder', 'params': {'from': 'fallback'}}
          ],
        },
      ],
      pkg: pkg,
      state: latestState,
      route: const {'kw': 'ok'},
      form: const {},
      onStateUpdated: (next) => latestState = next,
      onNavigate: (page, params) => navigated.add('$page:${params['from'] ?? ''}'),
      onNavigateApp: (app, page, params) async => false,
    );

    expect(latestState['matched'], 'ok');
    expect(navigated, ['folder:fallback']);
  });

  testWidgets('openModal mode=select dispatches onSelect with picked option', (tester) async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'modal-demo', 'name': 'Modal', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {'title': 'Home', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });
    final executor = DslActionExecutor(pipelineExecutor: DslIsolateExecutor());
    var pickedState = <String, dynamic>{};

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () {
                executor.executeActions(
                  actions: [
                    {
                      'type': 'openModal',
                      'mode': 'select',
                      'title': '选择网盘',
                      'options': [
                        {'label': '夸克网盘', 'value': 'quark'},
                        {'label': '阿里云盘', 'value': 'ali'},
                      ],
                      'onSelect': [
                        {
                          'type': 'setState',
                          'patch': {'selectedPan': r'${event.value}', 'selectedLabel': r'${event.label}'},
                        },
                      ],
                    },
                  ],
                  pkg: pkg,
                  state: pickedState,
                  route: const {},
                  form: const {},
                  uiContext: ctx,
                  onStateUpdated: (next) => pickedState = next,
                  onNavigate: (_, __) {},
                );
              },
              child: const Text('打开弹窗'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开弹窗'));
    await tester.pumpAndSettle();
    expect(find.text('选择网盘'), findsOneWidget);
    expect(find.text('夸克网盘'), findsOneWidget);

    await tester.tap(find.text('夸克网盘'));
    await tester.pumpAndSettle();
    expect(pickedState['selectedPan'], 'quark');
    expect(pickedState['selectedLabel'], '夸克网盘');
  });
}
