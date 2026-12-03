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
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/builtin_toolkit_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_resolver.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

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

    test('BuiltinToolkitRegistry 与 DslAppRepository 可解析 toolkit-netdisk-accounts', () async {
      final builtin = BuiltinToolkitRegistry.findById('toolkit-netdisk-accounts');
      expect(builtin, isNotNull);
      expect(builtin!.name, '网盘账号');
      expect(builtin.exports['pipelines'], isA<Map>());

      final resolved = await DslAppRepository.resolveAppById('toolkit-netdisk-accounts');
      expect(resolved?.id, 'toolkit-netdisk-accounts');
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
      expect(updated['summaryText'], '已登录 2/4');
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
      expect(afterLogout['summaryText'], '已登录 1/4');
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

    test('影客通过 callProvider 引入 toolkit-netdisk-accounts 并渲染三行网盘账号列表', () async {
      final pkg = BuiltinToolkitRegistry.findById('toolkit-netdisk-accounts')!;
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
      final executor = DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById);
      final out = await executor.execute(shellCaller, 'loadNetdiskAccounts', {});
      expect(out.data['uc']['statusText'], '已登录');
      expect(out.data['quark']['statusText'], '未登录');
      expect(out.data['alipan']['statusText'], '未登录');
      expect(out.data['summaryText'], '已登录 1/4');
    });

    testWidgets('网盘账号小程序首页展示夸克/UC/百度/阿里云盘四行与底部本机凭据说明', (tester) async {
      final pkg = BuiltinToolkitRegistry.findById('toolkit-netdisk-accounts')!;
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

      expect(find.text('网盘账号'), findsWidgets);
      expect(find.text('夸克网盘'), findsOneWidget);
      expect(find.text('UC 网盘'), findsOneWidget);
      expect(find.text('百度网盘'), findsOneWidget);
      expect(find.text('阿里云盘'), findsOneWidget);
      expect(find.text('未登录'), findsNWidgets(4));
      expect(
        find.text('支持夸克、UC、百度、阿里云盘扫码或 Cookie 登录，凭据仅保存在本机。'),
        findsOneWidget,
      );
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
  });
}
