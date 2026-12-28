import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_rule_lookup_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/network/hiker_virtual_protocol_resolver.dart';
import 'package:deepcloud_mobile/core/engine/mobile_sync_http_transport.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  tearDown(HikerVirtualProtocolResolver.resetTestOverrides);

  group('HikerVirtualProtocolResolver 虚拟协议解析与零网络中继测试', () {
    test('1. isVirtualProtocol 正确判定协议族', () {
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('hiker://empty'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('hiker://home'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('rule://DemoRule'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('hiker://assets/beautify.js'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('file:///data/local/tmp'), isTrue);
      expect(HikerVirtualProtocolResolver.isVirtualProtocol('https://example.com/api'), isFalse);
    });

    test('2. hiker://empty 0ms 本地即时返回 200', () async {
      final res = await HikerVirtualProtocolResolver.resolve('hiker://empty');
      expect(res.handled, isTrue);
      expect(res.statusCode, 200);
      expect(res.body, '');
    });

    test('3. hiker://assets/* 内置与动态注册资产解析（beautify/crypto-java/translate 与 home.js 隔离）', () async {
      final beautify = await HikerVirtualProtocolResolver.resolve('hiker://assets/beautify.js');
      expect(beautify.handled, isTrue);
      expect(beautify.body.contains('JS Beautifier'), isTrue);
      expect(beautify.body.contains('beautifier.beautify()'), isTrue);

      final cryptoJava = await HikerVirtualProtocolResolver.resolve('hiker://assets/crypto-java.js');
      expect(cryptoJava.handled, isTrue);
      expect(cryptoJava.body.contains('Data.parseUTF8'), isTrue);
      expect(cryptoJava.body.contains('javax.crypto.Cipher'), isTrue);
      expect(cryptoJava.body.contains(r'$.exports = {'), isTrue);
      expect(cryptoJava.body.contains('__attachCryptoJavaRhinoProxy'), isTrue);

      final translate = await HikerVirtualProtocolResolver.resolve('hiker://assets/translate/demo.json');
      expect(translate.handled, isTrue);
      expect(translate.statusCode, 200);
      expect(translate.body, '');

      final homeJs = await HikerVirtualProtocolResolver.resolve('hiker://assets/home.js');
      expect(homeJs.handled, isTrue);
      expect(homeJs.body, '');

      final localMgr = await HikerVirtualProtocolResolver.resolve('hiker://assets/localmanager.txt');
      expect(localMgr.handled, isTrue);
      expect(localMgr.body, '');

      HikerVirtualProtocolResolver.registerAsset('customPlugin.js', 'console.log("hello");');
      final custom = await HikerVirtualProtocolResolver.resolve('hiker://assets/customPlugin.js');
      expect(custom.handled, isTrue);
      expect(custom.body, 'console.log("hello");');
    });

    test('4. MobileSyncHttpTransport 拦截 hiker://empty 并返回标准信封', () async {
      final envelopeJson = await MobileSyncHttpTransport.execute(
        rawUrl: 'hiker://empty',
        withHeaders: true,
      );
      final envelope = jsonDecode(envelopeJson) as Map<String, dynamic>;
      expect(envelope['statusCode'], 200);
      expect(envelope['body'], '');
      expect(envelope['url'], 'hiker://empty');
    });

    test('5. AppHttpClient.fetchText 拦截 hiker://empty', () async {
      final result = await AppHttpClient.instance.fetchText('hiker://empty');
      expect(result, '');
    });

    test('6. hiker://home 与 hiker://home@ / rule:// 全量导出清洗及缺失空串判定', () async {
      final alpha = HikerRule(
        id: 'internal_id_1',
        title: 'DemoAlpha',
        author: 'Tester',
        version: '12',
        url: 'https://example.test/list',
        colType: 'movie_3',
        findRule: 'js:setResult([]);',
        searchFind: 'js:setResult([]);',
        preRule: 'var x = 1;',
        pages: '[{"name":"二级","path":"erji","rule":"js:"}]',
        group: '测试',
      );
      final beta = HikerRule(
        id: 'internal_id_2',
        title: 'DemoBeta',
        url: 'hiker://empty',
      );
      HikerVirtualProtocolResolver.rulesProviderOverride = () async => [alpha, beta];
      HikerVirtualProtocolResolver.ruleByTitleProviderOverride = (name) async =>
          name == 'DemoAlpha' ? alpha : null;

      final homeJson = await HikerHttpExecutor.instance.executeFetch(rawUrl: 'hiker://home');
      final homeList = jsonDecode(homeJson) as List<dynamic>;
      expect(homeList.length, 2);
      final first = homeList.first as Map<String, dynamic>;
      expect(first['title'], 'DemoAlpha');
      expect(first['author'], 'Tester');
      expect(first['version'], 12);
      expect(first['group'], '测试');
      expect(first['searchFind'], 'js:setResult([]);');
      expect(first['preRule'], 'var x = 1;');
      expect(first.containsKey('id'), isFalse);
      expect(first.containsKey('rule_group'), isFalse);

      final singleJson = await HikerHttpExecutor.instance.executeFetch(rawUrl: 'rule://DemoAlpha');
      final singleMap = jsonDecode(singleJson) as Map<String, dynamic>;
      expect(singleMap['title'], 'DemoAlpha');
      expect(singleMap['pages'], alpha.pages);

      final missingPlain = await HikerHttpExecutor.instance.executeFetch(rawUrl: 'hiker://home@MissingRule');
      expect(missingPlain, '');

      final missingMeta = jsonDecode(
        await HikerHttpExecutor.instance.executeFetch(
          rawUrl: 'hiker://home@MissingRule',
          withStatusCode: true,
        ),
      ) as Map<String, dynamic>;
      expect(missingMeta['statusCode'], 404);
      expect(missingMeta['body'], '');
    });

    test('7. hiker://history / collection / download / bookmark 支持本地查询与 ?rule= 过滤', () async {
      HikerVirtualProtocolResolver.historyProviderOverride = () async => [
            {
              'rule_title': 'DemoAlpha',
              'series_title': '剧集A',
              'episode_title': '第1集',
              'detail_url': 'https://example.test/a',
              'video_url': 'https://example.test/a.m3u8',
              'pic_url': 'https://example.test/a.jpg',
              'update_time': 1000,
            },
            {
              'rule_title': 'DemoBeta',
              'series_title': '剧集B',
              'detail_url': 'https://example.test/b',
              'update_time': 2000,
            },
          ];
      HikerVirtualProtocolResolver.favoritesProviderOverride = () async => [
            {
              'rule_title': 'DemoAlpha',
              'title': '收藏A',
              'detail_url': 'https://example.test/fav-a',
            },
          ];
      HikerVirtualProtocolResolver.downloadsProviderOverride = () async => [
            {
              'rule_title': 'DemoAlpha',
              'title': '离线A',
              'video_url': 'https://example.test/dl-a.mp4',
              'local_path': '/tmp/a.mp4',
            },
          ];

      final filteredHistory = jsonDecode(
        await HikerHttpExecutor.instance.executeFetch(rawUrl: 'hiker://history?rule=DemoAlpha'),
      ) as List<dynamic>;
      expect(filteredHistory.length, 1);
      expect((filteredHistory.first as Map<String, dynamic>)['title'], '剧集A');
      expect((filteredHistory.first as Map<String, dynamic>)['url'], 'https://example.test/a@DemoAlpha');

      final collections = jsonDecode(
        await HikerHttpExecutor.instance.executeFetch(rawUrl: 'hiker://collection'),
      ) as List<dynamic>;
      expect(collections.length, 1);
      expect((collections.first as Map<String, dynamic>)['mTitle'], '收藏A');

      final downloads = jsonDecode(
        await HikerHttpExecutor.instance.executeFetch(rawUrl: 'hiker://download?rule=DemoAlpha'),
      ) as List<dynamic>;
      expect(downloads.length, 1);
      expect((downloads.first as Map<String, dynamic>)['localPath'], '/tmp/a.mp4');

      final bookmarks = await HikerHttpExecutor.instance.executeFetch(rawUrl: 'hiker://bookmark');
      expect(bookmarks, '[]');
    });

    test('8. EngineRuleLookupBridge.resolveHikerProtocolSync 覆盖无异步隔离时的同步回退', () {
      final current = HikerRule(
        id: 'cur_1',
        title: 'CurrentRule',
        url: 'hiker://empty',
        findRule: 'js:',
      );
      final homeRes = EngineRuleLookupBridge.resolveHikerProtocolSync(
        'hiker://home',
        currentRule: current,
        parsedPageList: const [],
        ruleFilesDirectory: null,
        allowAsyncDataFallback: true,
      );
      expect(homeRes, isNotNull);
      expect((jsonDecode(homeRes!) as List<dynamic>).isNotEmpty, isTrue);

      final missRes = EngineRuleLookupBridge.resolveHikerProtocolSync(
        'rule://DoesNotExist',
        currentRule: current,
        parsedPageList: const [],
        ruleFilesDirectory: null,
        allowAsyncDataFallback: true,
      );
      expect(missRes, '');

      final syncCrypto = EngineRuleLookupBridge.resolveHikerProtocolSync(
        'hiker://assets/crypto-java.js',
        currentRule: current,
        parsedPageList: const [],
        ruleFilesDirectory: null,
        allowAsyncDataFallback: true,
      );
      expect(syncCrypto?.contains('CryptoUtil'), isTrue);

      final syncBeautify = EngineRuleLookupBridge.resolveHikerProtocolSync(
        'hiker://assets/beautify.js',
        currentRule: current,
        parsedPageList: const [],
        ruleFilesDirectory: null,
        allowAsyncDataFallback: true,
      );
      expect(syncBeautify?.contains('JS Beautifier'), isTrue);

      final syncTranslate = EngineRuleLookupBridge.resolveHikerProtocolSync(
        'hiker://assets/translate/demo.json',
        currentRule: current,
        parsedPageList: const [],
        ruleFilesDirectory: null,
        allowAsyncDataFallback: true,
      );
      expect(syncTranslate, '');
    });

    test('sync 通道：registerCryptoJavaSource 注入后 Worker Isolate 立即拿到真实实现而非 stub', () {
      final diskSource = File('assets/shims/crypto-java.js').readAsStringSync();
      try {
        HikerVirtualProtocolResolver
            .registerCryptoJavaSource('var CryptoUtil = {marker: "worker-require-ok"};');
        final syncCrypto =
            HikerVirtualProtocolResolver.resolveBuiltinAssetSync('crypto-java.js');
        expect(syncCrypto, isNotNull);
        expect(syncCrypto!.contains('worker-require-ok'), isTrue);
        expect(syncCrypto.contains('builtin crypto-java stub'), isFalse);
        final viaBridge = EngineRuleLookupBridge.resolveHikerProtocolSync(
          'hiker://assets/crypto-java.js',
          currentRule: HikerRule(
            id: 'cur_probe',
            title: 'ProbeRule',
            url: 'hiker://empty',
            findRule: 'js:',
          ),
          parsedPageList: const [],
          ruleFilesDirectory: null,
          allowAsyncDataFallback: true,
        );
        expect(viaBridge, isNotNull);
        expect(viaBridge!.contains('worker-require-ok'), isTrue);
      } finally {
        HikerVirtualProtocolResolver.registerCryptoJavaSource(diskSource);
      }
    });
  });
}
