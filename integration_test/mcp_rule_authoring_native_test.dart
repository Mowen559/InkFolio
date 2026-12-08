import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_action_handlers.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_runtime.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_run_store.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_content.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_editable.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/hiker_draft_preview_page.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_sandbox_preview_page.dart';
import 'support/native_authoring_fixture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Windows actual runtime: Hiker and DSL v1/v2 authoring loop',
      (tester) async {
    expect(Platform.isWindows, true, reason: '该用例专门验证 Windows 原生执行器与可见窗口');
    final fixture = await NativeAuthoringFixture.open();
    final nav = GlobalKey<NavigatorState>(), capture = GlobalKey();
    final bus = AppCommandBus(
        registry: AgentContextRegistry.forTesting(),
        queue: PendingActionQueue.forTesting(),
        dataSource: fixture.source());
    registerDefaultAgentActions(bus: bus, navigatorKey: nav);
    await bus.markSystemReady();
    await tester.pumpWidget(RepaintBoundary(
        key: capture,
        child: MaterialApp(
            navigatorKey: nav,
            home: const Scaffold(body: Center(child: Text('MCP 原生规则作者联调'))),
            routes: {
              '/hiker_draft_preview': (_) => const HikerDraftPreviewPage(),
              '/dsl_preview': (_) => const DslSandboxPreviewPage()
            })));
    await tester.pumpAndSettle();
    final profile = await AuthoringRuntime.probe();
    expect(profile['executors']['hiker']['available'], true,
        reason: profile.toString());
    final evidence = <String, dynamic>{
      'platform': Platform.operatingSystem,
      'dartVersion': Platform.version,
      'profile': profile,
      'cases': <dynamic>[]
    };
    Future<Map<String, dynamic>> invoke(
        String tool, Map<String, dynamic> args) async {
      final r = await bus.dispatch(AgentInvocation(tool: tool, args: args));
      expect(r.status, AgentResultStatus.ok, reason: '$tool: ${r.toJson()}');
      return Map<String, dynamic>.from(r.data as Map);
    }

    final output = Directory(
        Platform.environment['DEEPCLOUD_MCP_EVIDENCE_DIR'] ??
            '${Directory.systemTemp.path}/deepcloud-mcp-evidence');
    await output.create(recursive: true);
    for (final kind in ['hiker', 'v1', 'v2']) {
      Map<String, dynamic> rule;
      String path;
      dynamic fixedValue;
      Map<String, dynamic> runArgs = {};
      if (kind == 'hiker') {
        rule = RuleEditable.project(RuleEditable.normalize({
          'id': 'native-hiker',
          'title': '原生 Hiker 联调',
          'url': 'hiker://empty',
          'version': 1,
          'find_rule': 'js: setResult([]);'
        }));
        path = '/find_rule';
        fixedValue =
            'js: setResult([{title:"原生 Hiker 执行成功",url:"hiker://empty",col_type:"text_1"}]);';
      } else {
        final generated = await invoke('generate_deep_app', {
          'version': kind,
          'mode': 'json',
          'title': 'Native DSL $kind',
          'url': '${fixture.origin}/empty',
          'listPath': 'list'
        });
        rule = {
          ...Map<String, dynamic>.from(generated['rule'] as Map),
          'group': '默认'
        };
        final pipeline = (rule['pipelines'] as Map).keys.first.toString();
        runArgs = {'pipeline': pipeline};
        path = '/pipelines/$pipeline/steps/0/url';
        fixedValue = '${fixture.origin}/list';
      }
      final failed = await invoke('test_rule_draft', {
        'rule': rule,
        ...runArgs,
        'requestId': 'native-$kind-fail',
        'assertions': {'minItems': 1}
      });
      expect(failed['verification']['status'], 'failed',
          reason: failed.toString());
      final patched = await invoke('patch_rule_draft', {
        'rule': rule,
        'baseContentHash': RuleContent.hash(rule),
        'ops': [
          {'op': 'replace', 'path': path, 'value': fixedValue}
        ]
      });
      final fixed = Map<String, dynamic>.from(patched['rule'] as Map);
      final tested = await invoke('test_rule_draft', {
        'rule': fixed,
        ...runArgs,
        'requestId': 'native-$kind-fixed',
        'assertions': {'minItems': 1}
      });
      expect(tested['verification']['status'], 'passed',
          reason: tested.toString());
      expect(tested['executor']['mode'], 'actual');
      final preview = await invoke(
          kind == 'hiker' ? 'preview_rule_draft' : 'preview_deep_app',
          {'rule': fixed, 'requestId': 'native-$kind-preview'});
      Map<String, dynamic> report = {};
      for (var i = 0; i < 150; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        report = Map<String, dynamic>.from(AuthoringRunStore.instance
            .query(preview['runId'])['report'] as Map);
        if (['rendered', 'failed'].contains(report['preview']['phase'])) break;
      }
      expect(report['preview']['phase'], 'rendered', reason: report.toString());
      expect(tester.takeException(), isNull);
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('${output.path}/native-$kind-preview.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
      final saved = await invoke('save_rule', {
        'intent': 'create',
        'rule': fixed,
        'idempotencyKey': 'native-$kind-save',
        'runId': tested['runId']
      });
      expect(saved['committed'], true);
      expect(saved['readback'], 'passed', reason: saved.toString());
      final read = await invoke('get_rule', {'id': saved['id']});
      expect(read['contentHash'], saved['committedContentHash']);
      expect(read['ruleKind'], kind == 'hiker' ? 'hiker' : 'deep_app');
      if (kind != 'hiker') {
        expect(read['rule']['app'], fixed['app']);
        expect(read['rule']['pipelines'], fixed['pipelines']);
      }
      (evidence['cases'] as List).add({
        'kind': kind,
        'failedRunId': failed['runId'],
        'verifiedRunId': tested['runId'],
        'executor': tested['executor'],
        'verification': tested['verification'],
        'preview': report['preview'],
        'saved': saved['committed'],
        'readback': saved['readback'],
        'contentHash': read['contentHash']
      });
      nav.currentState!.pop();
      await tester.pumpAndSettle();
    }
    await File('${output.path}/native-evidence.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(evidence));
    await tester.pumpWidget(const SizedBox());
    await fixture.close();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
