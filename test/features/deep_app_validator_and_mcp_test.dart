import '../support/sql_authoring_repository.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_rule_validator.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('DeepAppRuleValidator & MCP 能力暴露', () {
    late List<HikerRule> store;
    late AppCommandBus bus;

    Map<String, dynamic> buildValidDeepApp({bool withDesktopSuperset = false}) => {
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'app': {
            'id': 'demo.cinema.app',
            'name': '原生测试门户',
            'version': 2,
            'entryPage': 'home',
            'author': 'dev',
          },
          'styleRecipe': {'preset': 'cinema'},
          'extendsData': {
            'template': 'maccms-json-v10',
            'params': {'baseUrl': 'https://example.invalid/api.php/provide/vod'},
          },
          'pages': {
            'home': {
              'title': '首页',
              'root': withDesktopSuperset
                  ? {
                      'id': 'board1',
                      'type': 'BentoBoard',
                      'props': {'title': '桌面看板'},
                    }
                  : {
                      'id': 'page1',
                      'type': 'Page',
                      'children': [
                        {
                          'id': 'sec1',
                          'type': 'Section',
                          'props': {'title': '推荐列表'},
                        }
                      ],
                    },
            },
          },
        };

    setUp(() {
      final initialPkg = buildValidDeepApp();
      store = [
        HikerRule(
          id: 'deep_1',
          title: '原生测试门户',
          author: 'dev',
          version: '2',
          url: 'deepapp://demo.cinema.app',
          type: 'deep_app',
          group: '影视',
          sourceJson: jsonEncode(initialPkg),
        ),
        HikerRule(
          id: 'hiker_1',
          title: '普通海阔规则',
          url: 'https://example.invalid',
          findRule: 'js:\nsetResult([]);',
        ),
      ];

      bus = AppCommandBus(
        registry: AgentContextRegistry.forTesting(),
        queue: PendingActionQueue.forTesting(),
        dataSource: AgentDataSource(
          ruleCommitRepository: TestSqlAuthoringRepository(() => store),
          loadRules: () async => List<HikerRule>.from(store),
          loadHistory: ({int limit = 50}) async => const [],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({
            required rules,
            required keyword,
            required int limit,
          }) async =>
              const [],
          saveRule: (rule) async {
            final idx = store.indexWhere((r) => r.id == rule.id || r.title == rule.title);
            if (idx >= 0) {
              store[idx] = rule;
            } else {
              store.add(rule);
            }
            return rule;
          },
          executeDeepAppPipeline: ({
            required pkg,
            required pipelineName,
            required context,
          }) async {
            return DslPipelineOutcome(
              data: [
                {'id': '101', 'title': '试跑成果:${pkg.id}:$pipelineName', 'state': context['state']},
              ],
            );
          },
        ),
      );
    });

    test('DeepAppRuleValidator catches bad schema, bad expressions, nav targets, and emits fallback warnings', () {
      final bad = DeepAppRuleValidator.validatePackageMap({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'Invalid_ID!', 'name': '', 'version': 0},
        'pages': {
          'home': {
            'root': {
              'id': 'btn',
              'type': 'ActionButton',
              'props': {'label': r'${unknownRoot.val}'},
              'onClick': [
                {'type': 'navigate', 'page': 'missingPage'}
              ],
            },
          },
        },
      });
      expect(bad.valid, isFalse);
      final paths = bad.errors.map((e) => e.field).toList();
      expect(paths, contains('app.id'));
      expect(paths, contains('app.name'));
      expect(paths, contains('app.version'));
      expect(paths, contains('pages.home.root.props.label'));
      expect(paths, contains('pages.home.root.onClick[0].page'));

      final withWarning = DeepAppRuleValidator.validatePackageMap(buildValidDeepApp(withDesktopSuperset: true));
      expect(withWarning.valid, isTrue);
      expect(
        withWarning.warnings.any((w) => w.message.contains('mobileFallback')),
        isTrue,
      );
    });

    test('DeepAppRuleValidator recognizes CapabilityProviders and still rejects unknown component types', () {
      final valid = buildValidDeepApp();
      final home = valid['pages'] as Map<String, dynamic>;
      home['home']['root'] = {
        'id': 'root',
        'type': 'Page',
        'children': [
          {
            'id': 'capabilities',
            'type': 'CapabilityProviders',
            'props': {
              'title': '能力组件与依赖插件',
              'dependencies': const [],
            },
          },
        ],
      };

      final result = DeepAppRuleValidator.validatePackageMap(valid);
      expect(result.valid, isTrue, reason: '${result.errors}');

      (home['home'] as Map<String, dynamic>)['root'] = {
        'id': 'unsupported',
        'type': 'CapabilityProvider',
      };
      final invalid = DeepAppRuleValidator.validatePackageMap(valid);
      expect(invalid.valid, isFalse);
      expect(invalid.errors.any((e) => e.field == 'pages.home.root.type' && e.message.contains('未知组件类型')), isTrue);
    });

    test('MCP list_rules, get_rule, validate_rule, test_rule_draft, save_rule and get_rule_dev_guide support DeepApp',
        () async {
      final listRes = await bus.dispatch(const AgentInvocation(tool: 'list_rules'));
      final rules = listRes.data['rules'] as List;
      expect(rules.firstWhere((e) => e['title'] == '原生测试门户')['kind'], 'deep_app');
      expect(rules.firstWhere((e) => e['title'] == '普通海阔规则')['kind'], 'hiker');

      final getRes = await bus.dispatch(const AgentInvocation(
        tool: 'get_rule',
        args: {'title': '原生测试门户'},
      ));
      expect(getRes.status, AgentResultStatus.ok);
      expect(getRes.data['ruleKind'], 'deep_app');
      expect(getRes.data['rule']['kind'], 'DeepApp');
      expect(getRes.data['pageKeys'], contains('home'));

      final valRes = await bus.dispatch(AgentInvocation(
        tool: 'validate_rule',
        args: {'rule': buildValidDeepApp()},
      ));
      expect(valRes.data['ruleKind'], 'deep_app');
      expect(valRes.data['valid'], isTrue);

      final testRes = await bus.dispatch(AgentInvocation(
        tool: 'test_rule_draft',
        args: {
          'rule': buildValidDeepApp(),
          'pipeline': 'fetchHome',
          'state': {'page': 3},
        },
      ));
      expect(testRes.status, AgentResultStatus.ok);
      expect(testRes.data['ruleKind'], 'deep_app');
      expect(testRes.data['success'], isTrue);
      expect((testRes.data['data'] as List).first['title'], '试跑成果:demo.cinema.app:fetchHome');

      final guideRes = await bus.dispatch(const AgentInvocation(
        tool: 'get_rule_dev_guide',
        args: {'topic': 'deep_app'},
      ));
      expect(guideRes.data['protocol'], contains('DeepPage DSL v1'));
      expect(guideRes.data['pipelineOperators'], contains('federate'));
      final examples = guideRes.data['examples'] as Map<String, dynamic>;
      final portalExample = Map<String, dynamic>.from(examples['minimalHtmlPortalApp'] as Map);
      final tplExample = Map<String, dynamic>.from(examples['minimalTemplateApp'] as Map);
      expect(DeepAppRuleValidator.validatePackageMap(portalExample).valid, isTrue);
      expect(DeepAppRuleValidator.validatePackageMap(tplExample).valid, isTrue);

      final newDeepApp = {
        ...buildValidDeepApp(),
        'app': {
          'id': 'mcp.native.new',
          'name': 'MCP新建原生规则',
          'version': 1,
          'entryPage': 'home',
        },
      };
      final saveRes = await bus.dispatch(AgentInvocation(
        tool: 'save_rule',
        args: {'rule': newDeepApp, 'group': '影视'},
      ));
      expect(saveRes.status, AgentResultStatus.ok);
      expect(saveRes.data['ruleKind'], 'deep_app');
      expect(saveRes.data['appId'], 'mcp.native.new');
      final stored = store.firstWhere((r) => r.title == 'MCP新建原生规则');
      expect(stored.isDeepApp, isTrue);
      expect(stored.url, 'deepapp://mcp.native.new');
    });

    test('MCP generate_deep_app and versioned get_rule_dev_guide support v1 and v2', () async {
      final v1Res = await bus.dispatch(const AgentInvocation(
        tool: 'generate_deep_app',
        args: {'version': 'v1', 'mode': 'json', 'title': '经典v1源', 'url': 'https://api.example.com/v1'},
      ));
      expect(v1Res.status, AgentResultStatus.ok);
      expect(v1Res.data['dslVersion'], 'v1');
      expect(v1Res.data['rule']['dslContract'], isNull);
      expect(v1Res.data['validation']['valid'], isTrue);

      final v2Res = await bus.dispatch(const AgentInvocation(
        tool: 'generate_deep_app',
        args: {'version': 'v2', 'mode': 'html', 'title': '强契约v2源', 'url': 'https://portal.example.com/list'},
      ));
      expect(v2Res.status, AgentResultStatus.ok);
      expect(v2Res.data['dslVersion'], 'v2');
      expect(v2Res.data['rule']['dslContract'], 'v2');
      expect(v2Res.data['rule']['appState'], isA<Map>());
      expect(v2Res.data['validation']['valid'], isTrue);

      final v2Guide = await bus.dispatch(const AgentInvocation(
        tool: 'get_rule_dev_guide',
        args: {'topic': 'deep_app', 'version': 'v2'},
      ));
      expect(v2Guide.status, AgentResultStatus.ok);
      expect(v2Guide.data['version'], 'v2');
      expect(v2Guide.data['v2ContractHighlights'], isA<List>());

      final v3Res = await bus.dispatch(const AgentInvocation(
        tool: 'generate_deep_app',
        args: {'version': 'v3', 'mode': 'top-tabs', 'title': '自由布局v3源', 'url': 'https://api.example.com/v3'},
      ));
      expect(v3Res.status, AgentResultStatus.ok);
      expect(v3Res.data['dslVersion'], 'v3');
      expect(v3Res.data['rule']['dslContract'], 'v3');
      expect(v3Res.data['validation']['valid'], isTrue);

      final v3Bench = await bus.dispatch(const AgentInvocation(
        tool: 'generate_deep_app',
        args: {'version': 'v3', 'mode': 'blank-workbench', 'title': '自由工作台'},
      ));
      expect(v3Bench.status, AgentResultStatus.ok);
      expect(v3Bench.data['rule']['dslContract'], 'v3');
      expect(v3Bench.data['validation']['valid'], isTrue);

      final v3Guide = await bus.dispatch(const AgentInvocation(
        tool: 'get_rule_dev_guide',
        args: {'topic': 'deep_app', 'version': 'v3'},
      ));
      expect(v3Guide.status, AgentResultStatus.ok);
      expect(v3Guide.data['version'], 'v3');
      expect(v3Guide.data['v3ContractHighlights'], isA<List>());
      expect(v3Guide.data['actionTypes'], containsAll(['callRole', 'webCommand']));
      expect(v3Guide.data['hostQueryTargets'], containsAll(['lanRpc', 'resourceStore']));

      final caps = await bus.dispatch(const AgentInvocation(
        tool: 'list_host_capabilities',
        args: {'category': 'dsl_primitive', 'dslVersion': 'v3'},
      ));
      expect(caps.status, AgentResultStatus.ok);
      final primIds = (caps.data['dslPrimitives'] as List).map((e) => e['id']).toList();
      expect(primIds, containsAll(['prim_declarative_transforms', 'prim_web_embed_cmd', 'prim_lan_rpc', 'prim_resource_store']));
    });
  });
}
