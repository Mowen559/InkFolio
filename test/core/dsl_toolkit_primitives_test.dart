import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/local_credential_vault_service.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_worker_runtime_bridge.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_web_credential_modal.dart';

class _MockHttpAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _MockHttpAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

void main() {
  group('DSL 工具包通用组件原语 (QrCode 与动态 ListGroup)', () {
    testWidgets('QrCode 与动态 ListGroup 渲染并正确向 onClick 回传 item 上下文', (tester) async {
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'test-qr-list', 'name': '原语测试', 'version': 1, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '原语测试',
            'targets': ['mobile'],
            'root': {
              'id': 'col_root',
              'type': 'Column',
              'children': [
                {'id': 'qr_view', 'type': 'QrCode', 'props': {'data': '\${state.qrText}', 'size': 160}},
                {
                  'id': 'dyn_list',
                  'type': 'ListGroup',
                  'bind': '\${state.rows}',
                  'itemTemplate': {
                    'id': 'row_tpl',
                    'type': 'ListRow',
                    'props': {
                      'icon': 'cloud',
                      'iconColor': '\${item.iconColor}',
                      'title': '\${item.title}',
                      'trailing': '\${item.statusText}',
                    },
                    'onClick': [
                      {'type': 'toast', 'message': '\${item.provider}'}
                    ],
                  },
                },
              ],
            },
          },
        },
      });

      Map<String, dynamic>? tappedItem;
      int? tappedIdx;
      final pageDef = pkg.pages['home']!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: pkg,
              root: pageDef.root,
              state: const {
                'qrText': 'https://qr.example/login?t=123',
                'rows': [
                  {'provider': 'p1', 'title': '第一提供方', 'statusText': '就绪', 'iconColor': 'cyan'},
                  {'provider': 'p2', 'title': '第二提供方', 'statusText': '未配置', 'iconColor': 'teal'},
                ],
              },
              loading: false,
              onTriggerActions: (acts, {item, index, event}) {
                tappedItem = item;
                tappedIdx = index;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('第一提供方'), findsOneWidget);
      expect(find.text('第二提供方'), findsOneWidget);

      await tester.tap(find.text('第二提供方'));
      await tester.pumpAndSettle();
      expect(tappedItem?['provider'], 'p2');
      expect(tappedIdx, 1);
    });

    test('http collectCookies 响应头提取、pollPipeline 条件终止与 captureWebCredential 参数化拾取', () async {
      var pollCount = 0;
      final dio = Dio();
      dio.httpClientAdapter = _MockHttpAdapter((opts) async {
        if (opts.uri.toString().contains('/poll')) {
          pollCount++;
          final confirmed = pollCount >= 2;
          return ResponseBody.fromString(
            jsonEncode({'confirmed': confirmed, 'nick': '测试用户'}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
              'set-cookie': ['__puus=ck_poll_$pollCount; Path=/; HttpOnly', 'sid=s1; Path=/'],
            },
          );
        }
        return ResponseBody.fromString('{}', 200);
      });

      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'test-http-poll', 'name': '认证原语测试', 'version': 1, 'entryPage': 'home'},
        'pipelines': {
          'pollStatus': {
            'steps': [
              {'op': 'http', 'url': 'https://auth.example/poll', 'collectCookies': true},
            ],
          },
        },
        'pages': {
          'home': {'title': '认证原语测试', 'targets': ['mobile'], 'root': {'id': 'b', 'type': 'Box'}},
        },
      });

      final pipelineExec = DslIsolateExecutor(
        dio: dio,
        capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      );
      final actionExec = DslActionExecutor(pipelineExecutor: pipelineExec);

      final singleOut = await pipelineExec.execute(pkg, 'pollStatus', const {});
      expect(singleOut.data['cookie'], '__puus=ck_poll_1; sid=s1');
      expect((singleOut.data['cookies'] as Map)['__puus'], 'ck_poll_1');

      pollCount = 0;
      var state = <String, dynamic>{};
      await actionExec.executeActions(
        actions: const [
          {
            'type': 'pollPipeline',
            'pipeline': 'pollStatus',
            'intervalMs': 20,
            'maxAttempts': 5,
            'assignTo': 'state.pollRes',
            'until': '\${response.data.cookies.__puus}',
            'untilEquals': 'ck_poll_2',
            'onComplete': [
              {'type': 'setState', 'patch': {'pollDone': true}},
            ],
          },
        ],
        pkg: pkg,
        state: state,
        route: const {},
        form: const {},
        onStateUpdated: (next) => state = next,
        onNavigate: (_, __) {},
      );
      expect(pollCount, 2);
      expect(state['pollDone'], isTrue);
      expect((state['pollRes'] as Map)['cookie'], contains('__puus=ck_poll_2'));

      DslWebCredentialModal.debugCaptureOverride = (params) async {
        expect(params['url'], 'https://pan.example/');
        return {'cookie': 'uid=web_999', 'credential': 'uid=web_999', 'accountName': 'Web号'};
      };
      addTearDown(() => DslWebCredentialModal.debugCaptureOverride = null);

      await actionExec.executeActions(
        actions: const [
          {
            'type': 'captureWebCredential',
            'url': 'https://pan.example/',
            'matchCookieKeys': ['uid'],
            'assignTo': 'state.webCred',
            'onCaptured': [
              {'type': 'setState', 'patch': {'capturedName': '\${event.accountName}'}},
            ],
          },
        ],
        pkg: pkg,
        state: state,
        route: const {},
        form: const {},
        onStateUpdated: (next) => state = next,
        onNavigate: (_, __) {},
      );
      expect((state['webCred'] as Map)['credential'], 'uid=web_999');
      expect(state['capturedName'], 'Web号');
    });

    test('LocalCredentialVaultService (localVault) 支持动态注册规则、隔离存储、extend合并与动态代理头匹配', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final tmp = await Directory.systemTemp.createTemp('vault_test_');
      final db = await databaseFactoryFfi.openDatabase(
        p.join(tmp.path, 'vault.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      LocalCredentialVaultService.resetForTest();
      HybridCookieBridge.instance.clear();
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final vaultPkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'vault-caller', 'name': '凭据演示', 'version': 1, 'entryPage': 'home'},
        'pipelines': {
          'registerAndSave': {
            'steps': [
              {
                'op': 'hostQuery',
                'target': 'localVault',
                'action': 'registerRules',
                'namespace': 'custom_cloud',
                'rules': [
                  {
                    'key': 'pikpak',
                    'title': 'PikPak',
                    'iconColor': 'cyan',
                    'referer': 'https://mypikpak.com/',
                    'cookieDomains': ['mypikpak.com'],
                    'streamDomains': ['dl-pikpak.example'],
                    'extendKeys': ['pikpak_token'],
                    'bearerTokenHeader': true,
                  }
                ],
              },
              {
                'op': 'hostQuery',
                'target': 'localVault',
                'action': 'save',
                'namespace': 'custom_cloud',
                'key': 'pikpak',
                'secret': 'jwt_pikpak_token_777',
                'accountName': '主力号',
              },
            ],
          },
          'logoutPikpak': {
            'steps': [
              {'op': 'hostQuery', 'target': 'localVault', 'action': 'clear', 'namespace': 'custom_cloud', 'key': 'pikpak'},
            ],
          },
        },
        'pages': {
          'home': {'title': '凭据演示', 'targets': ['mobile'], 'root': {'id': 'b', 'type': 'Box'}},
        },
      });

      final exec = DslIsolateExecutor(
        capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      );
      final saved = await exec.execute(vaultPkg, 'registerAndSave', const {});
      expect((saved.data['pikpak'] as Map)['loggedIn'], isTrue);
      expect((saved.data['pikpak'] as Map)['statusText'], '已登录 · 主力号');
      expect(saved.data['summaryText'], '已登录 1/1');

      final headers = LocalCredentialVaultService.matchStreamHeadersSync('https://cdn.dl-pikpak.example/movie.mp4');
      expect(headers['Referer'], 'https://mypikpak.com/');
      expect(headers['Authorization'], 'Bearer jwt_pikpak_token_777');

      final mergedExt = await LocalCredentialVaultService.buildMergedExtend('{"keep":true}', namespace: 'custom_cloud');
      final extMap = jsonDecode(mergedExt) as Map<String, dynamic>;
      expect(extMap['pikpak_token'], 'jwt_pikpak_token_777');
      expect(extMap['keep'], isTrue);

      final cleared = await exec.execute(vaultPkg, 'logoutPikpak', const {});
      expect((cleared.data['pikpak'] as Map)['loggedIn'], isFalse);
      expect(LocalCredentialVaultService.matchStreamHeadersSync('https://cdn.dl-pikpak.example/movie.mp4')['Authorization'], isNull);
      expect(HybridCookieBridge.instance.getCookie('mypikpak.com'), '');
    });
  });

  group('callRole 跨应用角色分发与 listProviders 查询', () {
    test('按 ProviderRegistry 优先级依次回退、禁用跳过、aggregate 聚合及 depth > 3 熔断', () async {
      ContributionRegistry.instance.resetAllForTest();
      final pHigh = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'tk-high', 'name': '高优解析器', 'version': 1, 'entryPage': 'home'},
        'exports': {'pipelines': {'resolve': '解析'}},
        'contributes': {
          'providers': [
            {'id': 'main', 'role': 'stream-resolver', 'pipeline': 'resolve', 'description': '主解析', 'priority': 90},
          ],
        },
        'pipelines': {
          'resolve': {
            'steps': [
              {
                'op': 'http',
                'method': 'GET',
                'url': 'https://high.example/resolve',
              },
              {'op': 'jsonExtract', 'root': '\$.stream', 'single': true},
            ],
          },
        },
        'pages': {'home': {'title': '高优', 'targets': ['mobile'], 'root': {'id': 'b', 'type': 'Box'}}},
      });
      final pLow = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'tk-low', 'name': '兜底解析器', 'version': 1, 'entryPage': 'home'},
        'exports': {'pipelines': {'resolve': '解析'}},
        'contributes': {
          'providers': [
            {'id': 'backup', 'role': 'stream-resolver', 'pipeline': 'resolve', 'description': '备用解析', 'priority': 10},
          ],
        },
        'pipelines': {
          'resolve': {
            'steps': [
              {'op': 'http', 'method': 'GET', 'url': 'https://low.example/resolve'},
              {'op': 'jsonExtract', 'root': '\$.stream', 'single': true},
            ],
          },
        },
        'pages': {'home': {'title': '备用', 'targets': ['mobile'], 'root': {'id': 'b', 'type': 'Box'}}},
      });

      ContributionRegistry.instance.registerDeepApp(pLow);
      ContributionRegistry.instance.registerDeepApp(pHigh);

      final caller = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'caller-app', 'name': '调用壳', 'version': 1, 'entryPage': 'home'},
        'pipelines': {
          'resolveFirst': {
            'steps': [
              {'op': 'callRole', 'role': 'stream-resolver', 'pipeline': 'resolve', 'mode': 'first-success'},
            ],
          },
          'resolveAll': {
            'steps': [
              {'op': 'callRole', 'role': 'stream-resolver', 'pipeline': 'resolve', 'mode': 'aggregate'},
            ],
          },
          'listReg': {
            'steps': [
              {'op': 'hostQuery', 'target': 'listProviders', 'role': 'stream-resolver'},
            ],
          },
        },
        'pages': {'home': {'title': '壳', 'targets': ['mobile'], 'root': {'id': 'b', 'type': 'Box'}}},
      });

      final pkgs = {'tk-high': pHigh, 'tk-low': pLow, 'caller-app': caller};
      var failHigh = false;
      final exec = DslIsolateExecutor(
        appResolver: (id) async => pkgs[id],
        capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      );
      Future<({int status, String body, String finalUrl})> adapter(Map<String, dynamic> req) async {
        final url = req['url'].toString();
        if (url.contains('high.example')) {
          if (failHigh) {
            return (status: 500, body: '{}', finalUrl: url);
          }
          return (status: 200, body: jsonEncode({'stream': {'url': 'https://cdn.example/high.m3u8'}}), finalUrl: url);
        }
        return (status: 200, body: jsonEncode({'stream': {'url': 'https://cdn.example/low.m3u8'}}), finalUrl: url);
      }

      // 1. first-success 优先命中高优提供方
      final out1 = await exec.execute(caller, 'resolveFirst', const {}, customHttpAdapter: adapter);
      expect(out1.data['url'], 'https://cdn.example/high.m3u8');

      // 2. 高优返回空对象时回退到低优提供方
      failHigh = true;
      final out2 = await exec.execute(caller, 'resolveFirst', const {}, customHttpAdapter: adapter);
      expect(out2.data['url'], 'https://cdn.example/low.m3u8');

      // 3. listProviders 返回已启用列表，且禁用后自动跳过
      failHigh = false;
      ContributionRegistry.instance.providers.setEnabled('tk-high::main', false);
      final listOut = await exec.execute(caller, 'listReg', const {});
      final providers = (listOut.data as List).cast<Map>();
      expect(providers.length, 1);
      expect(providers.first['providerId'], 'tk-low');

      // 4. aggregate 聚合两个提供方输出
      ContributionRegistry.instance.providers.setEnabled('tk-high::main', true);
      final aggOut = await exec.execute(caller, 'resolveAll', const {}, customHttpAdapter: adapter);
      expect((aggOut.data as List).length, 2);

      // 5. callDepth > 3 熔断
      expect(
        () => exec.execute(caller, 'resolveFirst', const {}, callDepth: 4),
        throwsStateError,
      );
      ContributionRegistry.instance.resetAllForTest();
    });
  });

  group('中立语言运行时原语 (nodeWorker / pythonSpider / androidJarBridge)', () {
    test('nodeWorker 透传路径与 body、pythonSpider 注入 localVault extend、androidJarBridge 返回平台诊断', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final dir = await Directory.systemTemp.createTemp('neutral_rt_');
      final db = await databaseFactoryFfi.openDatabase(
        p.join(dir.path, 'rt.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(db);

      try {
        LocalCredentialVaultService.resetForTest();
        LocalCredentialVaultService.registerRules('tk_py_test', [
          const {
            'key': 'p_demo',
            'title': '演示网盘',
            'extendKeys': ['demo_cookie'],
          },
        ]);
        await LocalCredentialVaultService.saveSecret(
          'tk_py_test',
          'p_demo',
          'demo_secret_xyz',
        );

        Map<String, dynamic>? capturedNodeReq;
        Map<String, dynamic>? capturedPyPayload;
        NeutralWorkerRuntimeBridge.debugNodeRpcOverride = (req) async {
          capturedNodeReq = req;
          return {
            'list': [
              {'vod_id': 'v1', 'vod_name': '中立节点样本'}
            ]
          };
        };
        NeutralWorkerRuntimeBridge.debugPythonRunnerOverride = (payload) async {
          capturedPyPayload = payload;
          return {'ok': true, 'echoExtend': payload['extend']};
        };

        final pkg = DeepAppPackage.fromJson({
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'engine': 'deep-dsl-v1',
          'app': {'id': 'neutral-rt-app', 'name': '运行时测试', 'version': 1, 'entryPage': 'home'},
          'pipelines': {
            'runNode': {
              'steps': [
                {
                  'op': 'hostQuery',
                  'target': 'nodeWorker',
                  'action': 'call',
                  'dirPath': '/tmp/custom-worker',
                  'path': '/category',
                  'method': 'POST',
                  'body': {'id': '9', 'page': 2},
                },
              ],
            },
            'runPy': {
              'steps': [
                {
                  'op': 'hostQuery',
                  'target': 'pythonSpider',
                  'action': 'invoke',
                  'pyPath': '/tmp/spider.py',
                  'method': 'homeContent',
                  'args': [true],
                  'vaultNamespace': 'tk_py_test',
                  'extend': '{"site":"whitebox"}',
                },
              ],
            },
            'checkJar': {
              'steps': [
                {'op': 'hostQuery', 'target': 'androidJarBridge', 'action': 'checkSupport'},
              ],
            },
          },
          'pages': {'home': {'title': 'Rt', 'targets': ['mobile'], 'root': {'id': 'b', 'type': 'Box'}}},
        });

        final exec = DslIsolateExecutor(
          capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
        );
        final nodeRes = await exec.execute(pkg, 'runNode', const {});
        expect(capturedNodeReq?['path'], '/category');
        expect((capturedNodeReq?['body'] as Map)['id'], '9');
        expect(((nodeRes.data as Map)['list'] as List).length, 1);

        final pyRes = await exec.execute(pkg, 'runPy', const {});
        expect(capturedPyPayload?['method'], 'homeContent');
        final mergedExt = jsonDecode('${(pyRes.data as Map)['echoExtend']}') as Map<String, dynamic>;
        expect(mergedExt['demo_cookie'], 'demo_secret_xyz');
        expect(mergedExt['site'], 'whitebox');

        final jarRes = await exec.execute(pkg, 'checkJar', const {});
        expect((jarRes.data as Map)['supported'], Platform.isAndroid);
      } finally {
        NeutralWorkerRuntimeBridge.debugNodeRpcOverride = null;
        NeutralWorkerRuntimeBridge.debugPythonRunnerOverride = null;
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    });

    test('toolkit-catvod-host 与 toolkit-tvbox-live-hub 通过 nodeWorker/pythonSpider 执行四段式归一化及 callRole 分享转交', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final dir = await Directory.systemTemp.createTemp('tk_e2e_');
      final db = await databaseFactoryFfi.openDatabase(
        p.join(dir.path, 'e2e.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      ContributionRegistry.instance.resetAllForTest();

      try {
        DeepAppPackage loadRulePkg(String slug) {
          final candidates = [
            p.join('..', 'deepcloud-rules', 'rules', 'tool', slug, 'rule.json'),
            p.join('deepcloud-rules', 'rules', 'tool', slug, 'rule.json'),
          ];
          final file = candidates.map((c) => File(c)).firstWhere((f) => f.existsSync());
          return DeepAppPackage.fromJson(jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
        }

        final catPkg = loadRulePkg('toolkit-catvod-host');
        final tvboxPkg = loadRulePkg('toolkit-tvbox-live-hub');
        final mockResolverPkg = DeepAppPackage.fromJson({
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'engine': 'deep-dsl-v1',
          'app': {'id': 'toolkit-netdisk-resolver', 'name': '网盘挂载与直链解析工具包', 'version': 3, 'entryPage': 'home'},
          'roles': ['stream-resolver'],
          'contributes': {
            'providers': [
              {'id': 'resolver', 'role': 'stream-resolver', 'pipeline': 'resolveSharePlay', 'priority': 95},
            ],
          },
          'exports': {'pipelines': {'resolveSharePlay': {'description': 'mock share resolver'}}},
          'pipelines': {
            'resolveSharePlay': {
              'steps': [
                {
                  'op': 'http',
                  'method': 'GET',
                  'url': 'https://share.example/resolve',
                },
                {'op': 'jsonExtract', 'root': r'$', 'single': true},
              ],
            },
          },
          'pages': {'home': {'title': 'r', 'targets': ['mobile'], 'root': {'id': 'b', 'type': 'Box'}}},
        });

        ContributionRegistry.instance.registerDeepApp(mockResolverPkg);
        ContributionRegistry.instance.registerDeepApp(catPkg);
        ContributionRegistry.instance.registerDeepApp(tvboxPkg);

        NeutralWorkerRuntimeBridge.debugNodeRpcOverride = (req) async {
          switch (req['path']) {
            case '/home':
              return {
                'class': [
                  {'type_id': 'c1', 'type_name': '电影'}
                ],
                'list': [
                  {'vod_id': 'v1', 'vod_name': 'CatVod 样片', 'vod_pic': 'https://img.example/v1.jpg', 'vod_remarks': '4K'}
                ],
              };
            case '/detail':
              return {
                'list': [
                  {
                    'vod_id': 'v1',
                    'vod_name': 'CatVod 样片',
                    'vod_pic': 'https://img.example/v1.jpg',
                    'vod_content': '介绍',
                    'vod_play_from': r'夸克线路$$$直连线路',
                    'vod_play_url': r'正片$ep_share#预告$ep_direct$$$超清$https://cdn.example/direct.m3u8',
                  }
                ],
              };
            case '/play':
              return {'url': 'https://pan.quark.cn/s/share123', 'parse': 0};
            default:
              return const {};
          }
        };

        NeutralWorkerRuntimeBridge.debugPythonRunnerOverride = (payload) async {
          if (payload['method'] == 'detailContent') {
            return {
              'list': [
                {
                  'vod_id': 'py1',
                  'vod_name': 'Py 样片',
                  'vod_play_from': '默认线',
                  'vod_play_url': r'第1集$py_ep_1',
                }
              ],
            };
          }
          if (payload['method'] == 'playerContent') {
            return {'url': 'https://pan.quark.cn/s/pyshare', 'parse': 0};
          }
          return const {};
        };

        final pkgs = {
          catPkg.id: catPkg,
          tvboxPkg.id: tvboxPkg,
          mockResolverPkg.id: mockResolverPkg,
        };
        final exec = DslIsolateExecutor(
        appResolver: (id) async => pkgs[id],
        capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      );
        Future<({int status, String body, String finalUrl})> adapter(Map<String, dynamic> req) async {
          return (
            status: 200,
            body: jsonEncode({'url': 'https://cdn.quark.example/resolved_stream.mp4', 'provider': 'quark'}),
            finalUrl: req['url'].toString(),
          );
        }

        // 1. CatVod 工具包分类、$$$ 多线路解析及 /play 分享链转交 callRole('stream-resolver')
        final catCats = await exec.execute(catPkg, 'fetchCategories', const {
          'state': {'activeSourceId': 's1', 'dirPath': '/tmp/cat'},
        });
        expect((catCats.data as List).first['label'], '电影');

        final catDetail = await exec.execute(catPkg, 'fetchDetail', const {
          'route': {'sourceId': 's1', 'dirPath': '/tmp/cat', 'id': 'v1'},
        });
        final playlists = (catDetail.data['playlists'] as List).cast<Map>();
        expect(playlists.length, 2);
        expect((playlists.first['episodes'] as List).isNotEmpty, isTrue);

        final catPlay = await exec.execute(
          catPkg,
          'resolvePlay',
          const {
            'route': {'sourceId': 's1', 'dirPath': '/tmp/cat'},
            'item': {'flag': '夸克线路', 'url': 'ep_share'},
          },
          customHttpAdapter: adapter,
        );
        expect(catPlay.data['url'], 'https://cdn.quark.example/resolved_stream.mp4');

        // 2. TVBox 工具包 Python 详情拆分与 playerContent 分享链转交 callRole
        final pyDetail = await exec.execute(tvboxPkg, 'pythonDetail', const {
          'params': {
            'pyPath': '/tmp/sp.py',
            'args': [
              ['py1']
            ]
          },
        });
        expect((pyDetail.data['playlists'] as List).length, 1);

        final pyPlay = await exec.execute(
          tvboxPkg,
          'pythonPlay',
          const {
            'params': {
              'pyPath': '/tmp/sp.py',
              'args': ['默认线', 'py_ep_1', []],
            },
          },
          customHttpAdapter: adapter,
        );
        expect(pyPlay.data['url'], 'https://cdn.quark.example/resolved_stream.mp4');

        final jarCheck = await exec.execute(tvboxPkg, 'checkJarRuntime', const {});
        expect((jarCheck.data as Map)['supported'], Platform.isAndroid);
      } finally {
        NeutralWorkerRuntimeBridge.debugNodeRpcOverride = null;
        NeutralWorkerRuntimeBridge.debugPythonRunnerOverride = null;
        ContributionRegistry.instance.resetAllForTest();
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    });
  });
}
