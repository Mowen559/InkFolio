import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_expression_and_extractors.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_interop_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_play_payload_helper.dart';
import 'package:deepcloud_mobile/core/engine/python/tvbox_spider_adapter.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/racing_quality_policy.dart';
import 'package:deepcloud_mobile/core/router/parser/hiker_action_models.dart';
import 'package:deepcloud_mobile/core/toolkits/local_credential_vault_service.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('线路收敛网盘认证感知与单线播放归一化回归', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('route_conv_');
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
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('识别短键混淆 Base64 夸克网盘令牌并映射到 shareId/fid/pdirFid', () {
      final tokenJson = jsonEncode({
        'a': 'quark',
        'b': jsonEncode({
          'a': 'dc056679397c4e378a79344bd050cad2',
          'b': '46bf76cc1a4333e35619a86fbf0953df',
          'c': '96d2b3958121',
          'd': 'D99E7GErzdZU3b9jIxFzyEE5ZJZ88dqFf6N51GuVz2Y=',
          'e': 'E02.mp4',
        }),
        'c': 'original',
        'd': '[1.9GB]E02.mp4',
      });
      final encoded = base64Encode(utf8.encode(tokenJson));

      final decoded = NetdiskShareResolver.tryDecodeNetdiskToken(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.providerId, 'quark');
      expect(decoded.shareUrl, 'https://pan.quark.cn/s/96d2b3958121');
      expect(decoded.fid, '46bf76cc1a4333e35619a86fbf0953df');
      expect(decoded.pdirFid, 'dc056679397c4e378a79344bd050cad2');
      expect(decoded.shareFidToken, 'D99E7GErzdZU3b9jIxFzyEE5ZJZ88dqFf6N51GuVz2Y=');
      expect(NetdiskShareResolver.detectProvider(encoded), 'quark');
      expect(DslEpisodePlayResolver.isOpaqueNetdiskToken(encoded), isTrue);
    });

    test('线路收敛优先已认证网盘与直连线，剥离未认证网盘并按兜底标记未认证', () async {
      await NetdiskAccountStore.saveAccount(
        'quark',
        '__puus=synthetic-quark-token;',
        accountName: 'tester',
      );
      await NetdiskAccountStore.ensureLoaded();

      final unified = DslExpressionAndExtractors.mergePlaylistsToUnified([
        {
          'sourceName': '百度原画',
          'episodes': [
            {'name': '第1集', 'url': 'https://pan.baidu.com/s/bd1'},
            {'name': '第2集', 'url': 'https://pan.baidu.com/s/bd2'},
            {'name': '第3集', 'url': 'https://pan.baidu.com/s/bd3'},
          ],
        },
        {
          'sourceName': '夸克4K',
          'episodes': [
            {'name': '第1集', 'url': 'https://pan.quark.cn/s/qk1'},
            {'name': '第2集', 'url': 'https://pan.quark.cn/s/qk2'},
          ],
        },
        {
          'sourceName': '直连HLS',
          'episodes': [
            {'name': '第1集', 'url': 'https://cdn.example.com/1.m3u8'},
          ],
        },
      ]);

      expect(unified, hasLength(1));
      final eps = (unified.first['episodes'] as List).cast<Map<String, dynamic>>();
      expect(eps, hasLength(3));
      // 第 1 集有夸克与直连，未认证百度应被剔除，且首选非未认证线
      expect(eps[0]['url'], 'https://pan.quark.cn/s/qk1');
      expect((eps[0]['urls'] as List), isNot(contains('https://pan.baidu.com/s/bd1')));
      // 第 3 集仅有未认证百度，保留兜底并标记 unauthenticatedProviders
      expect(eps[2]['url'], 'https://pan.baidu.com/s/bd3');
      expect(eps[2]['unauthenticatedProviders'], ['baidu']);

      final filteredRace = RacingAuthFilter.filterPreferredAuthEntries([
        const HikerPlaybackEntry(label: '百度线路', url: 'https://pan.baidu.com/s/bd1'),
        const HikerPlaybackEntry(label: '夸克线路', url: 'https://pan.quark.cn/s/qk1'),
      ]);
      expect(filteredRace.map((e) => e.url).toList(), ['https://pan.quark.cn/s/qk1']);
    });

    test('TvBoxSpiderAdapter 与 applyResolvedPlayOutcome 兼容配对数组与 toast 错误并防单线静默', () {
      final norm = TvBoxSpiderAdapter.normalizePlayerContent({
        'ok': true,
        'data': jsonEncode({
          'parse': 0,
          'url': ['原画', 'https://cdn.example.com/raw.mp4', '超清', 'https://cdn.example.com/hd.mp4'],
          'header': {'Referer': 'https://example.com/'},
        }),
      });
      expect(norm['url'], 'https://cdn.example.com/raw.mp4');
      expect((norm['urls'] as List), hasLength(2));

      final toastOutcome = DslHikerInteropHelper.applyResolvedPlayOutcome(
        resolvedData: {'ok': true, 'data': jsonEncode({'parse': 0, 'url': 'toast://请先登录夸克网盘'})},
        initialUrl: 'raw-ep-id',
        candidateUrls: null,
        headers: const {},
      );
      expect(toastOutcome.streamUrl, isEmpty);
      expect(toastOutcome.error, '请先登录夸克网盘');

      final tokenJson = base64Encode(utf8.encode(jsonEncode({
        'a': 'quark',
        'b': jsonEncode({'a': 'dc056679397c4e378a79344bd050cad2', 'b': '46bf76cc1a4333e35619a86fbf0953df', 'c': '96d2b3958121'}),
      })));
      final fallbackOutcome = DslHikerInteropHelper.applyResolvedPlayOutcome(
        resolvedData: {'parse': 0, 'url': ''},
        initialUrl: tokenJson,
        candidateUrls: null,
        headers: const {},
      );
      expect(fallbackOutcome.streamUrl, tokenJson);
    });

    test('encodeMultiSourcePayload 前置已解析环回代理直链，且 MultiLineRacingEngine 直接短路不抢跑覆盖', () async {
      final payload = DslPlayPayloadHelper.encodeMultiSourcePayload(
        ['raw-id-1', 'raw-id-2'],
        'http://127.0.0.1:19983/proxy?do=quark',
        prependFallback: true,
        removeRawUrl: 'raw-id-1',
      );
      final decoded = jsonDecode(payload) as Map<String, dynamic>;
      expect(decoded['urls'], ['http://127.0.0.1:19983/proxy?do=quark', 'raw-id-2']);
      expect(decoded['names'], ['优选直连', '优选源 1']);

      var probeCalled = false;
      MultiLineRacingEngine.instance.debugHttpProbeOverride = (url, hdrs, tok) async {
        probeCalled = true;
        return (statusCode: 200, data: <int>[1, 2, 3], contentType: 'video/mp4');
      };
      try {
        final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(rawPlayUrl: payload);
        expect(winner.playUrl, 'http://127.0.0.1:19983/proxy?do=quark');
        expect(winner.isDirectlyPlayable, isTrue);
        expect(probeCalled, isFalse);
      } finally {
        MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
      }
    });
  });
}
