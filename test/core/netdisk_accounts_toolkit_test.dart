import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/builtin_toolkit_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/local_credential_vault_service.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_resolver.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_preview_page.dart';
import 'package:deepcloud_mobile/presentation/toolkits/netdisk_account_login_sheet.dart';

class _MockDioAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _MockDioAdapter(this.handler);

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

Map<String, dynamic> _loadToolRuleJson(String slug) {
  final candidates = [
    p.join('..', 'deepcloud-rules', 'rules', 'tool', slug, 'rule.json'),
    p.join('deepcloud-rules', 'rules', 'tool', slug, 'rule.json'),
  ];
  final file = candidates.map(File.new).firstWhere((f) => f.existsSync());
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

Future<DeepAppPackage> _installToolRule(String slug) async {
  final json = _loadToolRuleJson(slug);
  await DslAppRepository.saveRawPackageJson(json);
  return DeepAppPackage.fromJson(json);
}

ResponseBody _jsonBody(Map<String, dynamic> map) => ResponseBody.fromString(
      jsonEncode(map),
      200,
      headers: {Headers.contentTypeHeader: ['application/json']},
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('网盘账号小程序 (toolkit-netdisk-accounts) 与影客引入集成', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      HybridCookieBridge.instance.clear();
      LocalCredentialVaultService.resetForTest();
      tempDir = await Directory.systemTemp.createTemp('nd_acct_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'nd_test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('BuiltinToolkitRegistry 不内置硬编码包，安装 rule.json 后 DslAppRepository 可解析 toolkit-netdisk-accounts', () async {
      expect(BuiltinToolkitRegistry.findById('toolkit-netdisk-accounts'), isNull);
      expect(await DslAppRepository.resolveAppById('toolkit-netdisk-accounts'), isNull);

      final installed = await _installToolRule('toolkit-netdisk-accounts');
      expect(installed.name, '网盘服务');
      expect(installed.version, 3);
      expect(installed.exports['pipelines'], isA<Map>());

      final resolved = await DslAppRepository.resolveAppById('toolkit-netdisk-accounts');
      expect(resolved?.id, 'toolkit-netdisk-accounts');
      expect(resolved?.version, 3);
    });

    test('NetdiskAccountStore 本机保存/清除凭据、TVBox extend 非覆盖注入与流媒体请求头匹配', () async {
      final initial = await NetdiskAccountStore.getStatusesMap();
      expect(initial['summaryText'], '未登录');
      expect(initial['quark']['statusText'], '未登录');
      expect(initial['uc']['statusText'], '未登录');
      expect(initial['baidu']['statusText'], '未登录');

      await NetdiskAccountStore.saveAccount('quark', '__puus=abc123; Video-Auth=xyz', accountName: '主号');
      await NetdiskAccountStore.saveAccount('baidu', 'BDUSS=bd999; STOKEN=st111');

      final updated = await NetdiskAccountStore.getStatusesMap();
      expect(updated['summaryText'], '已登录 2/8');
      expect(updated['quark']['loggedIn'], isTrue);
      expect(updated['quark']['statusText'], '已登录 · 主号');
      expect(updated['baidu']['loggedIn'], isTrue);
      expect(updated['uc']['loggedIn'], isFalse);

      expect(HybridCookieBridge.instance.getCookie('pan.quark.cn'), contains('__puus=abc123'));
      expect(HybridCookieBridge.instance.getCookie('pan.baidu.com'), contains('BDUSS=bd999'));

      final mergedExt = await NetdiskAccountStore.buildTvboxExtend('{"quark_cookie":"explicit_keep","custom":1}');
      final extMap = jsonDecode(mergedExt) as Map<String, dynamic>;
      expect(extMap['quark_cookie'], 'explicit_keep');
      expect(extMap['baidu_cookie'], 'BDUSS=bd999; STOKEN=st111');
      expect(extMap['custom'], 1);

      final quarkHdrs = NetdiskAccountStore.matchCloudStreamHeadersSync('https://dl-pc.drive.quark.cn/file.mp4');
      expect(quarkHdrs['Referer'], 'https://pan.quark.cn/');
      expect(quarkHdrs['Cookie'], contains('__puus=abc123'));

      await NetdiskAccountStore.clearAccount('quark');
      final afterLogout = await NetdiskAccountStore.getStatusesMap();
      expect(afterLogout['quark']['loggedIn'], isFalse);
      expect(afterLogout['summaryText'], '已登录 1/8');
    });

    test('NetdiskShareResolver 未登录时提示登录，已登录时解析夸克分享直链', () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockDioAdapter((opts) async {
        final u = opts.uri.toString();
        if (u.contains('/share/sharepage/token')) {
          return _jsonBody({'data': {'stoken': 'stk_1'}});
        }
        if (u.contains('/share/sharepage/detail')) {
          return _jsonBody({
            'data': {
              'list': [
                {'fid': 'fid_99', 'dir': false, 'share_fid_token': 'ft_99', 'file_name': 'demo.mp4'}
              ]
            }
          });
        }
        if (u.contains('/file/download')) {
          return _jsonBody({
            'data': [
              {'download_url': 'https://dl-pc.drive.quark.cn/demo.mp4'}
            ]
          });
        }
        return _jsonBody({});
      });

      final noLogin = await NetdiskShareResolver.resolveSharePlay('https://pan.quark.cn/s/abc123?pwd=1234', dio);
      expect(noLogin['needLogin'], isTrue);
      expect(noLogin['provider'], 'quark');
      expect('${noLogin['error']}', contains('夸克网盘'));

      await NetdiskAccountStore.saveAccount('quark', '__puus=ok_cookie');
      final ok = await NetdiskShareResolver.resolveSharePlay('https://pan.quark.cn/s/abc123?pwd=1234', dio);
      expect('${ok['url']}', startsWith('https://dl-pc.drive.quark.cn/demo.mp4@Cookie=__puus=ok_cookie'));
    });

    test('影客通过 callProvider 引入 toolkit-netdisk-accounts 并渲染网盘账号列表', () async {
      final pkg = await _installToolRule('toolkit-netdisk-accounts');
      final shellCaller = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'biecuile-shell-template', 'name': '影客', 'version': 1, 'entryPage': 'home'},
        'pipelines': {
          'loadNetdiskAccounts': {
            'steps': [
              {'op': 'callProvider', 'app': 'toolkit-netdisk-accounts', 'pipeline': 'getAccountStatuses'}
            ]
          }
        },
        'pages': {
          'home': {
            'title': '影客',
            'targets': ['desktop', 'mobile'],
            'root': pkg.pages['home']!.root.toJson(),
          }
        }
      });

      await NetdiskAccountStore.saveAccount('uc', '__puus=uc_token');
      final executor = DslIsolateExecutor(
        appResolver: DslAppRepository.resolveAppById,
        capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      );
      final out = await executor.execute(shellCaller, 'loadNetdiskAccounts', {});
      expect(out.data['uc']['statusText'], '已登录');
      expect(out.data['quark']['statusText'], '未登录');
      expect(out.data['alipan']['statusText'], '未登录');
      expect(out.data['thunder']['statusText'], '未登录');
      expect(out.data['summaryText'], '已登录 1/8');
    });

    testWidgets('网盘账号小程序首页展示八大网盘条目与底部本机凭据说明', (tester) async {
      final pkg = DeepAppPackage.fromJson(_loadToolRuleJson('toolkit-netdisk-accounts'));
      final pageDef = pkg.pages['home']!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: pkg,
              root: pageDef.root,
              state: pageDef.state,
              form: const {},
              loading: false,
              onFormChanged: (_, __) {},
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('网盘服务'), findsWidgets);
      for (final title in ['夸克网盘', 'UC 网盘', '百度网盘', '阿里云盘', '迅雷云盘', '115 网盘', '天翼云盘', '123 云盘']) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('未登录'), findsNWidgets(8));
      expect(
        find.text('支持夸克、UC、百度、阿里云盘、迅雷、115、天翼、123 云盘登录，凭据仅保存在本机。'),
        findsOneWidget,
      );
    });

    test('支持迅雷/115/天翼/123网盘凭据存储、TVBox extend 注入、流媒体头匹配与分享检测', () async {
      expect(NetdiskAccountStore.normalizeProvider('迅雷'), 'thunder');
      expect(NetdiskAccountStore.normalizeProvider('115'), 'pan115');
      expect(NetdiskAccountStore.normalizeProvider('天翼'), 'tianyi');
      expect(NetdiskAccountStore.normalizeProvider('123pan'), 'pan123');
      expect(NetdiskAccountStore.hasValidAuthCookie('alipan', 'cna=visitor; foo=bar'), isFalse);
      expect(NetdiskAccountStore.hasValidAuthCookie('alipan', 'rt_valid_token_999'), isTrue);

      await NetdiskAccountStore.saveAccount('thunder', 'sessionid=xl_sid_1; userid=1001', accountName: '迅雷号');
      await NetdiskAccountStore.saveAccount('pan115', 'UID=u115; CID=c115; SEID=s115');
      await NetdiskAccountStore.saveAccount('tianyi', 'COOKIE_LOGIN_USER=ty_user_1; SESSIONKEY=sk_1');
      await NetdiskAccountStore.saveAccount('pan123', 'jwt_123pan_token_abc');

      final extMap = jsonDecode(await NetdiskAccountStore.buildTvboxExtend('{}')) as Map<String, dynamic>;
      expect(extMap['pan_thunder_cookie'], contains('sessionid=xl_sid_1'));
      expect(extMap['pan_115_cookie'], contains('UID=u115'));
      expect(extMap['tianyi_cookie'], contains('COOKIE_LOGIN_USER=ty_user_1'));
      expect(extMap['pan123_token'], 'jwt_123pan_token_abc');

      expect(NetdiskAccountStore.matchCloudStreamHeadersSync('https://down.sandai.net/video.mp4')['Cookie'], contains('xl_sid_1'));
      expect(NetdiskAccountStore.matchCloudStreamHeadersSync('https://cdn.115cdn.com/f.mp4')['Cookie'], contains('UID=u115'));
      expect(NetdiskAccountStore.matchCloudStreamHeadersSync('https://dl.ctyunxs.cn/v.mp4')['Cookie'], contains('COOKIE_LOGIN_USER=ty_user_1'));
      expect(NetdiskAccountStore.matchCloudStreamHeadersSync('https://dl.123pan.cn/a.mp4')['Authorization'], 'Bearer jwt_123pan_token_abc');

      expect(NetdiskShareResolver.detectProvider('https://pan.xunlei.com/s/VOa123'), 'thunder');
      expect(NetdiskShareResolver.detectProvider('https://115.com/s/sw123?password=ab12'), 'pan115');
      expect(NetdiskShareResolver.detectProvider('https://cloud.189.cn/t/Y7n123'), 'tianyi');
      expect(NetdiskShareResolver.detectProvider('https://www.123pan.com/s/demo-123'), 'pan123');

      final resolved115 = await NetdiskShareResolver.resolveSharePlay('https://115.com/s/sw123', Dio());
      expect(resolved115['provider'], 'pan115');
      expect('${resolved115['url']}', contains('Cookie=UID=u115'));

      await NetdiskAccountStore.clearAccount('thunder');
      final needLoginThunder = await NetdiskShareResolver.resolveSharePlay('https://pan.xunlei.com/s/VOa123', Dio());
      expect(needLoginThunder['needLogin'], isTrue);
      expect(needLoginThunder['provider'], 'thunder');
      expect('${needLoginThunder['error']}', contains('迅雷云盘'));
    });

    test('DslAppRepository 零内置兜底保留用户旧包，显式安装新版规则可平滑升级至 v3', () async {
      final staleV1 = {
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'toolkit-netdisk-accounts', 'name': '网盘账号', 'version': 1, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '网盘账号',
            'targets': ['mobile'],
            'root': {
              'id': 'legacy_col',
              'type': 'Column',
              'children': [
                {'id': 'legacy_txt', 'type': 'Text', 'props': {'text': '旧版三网盘占位'}}
              ],
            },
          },
        },
      };
      await DslAppRepository.saveRawPackageJson(staleV1);

      final kept = await DslAppRepository.resolveAppById('toolkit-netdisk-accounts');
      expect(kept?.version, 1);

      await _installToolRule('toolkit-netdisk-accounts');
      final upgraded = await DslAppRepository.resolveAppById('toolkit-netdisk-accounts');
      expect(upgraded?.version, 3);
    });

    testWidgets('DslEmbeddedPortalView 直接渲染外置加载的 toolkit-netdisk-accounts v3 八网盘', (tester) async {
      final v3Json = jsonEncode(_loadToolRuleJson('toolkit-netdisk-accounts'));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslEmbeddedPortalView(sourceJson: v3Json),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();

      expect(find.text('阿里云盘'), findsOneWidget);
      expect(find.text('迅雷云盘'), findsOneWidget);
      expect(find.text('115 网盘'), findsOneWidget);
    });

    testWidgets('NetdiskAccountLoginSheet 按supportsQrLogin展示扫码或网页登录主按钮', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  TextButton(
                    onPressed: () => NetdiskAccountLoginSheet.show(ctx, provider: 'alipan'),
                    child: const Text('open_alipan'),
                  ),
                  TextButton(
                    onPressed: () => NetdiskAccountLoginSheet.show(ctx, provider: 'thunder'),
                    child: const Text('open_thunder'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open_alipan'));
      await tester.pump();
      for (var i = 0; i < 25 && find.byType(AlertDialog).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('扫码登录'), findsOneWidget);
      expect(find.text('手动粘贴 Token'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.text('open_thunder'));
      await tester.pump();
      for (var i = 0; i < 25 && find.byType(AlertDialog).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('网页登录（官网扫码）'), findsOneWidget);
      expect(find.text('手动粘贴 Cookie / Token'), findsOneWidget);
      expect(find.text('扫码登录'), findsNothing);
    });

    testWidgets('影客 (biecuile-shell-template) 旧快照的设置页网盘分组自动扩展至八大网盘', (tester) async {
      final legacyYingke = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'biecuile-shell-template', 'name': '影客', 'version': 4, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '影客',
            'targets': ['mobile'],
            'state': {
              'netdiskAccounts': {
                'quark': {'loggedIn': false, 'statusText': '未登录'},
                'summaryText': '未登录',
              },
            },
            'root': {
              'id': 'settings_view',
              'type': 'Column',
              'children': [
                {
                  'id': 'set_row_netdisk_app',
                  'type': 'ListRow',
                  'props': {'title': '网盘账号小程序', 'subtitle': '旧文案'},
                },
                {
                  'id': 'settings_group_netdisk',
                  'type': 'ListGroup',
                  'children': [
                    {
                      'id': 'set_row_netdisk_quark',
                      'type': 'ListRow',
                      'props': {'title': '夸克网盘', 'trailing': '\${state.netdiskAccounts.quark.statusText}'},
                      'onClick': [
                        {'type': 'openHost', 'target': 'toolkitNetdiskAccount', 'provider': 'quark'}
                      ],
                    },
                  ],
                },
              ],
            },
          },
        },
      });

      final upgraded = BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(legacyYingke);
      final home = upgraded.pages['home']!;
      expect((home.state['netdiskAccounts'] as Map).containsKey('thunder'), isTrue);
      expect((home.state['netdiskAccounts'] as Map).containsKey('pan123'), isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: upgraded,
              root: home.root,
              state: home.state,
              form: const {},
              loading: false,
              onFormChanged: (_, __) {},
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final title in ['夸克网盘', '阿里云盘', '迅雷云盘', '115 网盘', '天翼云盘', '123 云盘']) {
        expect(find.text(title), findsOneWidget);
      }
    });

    test('HybridCookieBridge 与海阔变量可双向同步网盘凭据并过滤访客 Cookie', () async {
      // 1. 普通访客 Cookie 不应误触发登录态
      HybridCookieBridge.instance.saveCookie('pan.quark.cn', 'anon=1; cna=xyz');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect((await NetdiskAccountStore.getAccount('quark')).isLoggedIn, isFalse);

      // 2. 命中 __puus 鉴权字段后自动反向同步至 NetdiskAccountStore 与海阔变量
      HybridCookieBridge.instance.saveCookie('pan.quark.cn', '__puus=hiker_puus_888; cna=xyz');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final quark = await NetdiskAccountStore.getAccount('quark');
      expect(quark.isLoggedIn, isTrue);
      expect(quark.cookie, contains('__puus=hiker_puus_888'));
      expect(await AppDatabase.instance.getVar('quark_cookie'), contains('__puus=hiker_puus_888'));

      // 3. 海阔阿里令牌变量反向同步至阿里云盘账号
      await NetdiskAccountStore.syncFromHikerVar('ali_token', 'rt_from_hiker_999');
      expect(await NetdiskAccountStore.getCredential('alipan'), 'rt_from_hiker_999');

      // 4. 退出登录同步清理双侧存储
      await NetdiskAccountStore.clearAccount('quark');
      expect((await NetdiskAccountStore.getAccount('quark')).isLoggedIn, isFalse);
      expect(await AppDatabase.instance.getVar('quark_cookie'), '');
      expect(HybridCookieBridge.instance.getCookie('pan.quark.cn'), '');
    });

    test('toolkit-netdisk-accounts v3 声明式完成 localVault 动态注册、qrGenerate/qrPoll 轮询及凭据保存', () async {
      LocalCredentialVaultService.resetForTest();
      final pkg = await _installToolRule('toolkit-netdisk-accounts');
      expect(pkg.version, 3);
      expect(pkg.contributes['providers'], isA<List>());

      var pollCount = 0;
      final dio = Dio();
      dio.httpClientAdapter = _MockDioAdapter((opts) async {
        final u = opts.uri.toString();
        if (u.contains('qr.example/gen')) {
          return _jsonBody({'qrText': 'https://qr.example/scan?t=99', 'qrToken': 't_99'});
        }
        if (u.contains('qr.example/poll')) {
          pollCount++;
          final done = pollCount >= 2;
          return ResponseBody.fromString(
            jsonEncode({'state': done ? 'confirmed' : 'waiting', 'accountName': '白盒测试号'}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
              if (done) 'set-cookie': ['__puus=v3_qr_cookie_888; Path=/; HttpOnly'],
            },
          );
        }
        return _jsonBody({});
      });

      final exec = DslIsolateExecutor(
        dio: dio,
        capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      );
      final listRes = await exec.execute(pkg, 'listAccounts', const {});
      final rows = (listRes.data as List).cast<Map>();
      expect(rows.length, 8);
      expect(rows.any((r) => r['key'] == 'alipan' && r['loginHost'] == 'www.alipan.com'), isTrue);

      final qrGen = await exec.execute(pkg, 'qrGenerate', const {
        'params': {'generateUrl': 'https://qr.example/gen'},
      });
      expect(qrGen.data['qrText'], 'https://qr.example/scan?t=99');

      final actionExec = DslActionExecutor(pipelineExecutor: exec);
      var state = <String, dynamic>{};
      await actionExec.executeActions(
        actions: const [
          {
            'type': 'pollPipeline',
            'pipeline': 'qrPoll',
            'params': {'pollUrl': 'https://qr.example/poll'},
            'intervalMs': 15,
            'maxAttempts': 5,
            'until': r'${response.data.state}',
            'untilEquals': 'confirmed',
            'onComplete': [
              {
                'type': 'fetchPipeline',
                'pipeline': 'saveAccountCredential',
                'params': {
                  'provider': 'quark',
                  'cookie': r'${event.credential}',
                  'accountName': r'${event.accountName}',
                },
                'assignTo': 'state.statuses',
              },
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
      expect((state['statuses'] as Map)['quark']['statusText'], '已登录 · 白盒测试号');
      expect(await NetdiskAccountStore.getCredential('quark'), contains('__puus=v3_qr_cookie_888'));
    });

    testWidgets('影客 v7 通过 callRole + listProviders + 动态 ListGroup 渲染网盘账号与能力提供方清单', (tester) async {
      late DeepAppPackage yingkePkg;
      late List<Map> rows;
      late List<Map> caps;
      late Map<String, dynamic> capStatus;

      await tester.runAsync(() async {
        ContributionRegistry.instance.resetAllForTest();
        await _installToolRule('toolkit-netdisk-accounts');
        await _installToolRule('toolkit-tmdb-scraper');
        await _installToolRule('toolkit-series-tracker');
        await DslAppRepository.syncContributions();
        yingkePkg = DeepAppPackage.fromJson(_loadToolRuleJson('biecuile-shell-template'));

        final exec = DslIsolateExecutor(
          appResolver: DslAppRepository.resolveAppById,
          capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
        );
        final netdiskRowsRes = await exec.execute(yingkePkg, 'loadNetdiskRows', const {});
        rows = (netdiskRowsRes.data as List).cast<Map>();

        final capRes = await exec.execute(yingkePkg, 'loadCapabilityProviders', const {});
        caps = (capRes.data as List).cast<Map>();

        final stRes = await exec.execute(yingkePkg, 'loadCapabilityStatus', const {});
        capStatus = Map<String, dynamic>.from(stRes.data as Map);
      });

      expect(yingkePkg.version, greaterThanOrEqualTo(15));
      expect(rows.length, 8);
      expect(rows.any((r) => r['title'] == '阿里云盘'), isTrue);
      expect(caps.any((c) => c['providerId'] == 'toolkit-netdisk-accounts' && c['role'] == 'stream-resolver'), isTrue);
      expect(capStatus['hasNetdisk'], isTrue);

      final home = yingkePkg.pages['home']!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: yingkePkg,
              root: home.root,
              state: {
                ...home.state,
                'activeView': 'settings',
                'netdiskRows': rows,
                'capabilityProviders': caps,
                'capabilityStatus': capStatus,
              },
              form: const {},
              loading: false,
              onFormChanged: (_, __) {},
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();

      expect(find.text('网盘服务'), findsOneWidget);
      expect(find.text('能力组件与依赖插件'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: yingkePkg,
              root: home.root,
              state: {
                ...home.state,
                'activeView': 'capabilities',
                'netdiskRows': rows,
                'capabilityProviders': caps,
                'capabilityStatus': capStatus,
              },
              form: const {},
              loading: false,
              onFormChanged: (_, __) {},
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();

      expect(find.text('网盘服务与账号登录'), findsOneWidget);
      expect(find.textContaining('toolkit-netdisk-accounts'), findsWidgets);
      ContributionRegistry.instance.resetAllForTest();
    });
  });
}
