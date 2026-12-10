import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_function_runner.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_interop_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('callRole(aggregate) stamps _providerAppId/_providerName and filters by protocol', () async {
    final woggPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'pan-source-wogg', 'name': '玩偶哥哥', 'version': 1, 'entryPage': 'home'},
      'roles': ['pan-search-source'],
      'exports': {'pipelines': {'search': {}, 'extractLinks': {}}},
      'functions': {
        'doSearch': {'returns': 'MediaItem[]', 'code': 'return [];'},
        'doExtract': {'returns': 'ShareLink[]', 'code': 'return [];'},
      },
      'pipelines': {
        'search': {'steps': [{'op': 'callFunction', 'fn': 'doSearch'}]},
        'extractLinks': {'steps': [{'op': 'callFunction', 'fn': 'doExtract', 'params': {'url': r'${params.url}'}}]},
      },
      'pages': {'home': {'title': 'Wogg', 'root': {'id': 'r', 'type': 'Page'}}},
    });

    final quarkPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'quark-admin', 'name': 'Quark.简', 'version': 31, 'entryPage': 'shareBrowser'},
      'roles': ['netdisk-provider'],
      'protocols': ['quark', 'uc'],
      'exports': {'pipelines': {'flattenEpisodes': {}}},
      'functions': {'doFlatten': {'returns': 'DetailPayload', 'code': 'return {};'}},
      'pipelines': {'flattenEpisodes': {'steps': [{'op': 'callFunction', 'fn': 'doFlatten'}]}},
      'pages': {'shareBrowser': {'title': 'Quark', 'root': {'id': 'r', 'type': 'Page'}}},
    });

    final aliPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'ali-admin', 'name': '阿里.简', 'version': 1, 'entryPage': 'shareBrowser'},
      'roles': ['netdisk-provider'],
      'protocols': ['ali'],
      'exports': {'pipelines': {'flattenEpisodes': {}}},
      'functions': {'doFlatten': {'returns': 'DetailPayload', 'code': 'return {};'}},
      'pipelines': {'flattenEpisodes': {'steps': [{'op': 'callFunction', 'fn': 'doFlatten'}]}},
      'pages': {'shareBrowser': {'title': 'Ali', 'root': {'id': 'r', 'type': 'Page'}}},
    });

    final portalPkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'rule-loydgik', 'name': '云盘君.简', 'version': 191, 'entryPage': 'home'},
      'pipelines': {
        'search': {
          'steps': [{'op': 'callRole', 'role': 'pan-search-source', 'pipeline': 'search', 'mode': 'aggregate'}],
        },
        'extract': {
          'steps': [{'op': 'callProvider', 'app': r'${params.providerAppId}', 'pipeline': 'extractLinks', 'params': {'url': r'${params.url}'}}],
        },
        'flattenQuark': {
          'steps': [{'op': 'callRole', 'role': 'netdisk-provider', 'protocol': 'quark', 'pipeline': 'flattenEpisodes'}],
        },
      },
      'pages': {'home': {'title': '云盘君.简', 'root': {'id': 'r', 'type': 'Page'}}},
    });

    final executor = DslIsolateExecutor(
      capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      appResolver: (id) async => {'pan-source-wogg': woggPkg, 'quark-admin': quarkPkg, 'ali-admin': aliPkg}[id],
      roleResolver: (role, mode) async {
        if (role == 'pan-search-source') return [woggPkg];
        if (role == 'netdisk-provider') return [aliPkg, quarkPkg];
        return [];
      },
      customFunctionRunner: (fnName, code, params, input) {
        if (fnName == 'doSearch') {
          return [{'id': '101', 'title': '凡人修仙传', 'url': 'https://wogg.one/detail/101'}];
        }
        if (fnName == 'doExtract') {
          return [{'provider': 'quark', 'url': 'https://pan.quark.cn/s/eabcf17022774', 'pwd': 'wogg'}];
        }
        return {'title': 'Quark清洗结果', 'playlists': [{'name': '[01-73集][4K]', 'episodes': []}]};
      },
    );

    final searchOut = await executor.execute(portalPkg, 'search', {'state': const {}, 'route': const {}, 'form': const {}});
    final items = searchOut.data as List;
    expect(items.first['_providerAppId'], 'pan-source-wogg');
    expect(items.first['_providerName'], '玩偶哥哥');

    final extractOut = await executor.execute(portalPkg, 'extract', {
      'params': {'providerAppId': items.first['_providerAppId'], 'url': items.first['url']},
      'state': const {},
      'route': const {},
      'form': const {},
    });
    expect((extractOut.data as List).first['provider'], 'quark');

    final flatOut = await executor.execute(portalPkg, 'flattenQuark', {'state': const {}, 'route': const {}, 'form': const {}});
    expect((flatOut.data as Map)['title'], 'Quark清洗结果');

    // Verify navigate(role: 'netdisk-provider', protocol: 'quark', page: 'shareBrowser') resolves to quark-admin
    final actionExecutor = DslActionExecutor(pipelineExecutor: executor);
    final openedApps = <String>[];
    await actionExecutor.executeActions(
      actions: [
        {
          'type': 'navigate',
          'role': 'netdisk-provider',
          'protocol': 'quark',
          'page': 'shareBrowser',
          'params': {'url': 'https://pan.quark.cn/s/eabcf17022774'},
        },
      ],
      pkg: portalPkg,
      state: const {},
      route: const {},
      form: const {},
      onStateUpdated: (_) {},
      onNavigate: (_, __) {},
      onNavigateApp: (appId, page, params) async {
        openedApps.add('$appId::$page');
        return true;
      },
    );
    expect(openedApps, ['quark-admin::shareBrowser']);
  });

  test('DslFunctionRunner validates ShareLink and ShareEntry contracts', () {
    expect(DslFunctionRunner.validateOutputContract([{'provider': 'quark', 'url': 'https://pan.quark.cn/s/x'}], 'ShareLink[]'), isEmpty);
    expect(DslFunctionRunner.validateOutputContract([{'url': 'https://pan.quark.cn/s/x'}], 'ShareLink[]'), isNotEmpty);
    expect(DslFunctionRunner.validateOutputContract([{'id': 'f1', 'name': 'ep1.mkv', 'isDir': false}], 'ShareEntry[]'), isEmpty);
    expect(DslFunctionRunner.validateOutputContract([{'id': 'f1', 'name': 'ep1.mkv'}], 'ShareEntry[]'), isNotEmpty);
  });

  test('runFunction updates state and callHikerRule bridges to legacyHikerBridge with fallback', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'p0-demo', 'name': 'P0', 'version': 1, 'entryPage': 'home'},
      'functions': {'clearList': {'code': 'return [];'}},
      'pipelines': {
        'hikerPipe': {
          'steps': [
            {'op': 'callHikerRule', 'rule': '__nonexistent_hiker_rule__', 'stage': 'search', 'keyword': '测试', 'fallback': ['fb']}
          ],
        },
      },
      'pages': {'home': {'title': 'Home', 'root': {'id': 'r', 'type': 'Page'}}},
    });

    final withBridge = DslIsolateExecutor(
      capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      legacyHikerBridge: (req) async => ['hit:${req['rule']}:${req['keyword']}'],
      customFunctionRunner: (fn, code, params, input) => const [],
    );
    final bridged = await withBridge.execute(pkg, 'hikerPipe', {'state': const {}, 'route': const {}, 'form': const {}});
    expect(bridged.data, ['hit:__nonexistent_hiker_rule__:测试']);

    final noBridge = DslIsolateExecutor(
      capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
    );
    final fallbackRes = await noBridge.execute(
      pkg,
      'hikerPipe',
      {'state': const {}, 'route': const {}, 'form': const {}},
      bypassCache: true,
    );
    expect(fallbackRes.data, ['fb']);

    final actionExec = DslActionExecutor(pipelineExecutor: withBridge);
    Map<String, dynamic> st = {'history': ['a', 'b']};
    await actionExec.executeActions(
      actions: [{'type': 'runFunction', 'fn': 'clearList', 'assignTo': 'state.history'}],
      pkg: pkg,
      state: st,
      route: const {},
      form: const {},
      onStateUpdated: (next) => st = next,
      onNavigate: (_, __) {},
    );
    expect(st['history'], isEmpty);

    var fbRan = false;
    await DslHikerInteropHelper.handleOpenHikerPage(
      uiContext: null,
      rawAct: {'type': 'openHikerPage', 'rule': 'missing', 'fallback': [{'type': 'toast'}]},
      evaluatedAct: {'type': 'openHikerPage', 'rule': 'missing'},
      customRuleFinder: (_) async => null,
      runFallback: (_) async { fbRan = true; },
    );
    expect(fbRan, isTrue);
  });

  testWidgets('DeepPageRenderer hides nodes whose visibleWhen evaluates to false', (tester) async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'vis-demo', 'name': 'Vis', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': 'Vis',
          'state': {'showSecret': false, 'showPublic': true},
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {'id': 't1', 'type': 'Text', 'visibleWhen': {'value': r'${state.showSecret}', 'eq': 'true'}, 'props': {'text': '隐藏文本'}},
              {'id': 't2', 'type': 'Text', 'visibleWhen': {'value': r'${state.showPublic}', 'eq': 'true'}, 'props': {'text': '可见文本'}},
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
    expect(find.text('隐藏文本'), findsNothing);
    expect(find.text('可见文本'), findsOneWidget);
  });
}
