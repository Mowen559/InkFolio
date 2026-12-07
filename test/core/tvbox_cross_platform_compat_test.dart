import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_catalog_router.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_lan_rpc_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';

Map<String, dynamic> _loadTvBoxDslRaw() {
  final f = File('../deepcloud-rules/rules/tool/toolkit-tvbox-live-hub/rule.json');
  return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
}

DeepAppPackage _loadTvBoxDslPackage() => DeepAppPackage.fromJson(_loadTvBoxDslRaw());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DSL toolkit-tvbox-live-hub pure whitebox execution', () {
    test('importSubscription unpacks single-repo, multi-repo, **Base64, and 2423 AES hex via DSL pipelines', () async {
      final pkg = _loadTvBoxDslPackage();
      final exec = DslIsolateExecutor(appResolver: (id) async => id == pkg.id ? pkg : null);

      const singleRepoRaw = '''
      // comment https://ignore.example
      {
        "spider": "./spider.jpg;md5;abcd1234",
        "sites": [
          {"key": "k1", "name": "Jar站", "type": 3, "api": "csp_DemoGuard", "ext": "./ext.txt"},
          {"key": "k2", "name": "JS站", "type": 3, "api": "./drpy/demo.js"},
          {"key": "k3", "name": "Py站", "type": 3, "api": "./py/demo.py"},
          {"key": "k4", "name": "CMS站", "type": 1, "api": "https://vod.example.com/api.php/provide/vod/"}
        ],
        "lives": [
          {"name": "测试直播", "type": 0, "url": "./iptv.m3u"}
        ]
      }
      ''';

      final singleOut = (await exec.execute(
        pkg,
        'importSubscription',
        {'params': {'url': 'https://repo.example.com/box/config.json', 'customName': '测试仓', 'isLiveOnly': false}, 'state': const {}, 'route': const {}},
        bypassCache: true,
        customHttpAdapter: (req) async {
          expect(req['headers']['User-Agent'], 'okhttp/4.12.0');
          return (status: 200, body: singleRepoRaw, finalUrl: '${req['url']}');
        },
      )).data as Map<String, dynamic>;

      expect(singleOut['imported'], 5);
      final stored = await DslResourceSourceStore.loadAll();
      final jar = stored.firstWhere((e) => e.kind == 'tvbox_jar');
      expect(jar.baseUrl, 'csp_DemoGuard');
      expect(jar.spiderUrl, 'https://repo.example.com/box/spider.jpg;md5;abcd1234');
      expect(stored.firstWhere((e) => e.kind == 'tvbox_js').baseUrl, 'https://repo.example.com/box/drpy/demo.js');
      expect(stored.firstWhere((e) => e.kind == 'tvbox_py').baseUrl, 'https://repo.example.com/box/py/demo.py');

      const multiRaw = '{"urls": [{"name": "主仓", "url": "./sub/main.json"}]}';
      final multiOut = (await exec.execute(
        pkg,
        'importSubscription',
        {'params': {'url': 'https://repo.example.com/multi.json', 'customName': '', 'isLiveOnly': false}, 'state': const {}, 'route': const {}},
        bypassCache: true,
        customHttpAdapter: (req) async => (status: 200, body: multiRaw, finalUrl: '${req['url']}'),
      )).data as Map<String, dynamic>;
      expect(multiOut['mode'], 'multi_repo');
      expect((multiOut['multiRepos'] as List).first['url'], 'https://repo.example.com/sub/main.json');

      const plainJson = '{"sites":[{"key":"a","name":"AES站","type":1,"api":"https://a.example/vod"}]}';
      const keyStr = '0123456789abcdef';
      const ivStr = 'fedcba9876543210';
      final encrypted = enc.Encrypter(enc.AES(enc.Key.fromUtf8(keyStr), mode: enc.AESMode.cbc))
          .encrypt(plainJson, iv: enc.IV.fromUtf8(ivStr));
      final hexCipher = encrypted.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final keyHex = utf8.encode(keyStr).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final ivHex = utf8.encode(ivStr).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final aesPayload = '2423${keyHex}2324$hexCipher$ivHex';

      final aesOut = (await exec.execute(
        pkg,
        'importSubscription',
        {'params': {'url': 'https://repo.example.com/enc.txt', 'customName': '加密仓', 'isLiveOnly': false}, 'state': const {}, 'route': const {}},
        bypassCache: true,
        customHttpAdapter: (req) async => (status: 200, body: aesPayload, finalUrl: '${req['url']}'),
      )).data as Map<String, dynamic>;
      expect(aesOut['imported'], 1);
      final allAfterAes = await DslResourceSourceStore.loadAll();
      expect(allAfterAes.any((e) => e.title == 'AES站' && e.kind == 'tvbox_cms'), isTrue);
    });

    test('DslToolkitCatalogRouter delegates tvbox_jar to installed DSL toolkit and supports NeutralLanRpcBridge', () async {
      final pkg = _loadTvBoxDslPackage();
      await DslAppRepository.saveRawPackageJson(_loadTvBoxDslRaw());
      await NeutralLanRpcBridge.saveConfig(endpoint: '', token: '');

      const jarEntry = ToolkitResourceEntry(
        id: 'jar_1',
        kind: 'tvbox_jar',
        title: '示例Jar',
        baseUrl: 'csp_Demo',
        spiderUrl: '',
      );
      final cats = await DslToolkitCatalogRouter.handleCatalogStage(
        jarEntry,
        stage: 'categories',
        step: const {'stage': 'categories'},
        dio: Dio(),
      );
      expect(cats, isA<List>());
      expect((cats as List).isNotEmpty, isTrue);

      final port = await NeutralLanRpcBridge.startServer(port: 0, token: 'lan-tk');
      addTearDown(() => NeutralLanRpcBridge.stopServer());
      await NeutralLanRpcBridge.saveConfig(endpoint: 'http://127.0.0.1:$port', token: 'lan-tk');

      final dio = Dio();
      final forbidden = await dio.get<String>('http://127.0.0.1:$port/ping', options: Options(validateStatus: (_) => true));
      expect(forbidden.statusCode, 403);

      final peerRes = await NeutralLanRpcBridge.invokePeer(
        dio,
        payload: {
          'appId': 'toolkit-tvbox-live-hub',
          'pipeline': 'resolveCatalogStage',
          'params': {'entry': jarEntry.toJson(), 'stage': 'categories', 'step': const {'stage': 'categories'}},
        },
      );
      expect(peerRes, isA<List>());
    });
  });
}
