import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/components/image/hiker_builtin_icons.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      'Windows actual UI assets: read-only MCP and five renderer categories',
      (tester) async {
    expect(Platform.isWindows, true);
    var writes = 0;
    final registry = ContributionRegistry.instance;
    registry.resetAllForTest();
    final server = LocalAgentMcpServer(
        bus: AppCommandBus(
            registry: AgentContextRegistry.forTesting(),
            queue: PendingActionQueue.forTesting(),
            dataSource: AgentDataSource(
                loadRules: () async => [],
                loadHistory: ({int limit = 50}) async => [],
                loadFavorites: () async => [],
                executeHeadlessSearch: (
                        {required rules,
                        required keyword,
                        required int limit}) async =>
                    [],
                saveRule: (r) async {
                  writes++;
                  return r;
                })));
    await server.start(preferredPort: 0);
    addTearDown(server.stop);
    addTearDown(registry.resetAllForTest);
    registry.registerDeepApp(DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {
        'id': 'native-scenes',
        'name': '原生场景工具',
        'version': 1,
        'entryPage': 'home'
      },
      'pages': {
        'home': {
          'root': {'id': 'home', 'type': 'Page'}
        }
      },
      'contributes': {
        'uiAssets': [
          {
            'id': 'notice',
            'kind': 'block',
            'title': '动态新场景',
            'template': {
              'id': 'notice',
              'type': 'Column',
              'children': [
                {
                  'id': 'notice-title',
                  'type': 'Text',
                  'props': {'text': '工具包动态场景已渲染'}
                },
                {
                  'id': 'notice-description',
                  'type': 'Text',
                  'props': {'text': '现有节点组合，不需要重新编译宿主'}
                }
              ]
            }
          }
        ]
      }
    }));
    Future<Map<String, dynamic>> get(String id) async {
      final client = HttpClient();
      try {
        final req = await client.postUrl(Uri.parse(server.mcpEndpoint));
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {
            'name': 'list_host_capabilities',
            'arguments': {'category': 'ui_assets', 'assetId': id}
          }
        }));
        final response = await req.close();
        final result =
            jsonDecode(await utf8.decoder.bind(response).join())['result']
                ['structuredContent'];
        expect(result['status'], 'OK', reason: result.toString());
        return Map<String, dynamic>.from(result['data']['asset'] as Map);
      } finally {
        client.close(force: true);
      }
    }

    final output = Directory(
        Platform.environment['DEEPCLOUD_UI_ASSET_EVIDENCE_DIR'] ??
            '${Directory.systemTemp.path}/deepcloud-ui-assets-evidence');
    await output.create(recursive: true);
    final evidence = <String, dynamic>{
      'platform': Platform.operatingSystem,
      'dartVersion': Platform.version,
      'renderer': 'Flutter native Windows',
      'mode': 'actual',
      'dataMode': 'neutral-fixture',
      'cases': [],
      'formalRuleWrites': 0,
      'androidVerified': false,
      'nativeDecodeVerified': false
    };
    for (final id in [
      'block:poster-grid',
      'block:submit-form',
      'icon:ic_play',
      'recipe:editorial',
      'provider:native-scenes:block:notice'
    ]) {
      final asset = await get(id), capture = GlobalKey();
      var actions = 0;
      final supported =
          asset['support']['flutter-windows']['implementation'] == 'native';
      Widget body;
      if (!supported) {
        expect(id, 'block:submit-form');
        expect(asset['support']['flutter-windows']['implementation'],
            'unsupported');
        body = const Center(child: Text('当前 Flutter 宿主尚未实现表单渲染；目录明确报告不支持'));
      } else if (asset['kind'] == 'icon') {
        body = Center(
            child: SizedBox(
                width: 120,
                height: 120,
                child: HikerBuiltinIcons.tryBuild(asset['preview']['uri'])));
      } else {
        final root = Map<String, dynamic>.from(asset['preview']['node'] as Map),
            state = Map<String, dynamic>.from(
                asset['preview']['state'] as Map? ?? {});
        final raw = {
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'app': {
            'id': 'native-preview',
            'name': '组件样例',
            'version': 1,
            'entryPage': 'home'
          },
          'styleRecipe': asset['recipe'] ?? {'preset': 'editorial'},
          'pages': {
            'home': {'root': root, 'state': state}
          }
        };
        final pkg = DeepAppPackage.fromJson(raw);
        body = DeepPageRenderer(
            pkg: pkg,
            root: DeepNodeDefinition.fromJson(root),
            state: state,
            hasMore: false,
            onTriggerActions: (acts, {item, index, event}) {
              actions++;
            });
      }
      await tester.pumpWidget(RepaintBoundary(
          key: capture,
          child: MaterialApp(
              home: Scaffold(
                  appBar: AppBar(title: Text('原生组件目录 · ${asset['title']}')),
                  body: body))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (id == 'block:submit-form' && supported) {
        final submit = find.text('提交保存');
        expect(submit, findsOneWidget);
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(actions, greaterThan(0));
      }
      if (id == 'provider:native-scenes:block:notice') {
        expect(find.text('工具包动态场景已渲染'), findsOneWidget);
      }
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final name = id.replaceAll(':', '-');
      await File('${output.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      (evidence['cases'] as List).add({
        'id': id,
        'assetRevision': asset['assetRevision'],
        'source': asset['source'],
        'rendered': supported,
        'viewport': {
          'width': boundary.size.width,
          'height': boundary.size.height
        },
        'theme': 'material-default-light',
        'inputMode': 'render-only',
        'availabilityVerified': true,
        'blockedReason': supported ? null : 'ASSET_RENDERER_UNSUPPORTED',
        'actionsReceived': actions,
        'pointerMode': id == 'block:submit-form' && supported
            ? 'Flutter synthetic pointer in native window'
            : 'not_tested'
      });
    }
    expect(writes, 0);
    await File('${output.path}/native-evidence.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(evidence));
    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 5)));
}
