import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_interop_helper.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_credential_sync_helper.dart';
import 'package:deepcloud_mobile/core/engine/python/pyspider_base_spider_source.dart';
import 'package:deepcloud_mobile/core/engine/python/pyspider_daemon_source.dart';
import 'package:deepcloud_mobile/core/engine/python/pyspider_embedded_script.dart';
import 'package:deepcloud_mobile/core/player/hls_remux_helper.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_detail_enrichment_service.dart';
import 'package:deepcloud_mobile/core/toolkits/local_credential_vault_service.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_browser_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_resolver.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_worker_runtime_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_toolkit_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_app_host_page.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_and_episodes.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('影客全链路网盘认证打通验证', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yingke_auth_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      LocalCredentialVaultService.resetForTest();
      NeutralWorkerRuntimeBridge.debugAndroidJarInvokeOverride = null;
      NeutralWorkerRuntimeBridge.debugPythonRunnerOverride = null;
      DslEpisodePlayResolver.debugResolveOverride = null;
      DslEpisodePlayResolver.debugBareNetdiskResolverOverride = null;
    });

    tearDown(() async {
      NeutralWorkerRuntimeBridge.debugAndroidJarInvokeOverride = null;
      NeutralWorkerRuntimeBridge.debugPythonRunnerOverride = null;
      DslEpisodePlayResolver.debugResolveOverride = null;
      DslEpisodePlayResolver.debugBareNetdiskResolverOverride = null;
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('CatVod wexfnwconfig.json 非覆盖同步、保留手工配置并支持更新与登出清理', () async {
      final catDir = Directory(p.join(tempDir.path, 'cat_src'));
      final dataDir = Directory(p.join(catDir.path, 'data'));
      await dataDir.create(recursive: true);
      final cfgFile = File(p.join(dataDir.path, 'wexfnwconfig.json'));

      // 预设用户原有站点配置和手工填写的百度 cookie（未被宿主托管）
      await cfgFile.writeAsString(jsonEncode({
        'config': {
          'sites': {'list': []}
        },
        'pan': {
          'thunder': {'config': '{"deviceId":"d1"}'},
          'baidu': {'cookie': 'MANUAL_BDUSS'},
        },
      }));

      final digest1 = await CatVodCredentialSyncHelper.syncCredentialsToDir(
        catDir.path,
        accountsOverride: {
          'quark': const NetdiskAccountRecord(
              provider: 'quark', cookie: '__puus=qk_v1'),
          'baidu': const NetdiskAccountRecord(
              provider: 'baidu', cookie: 'BDUSS=host_bd'),
          'uc': const NetdiskAccountRecord(
              provider: 'uc', cookie: '__puus=uc_v1'),
        },
      );
      expect(digest1, contains('pan.quark.cookie=__puus=qk_v1'));

      final afterFirst =
          jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
      expect(afterFirst['config']['sites']['list'], isEmpty);
      expect(afterFirst['pan']['thunder']['config'], '{"deviceId":"d1"}');
      expect(afterFirst['pan']['quark']['cookie'], '__puus=qk_v1');
      expect(afterFirst['pan']['uc']['cookie'], '__puus=uc_v1');
      // 手工填写的非托管字段不得被覆盖
      expect(afterFirst['pan']['baidu']['cookie'], 'MANUAL_BDUSS');

      // 切换夸克账号并登出 UC：应更新托管 quark、清理托管 uc，同时保留手工 baidu
      final digest2 = await CatVodCredentialSyncHelper.syncCredentialsToDir(
        catDir.path,
        accountsOverride: {
          'quark': const NetdiskAccountRecord(
              provider: 'quark', cookie: '__puus=qk_v2'),
        },
      );
      expect(digest2, isNot(digest1));

      final afterSecond =
          jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
      expect(afterSecond['pan']['quark']['cookie'], '__puus=qk_v2');
      expect((afterSecond['pan']['uc'] as Map).containsKey('cookie'), isFalse);
      expect(afterSecond['pan']['baidu']['cookie'], 'MANUAL_BDUSS');
    });

    test('NetdiskAccountStore.buildMergedTvboxExtend 合并本机凭据且不破坏存量云盘君简存储',
        () async {
      await AppDatabase.instance.putVar('云盘君.简@searchMode', '1');
      await AppDatabase.instance
          .putVar('Quark.简@quarkCookie', 'legacy_quark_cookie');

      await NetdiskAccountStore.saveAccount(
          'quark', '__puus=new_qk; Video-Auth=v1');
      LocalCredentialVaultService.registerRules('netdisk', [
        {
          'key': 'custom_drive',
          'title': '自定义盘',
          'extendKeys': ['custom_token'],
        },
      ]);
      await LocalCredentialVaultService.saveSecret(
          'netdisk', 'custom_drive', 'tok_custom_99');

      final merged = await NetdiskAccountStore.buildMergedTvboxExtend(
          '{"quarkCookie":"keep_explicit"}');
      final map = jsonDecode(merged) as Map<String, dynamic>;
      expect(map['quarkCookie'], 'keep_explicit');
      expect(map['quark_cookie'], '__puus=new_qk; Video-Auth=v1');
      expect(map['custom_token'], 'tok_custom_99');

      final filledPlaceholder =
          await NetdiskAccountStore.buildMergedTvboxExtend(
        '{"quark_cookie":"", "quarkCookie":"keep_explicit"}',
      );
      final filledMap = jsonDecode(filledPlaceholder) as Map<String, dynamic>;
      expect(filledMap['quark_cookie'], '__puus=new_qk; Video-Auth=v1');
      expect(filledMap['quarkCookie'], 'keep_explicit');

      await NetdiskAccountStore.saveAccount('uc', '__puus=uc_private');
      final isolated =
          jsonDecode(await NetdiskAccountStore.buildMergedTvboxExtend(
        '',
        providerHint: '夸克 TVBox 源',
      )) as Map<String, dynamic>;
      expect(isolated['quark_cookie'], '__puus=new_qk; Video-Auth=v1');
      expect(isolated.containsKey('uc_cookie'), isFalse);
      final playUrlProvider = NetdiskShareResolver.detectProvider(
        'https://pan.quark.cn/s/testShareId',
      );
      expect(playUrlProvider, 'quark');
      final playStageExt = jsonDecode(
        await NetdiskAccountStore.buildMergedTvboxExtend(
          '',
          providerHint: playUrlProvider!,
        ),
      ) as Map<String, dynamic>;
      expect(playStageExt['quark_cookie'], '__puus=new_qk; Video-Auth=v1');
      expect(playStageExt.containsKey('uc_cookie'), isFalse);
      expect(
        await NetdiskAccountStore.buildMergedTvboxExtend('opaque-extension',
            providerHint: 'quark'),
        'opaque-extension',
      );
      expect(
          NetdiskAccountStore.providerFromAuthDiagnostic(
              '[quark](auth) Cookie missing'),
          'quark');
      expect(
          NetdiskAccountStore.providerFromAuthDiagnostic(
              'playback failed without provider details'),
          isNull);
      final toastUrlDiagnostic = NeutralWorkerRuntimeBridge.diagnosticText({
        'url': 'toast://[quark](auth) 还没有配置夸克 Cookie',
      });
      expect(NetdiskAccountStore.providerFromAuthDiagnostic(toastUrlDiagnostic),
          'quark');
      final nestedToastDiagnostic = NeutralWorkerRuntimeBridge.diagnosticText({
        'data': [
          {'result': '{"url":"toast://[quark](auth) 还没有配置夸克 Cookie"}'},
        ],
      });
      expect(
          NetdiskAccountStore.providerFromAuthDiagnostic(nestedToastDiagnostic),
          'quark');
      final diagnosticRetryExt =
          jsonDecode(await NetdiskAccountStore.buildMergedTvboxExtend(
        '',
        providerHint: NetdiskAccountStore.providerFromAuthDiagnostic(
            '[quark](auth) Cookie missing')!,
      )) as Map<String, dynamic>;
      expect(
          diagnosticRetryExt['quark_cookie'], '__puus=new_qk; Video-Auth=v1');
      expect(diagnosticRetryExt.containsKey('uc_cookie'), isFalse);
      final jarExt =
          jsonDecode(await NeutralWorkerRuntimeBridge.buildTvboxJarExtend({
        'method': 'playerContent',
        'ext': '',
        'args': ['线路', 'https://pan.quark.cn/s/shareId', []],
      })) as Map<String, dynamic>;
      expect(jarExt['quark_cookie'], '__puus=new_qk; Video-Auth=v1');
      expect(jarExt.containsKey('uc_cookie'), isFalse);
      final opaqueJarRetryExt =
          jsonDecode(await NeutralWorkerRuntimeBridge.buildTvboxJarExtend({
        'method': 'playerContent',
        'ext': '',
        'args': ['线路', 'opaque_episode_id', []],
      }, providerOverride: 'quark')) as Map<String, dynamic>;
      expect(opaqueJarRetryExt['quark_cookie'], '__puus=new_qk; Video-Auth=v1');

      // 存量规则存储保持原样不受影响
      expect(await AppDatabase.instance.getVar('云盘君.简@searchMode'), '1');
      expect(await AppDatabase.instance.getVar('Quark.简@quarkCookie'),
          'legacy_quark_cookie');
    });

    test('DslEpisodePlayResolver 识别 push:// 分享链并在管线输出分享链时自动兜底解析', () async {
      expect(
        NetdiskShareResolver.stripPushScheme(
            'push://https://pan.quark.cn/s/2da98587ebf8?pwd=1234'),
        'https://pan.quark.cn/s/2da98587ebf8?pwd=1234',
      );
      expect(
        DslEpisodePlayResolver.isBareNetdiskShareUrl(
            'push://https://pan.quark.cn/s/2da98587ebf8'),
        isTrue,
      );

      DslEpisodePlayResolver.debugResolveOverride = ({
        required String appId,
        required String pipelineName,
        required Map<String, dynamic> scope,
        bool bypassCache = true,
      }) async =>
          {'url': 'push://https://pan.quark.cn/s/2da98587ebf8'};

      DslEpisodePlayResolver.debugBareNetdiskResolverOverride =
          (rawUrl) async => {
                'url': 'https://cdn.quark.cn/video.mp4',
                'headers': {
                  'Referer': 'https://pan.quark.cn/',
                  'Cookie': '__puus=ok'
                },
              };

      final resolved = await DslEpisodePlayResolver.resolveEntries(
        const HikerPlaybackEntry(label: '线路1', url: 'ep_token_1'),
        pageParams: const {
          '__dslAppId': 'biecuile-shell-template',
          '__dslResolvePlayPipeline': 'resolvePlay',
        },
      );
      expect(resolved.length, 1);
      expect(resolved.first.url, 'https://cdn.quark.cn/video.mp4');
      expect(resolved.first.headers['Cookie'], '__puus=ok');
    });

    test('PySpiderDaemonSource 同一实例在 extend 变更后自动触发 init/setExtendInfo 热刷新',
        () async {
      final rtDir = Directory(p.join(tempDir.path, 'py_rt'));
      final baseDir = Directory(p.join(rtDir.path, 'base'));
      await baseDir.create(recursive: true);
      await File(p.join(baseDir.path, 'spider.py'))
          .writeAsString(PySpiderBaseSpiderSource.source);
      await File(p.join(baseDir.path, '__init__.py'))
          .writeAsString('from .spider import Spider, BaseSpider\n');
      await File(p.join(rtDir.path, 'pyspider_entry.py'))
          .writeAsString(PySpiderEmbeddedScript.entrySource);
      await File(p.join(rtDir.path, 'pyspider_daemon.py'))
          .writeAsString(PySpiderDaemonSource.source);

      final spiderPy = File(p.join(tempDir.path, 'demo_spider.py'));
      await spiderPy.writeAsString('''
import json
from base.spider import Spider as BaseSpider

class Spider(BaseSpider):
    def init(self, extend=""):
        self.extend = extend
        try:
            self.cfg = json.loads(extend) if str(extend).strip().startswith("{") else {}
        except Exception:
            self.cfg = {}
    def playerContent(self, flag, id, vipFlags):
        return {"parse": 0, "url": "https://cdn.example.com/" + self.cfg.get("quark_cookie", "none")}
''');

      // 直接验证 daemon 脚本的 _get_spider 热刷新逻辑（若本机存在 python）
      final pyCheck = await Process.run('python', ['--version'],
          runInShell: Platform.isWindows);
      if (pyCheck.exitCode != 0) return;

      final testRunner = File(p.join(tempDir.path, 'verify_daemon.py'));
      await testRunner.writeAsString('''
import sys, json
sys.path.insert(0, r"${rtDir.path}")
import pyspider_daemon as d
r1 = d._call_op({"pyPath": r"${spiderPy.path}", "method": "playerContent", "args": ["q", "1", []], "extend": "{}"})
r2 = d._call_op({"pyPath": r"${spiderPy.path}", "method": "playerContent", "args": ["q", "1", []], "extend": json.dumps({"quark_cookie": "__puus=fresh"})})
sys.__stdout__.write(json.dumps({"r1": r1["url"], "r2": r2["url"]}))
sys.__stdout__.flush()
''');
      final res = await Process.run('python', [testRunner.path],
          workingDirectory: rtDir.path, runInShell: Platform.isWindows);
      expect(res.exitCode, 0, reason: 'stderr: ${res.stderr}');
      final out =
          jsonDecode(res.stdout.toString().trim()) as Map<String, dynamic>;
      expect(out['r1'], 'https://cdn.example.com/none');
      expect(out['r2'], 'https://cdn.example.com/__puus=fresh');
    });

    test(
        'Android JAR 桥接按提供方透传 driveCredentials、诊断重试触发 resetInstance 且冷启动预热流代理缓存',
        () async {
      await NetdiskAccountStore.saveAccount(
          'quark', '__puus=qk_mobile_v1; Video-Auth=va1');
      await NetdiskAccountStore.saveAccount('uc', '__puus=uc_mobile_only');

      final calls = <Map<String, dynamic>>[];
      NeutralWorkerRuntimeBridge.debugAndroidJarInvokeOverride = (req) async {
        calls.add(Map<String, dynamic>.from(req));
        if (calls.length == 1) {
          return {
            'ok': true,
            'data': jsonEncode(
                {'url': 'toast://[quark](auth) 还没有配置夸克 Cookie'}),
          };
        }
        return {
          'ok': true,
          'data': jsonEncode({'url': 'https://dl-pc.drive.quark.cn/v.mp4'}),
        };
      };

      final opaqueRes = await NeutralWorkerRuntimeBridge.executeAndroidJarBridge({
        'action': 'invoke',
        'jarPath': '/data/local/spider.jar',
        'className': 'csp_Wogg',
        'method': 'playerContent',
        'ext': '',
        'args': ['夸克原画', 'opaque_ep_123', []],
      });
      expect(calls.length, 2);
      expect(calls[0]['driveCredentials'], isEmpty);
      expect(calls[0]['resetInstance'], isFalse);
      expect(calls[1]['resetInstance'], isTrue);
      expect(calls[1]['driveCredentials'],
          {'quark': '__puus=qk_mobile_v1; Video-Auth=va1'});
      expect(
          (calls[1]['driveCredentials'] as Map).containsKey('uc'), isFalse);
      expect('${opaqueRes['data']}', contains('dl-pc.drive.quark.cn'));

      calls.clear();
      await NeutralWorkerRuntimeBridge.executeAndroidJarBridge({
        'action': 'invoke',
        'jarPath': '/data/local/spider.jar',
        'className': 'csp_Share',
        'method': 'playerContent',
        'ext': '',
        'args': ['线路', 'https://pan.quark.cn/s/shareAbc', []],
      });
      expect(calls.length, 1);
      expect(calls[0]['resetInstance'], isFalse);
      expect(calls[0]['driveCredentials'],
          {'quark': '__puus=qk_mobile_v1; Video-Auth=va1'});

      final pyCalls = <Map<String, dynamic>>[];
      NeutralWorkerRuntimeBridge.debugPythonRunnerOverride = (req) async {
        pyCalls.add(Map<String, dynamic>.from(req));
        if (pyCalls.length == 1) {
          return {'url': 'toast://[quark](auth) 还没有配置夸克 Cookie'};
        }
        return {'url': 'https://cdn.example.com/ok.mp4'};
      };
      final pyRes = await NeutralWorkerRuntimeBridge.executePythonSpider({
        'action': 'invoke',
        'pyPath': 'generic_spider.py',
        'method': 'playerContent',
        'args': ['线路', 'opaque_id', []],
        'extend': '',
      });
      expect(pyCalls.length, 2);
      final retryExt = jsonDecode('${pyCalls[1]['extend']}') as Map;
      expect(retryExt['quark_cookie'], '__puus=qk_mobile_v1; Video-Auth=va1');
      expect(retryExt.containsKey('uc_cookie'), isFalse);
      expect(pyRes['url'], 'https://cdn.example.com/ok.mp4');

      await NetdiskAccountStore.ensureLoaded();
      final streamHeaders = NetdiskAccountStore.matchCloudStreamHeadersSync(
          'https://dl-pc.drive.quark.cn/video.mp4');
      expect(streamHeaders['Cookie'], '__puus=qk_mobile_v1; Video-Auth=va1');
      expect(streamHeaders['Referer'], 'https://pan.quark.cn/');
    });

    testWidgets('云盘君.简跨规则打开 Quark.简 DeepApp 时映射 realurl/sharePwd 并接管跳转',
        (tester) async {
      final loyRule = HikerRule(
          id: 'comic:rule-loydgik', title: '云盘君.简', url: 'hiker://empty');
      final quarkPkgJson = jsonEncode({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {
          'id': 'quark-admin-test',
          'name': 'Quark.简',
          'version': 1,
          'entryPage': 'shareBrowser'
        },
        'pages': {
          'shareBrowser': {
            'title': r'${route.title}',
            'root': {'id': 'r1', 'type': 'Page', 'children': []},
          },
        },
      });
      final quarkRule = HikerRule(
        id: 'rule_quark_test',
        title: 'Quark.简',
        url: 'deepapp://quark-admin-test',
        type: 'deep_app',
        sourceJson: quarkPkgJson,
      );
      await tester.runAsync(() async {
        await AppDatabase.instance.insertOrUpdateRule(loyRule);
        await AppDatabase.instance.insertOrUpdateRule(quarkRule);
      });

      const url =
          'hiker://page/quarkList?rule=Quark.简&realurl=https%3A%2F%2Fpan.quark.cn%2Fs%2F2da98587ebf8&sharePwd=8899';
      final params = DslHikerInteropHelper.buildDeepAppRouteParamsFromHikerUrl(
          url,
          fallbackTitle: '夸克网盘');
      expect(params['url'], 'https://pan.quark.cn/s/2da98587ebf8');
      expect(params['pwd'], '8899');
      expect(params['title'], '夸克网盘');

      bool forwarded = false;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final res = await DslHikerInteropHelper.resolveSubpageTarget(
                  ctx,
                  fallbackRule: loyRule,
                  subpageUrl: url,
                  cleanPath: 'quarkList',
                  fallbackTitle: '夸克网盘',
                );
                forwarded = res.forwardedToDeepApp;
              },
              child: const Text('open_quark'),
            ),
          ),
        ),
      ));

      await tester.runAsync(() async {
        await tester.tap(find.text('open_quark'));
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(forwarded, isTrue);
      expect(find.byType(DeepAppHostPage), findsOneWidget);
      final hostWidget =
          tester.widget<DeepAppHostPage>(find.byType(DeepAppHostPage));
      expect(hostWidget.initialPage, 'shareBrowser');
      expect(
          hostWidget.routeParams['url'], 'https://pan.quark.cn/s/2da98587ebf8');
      expect(hostWidget.routeParams['pwd'], '8899');
      // 显式清空路由树再关闭测试数据库，避免 DeepAppHostPage 在 tearDown 后残留回调
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    test(
        'NetdiskShareBrowserHelper 缺省或过期 stoken 时自动重配 share_fid_token 并兼容伪装大体积 mp3 剧集',
        () async {
      await NetdiskAccountStore.saveAccount('quark', '__puus=ok_quark_cookie');
      var tokenCallCount = 0;
      var saveAttempts = 0;
      final deletedFids = <String>[];
      final dio = Dio();
      dio.httpClientAdapter = _QuarkMockAdapter((opts) async {
        final uri = opts.uri.toString();
        if (uri.contains('/share/sharepage/token')) {
          tokenCallCount++;
          return {
            'data': {'stoken': 'fresh_stk_$tokenCallCount', 'title': '凡人修仙传'}
          };
        }
        if (uri.contains('/share/sharepage/detail')) {
          final stk = opts.queryParameters['stoken'] ?? '';
          return {
            'data': {
              'list': [
                {
                  'fid': 'fid_180',
                  'dir': false,
                  'category': 2,
                  'file_name': 'E180.mp3',
                  'size': 702 * 1024 * 1024,
                  'share_fid_token': 'pair_${stk}_fid180',
                },
              ],
            },
          };
        }
        if (uri.contains('/file/download')) {
          final data = opts.data as Map;
          final fids = List<String>.from(data['fids'] as List);
          if (fids.contains('saved_180')) {
            return {
              'data': [
                {'download_url': 'https://dl-pc.drive.quark.cn/E180.mp3'}
              ],
            };
          }
          return {'status': 41001, 'message': 'file not found [fid_180]'};
        }
        if (uri.contains('/share/sharepage/save')) {
          saveAttempts++;
          final data = opts.data as Map;
          final stk = '${data['stoken'] ?? ''}';
          final fTok =
              (data['fid_token_list'] as List?)?.first.toString() ?? '';
          if (fTok != 'pair_${stk}_fid180') {
            return {
              'status': 41008,
              'message': '转存文件token校验异常[fid_180 token校验异常]'
            };
          }
          return {
            'data': {'task_id': 'tk_180'}
          };
        }
        if (uri.contains('/task')) {
          return {
            'data': {
              'status': 2,
              'save_as': {
                'save_as_top_fids': ['saved_180']
              }
            }
          };
        }
        if (uri.contains('/file/delete')) {
          deletedFids.addAll(
              ((opts.data as Map)['filelist'] as List).map((e) => '$e'));
          return {'status': 0};
        }
        return {};
      });

      // 1) 未传 stoken 且传入旧的失效 shareFidToken，应自动刷新配对后转存并提取直链，不再回落报错
      final res = await NetdiskShareBrowserHelper.resolveFilePlay(
        'https://pan.quark.cn/s/2da98587ebf8',
        dio,
        fid: 'fid_180',
        shareFidToken: 'stale_old_token',
        pdirFid: '0',
      );
      expect('${res['error'] ?? ''}', isEmpty);
      expect(res['url'], startsWith('https://dl-pc.drive.quark.cn/E180.mp3'));
      expect(res['url'], contains('#fastPlayMode##threads=8#'));
      expect(deletedFids, ['saved_180']);
      expect(saveAttempts, 1);

      // 2) 若 caller 传了一个已过期 stoken 并首次遭遇 token校验异常，应自动刷新 stoken + token 后二次重试成功
      final resRetry = await NetdiskShareBrowserHelper.resolveFilePlay(
        'https://pan.quark.cn/s/2da98587ebf8',
        dio,
        fid: 'fid_180',
        shareFidToken: 'expired_ft',
        stoken: 'expired_stk',
        pdirFid: '0',
      );
      expect('${resRetry['error'] ?? ''}', isEmpty);
      expect(
          resRetry['url'], startsWith('https://dl-pc.drive.quark.cn/E180.mp3'));
      expect(resRetry['url'], contains('#fastPlayMode##threads=8#'));

      // 3) flattenEpisodes 应纳入大体积 .mp3 并保留 pdirFid 与 stoken
      final flattened = await NetdiskShareBrowserHelper.flattenEpisodes(
          'https://pan.quark.cn/s/2da98587ebf8', dio);
      final playlists = flattened['playlists'] as List;
      expect(playlists, isNotEmpty);
      final ep0 = (playlists.first['episodes'] as List).first as Map;
      expect(ep0['rawName'], 'E180.mp3');
      expect(ep0['pdirFid'], '0');
      expect('${ep0['stoken']}', startsWith('fresh_stk_'));

      // 4) quark-admin 规则契约检查：shareBrowser 与 episodes 均透传 stoken 与 pdirFid
      final ruleFile = File(p.join('..', 'deepcloud-rules', 'rules', 'video',
          'quark-admin', 'rule.json'));
      if (await ruleFile.exists()) {
        final ruleJson = await ruleFile.readAsString();
        expect(ruleJson, contains('"stoken": "\${item.stoken}"'));
        expect(ruleJson, contains('"pdirFid": "\${item.pdirFid}"'));
      }
    });

    test(
        'HlsRemuxHelper 对夸克/UC CDN 412 剥离 Referer 并切换 LogStatistic 重试成功；TMDB 超时安全兜底与标题清洗',
        () async {
      final hdrs = <String, String>{
        'Cookie': '__puus=abc',
        'Referer': 'https://pan.quark.cn/',
        'User-Agent': 'Mozilla/5.0 Chrome/124',
      };
      var calls = 0;
      var discarded = 0;
      final resStatus = await HlsRemuxHelper.openWithQuark412Fallback<int>(
        targetUri: Uri.parse('https://dl-pc-zb.drive.quark.cn/file.mp3'),
        requestHeaders: hdrs,
        open: () async {
          calls++;
          return calls == 1 ? 412 : 200;
        },
        statusCodeOf: (code) => code,
        discard: (_) => discarded++,
      );
      expect(resStatus, 200);
      expect(calls, 2);
      expect(discarded, 1);
      expect(hdrs.containsKey('Referer'), isFalse);
      expect(hdrs['User-Agent'], 'LogStatistic');

      expect(
          TmdbToolkitService.parseMediaFilename('《九门》全24集 夸克网盘').title, '九门');
      expect(TmdbToolkitService.parseMediaFilename('九门（臻彩）').title, '九门');

      await TmdbToolkitService.saveConfig(
          const TmdbConfig(apiKey: 'fake_key_test'));
      final dioFail = Dio();
      dioFail.httpClientAdapter = _ErrorMockAdapter();
      final detailOut = await DslDetailEnrichmentService.enrichDetailWithTmdb(
        dioFail,
        {'title': '九门', 'playlists': const []},
      );
      expect(detailOut['title'], '九门');

      final yunshenFile = File(p.join('..', 'deepcloud-rules', 'rules', 'comic',
          'rule-yunshen', 'rule.json'));
      if (await yunshenFile.exists()) {
        final ys = await yunshenFile.readAsString();
        expect(ys, contains('即使 0 集也保留片名与摘要'));
        expect(ys, contains('"pdirFid": "\${item.pdirFid}"'));
      }
    });

    testWidgets('DslEpisodeMatrixCard 加载结束后为空列表时显示空态提示而非无限转圈', (tester) async {
      const dummyNode =
          DeepNodeDefinition(id: 'ep-mat', type: 'EpisodeMatrix', props: {});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslEpisodeMatrixCard(
              node: dummyNode,
              playlists: const [],
              isLoading: false,
              onTrigger: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      expect(find.textContaining('暂未扫描到可播放剧集'), findsOneWidget);
      expect(find.text('正在加载剧集...'), findsNothing);
    });
  });
}

class _ErrorMockAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    throw DioException.connectionTimeout(
        requestOptions: options, timeout: const Duration(seconds: 1));
  }

  @override
  void close({bool force = false}) {}
}

class _QuarkMockAdapter implements HttpClientAdapter {
  _QuarkMockAdapter(this.handler);
  final Future<Map<String, dynamic>> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final map = await handler(options);
    return ResponseBody.fromString(
      jsonEncode(map),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType]
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
