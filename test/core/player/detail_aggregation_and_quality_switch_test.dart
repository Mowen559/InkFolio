import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/player/episode_token_index.dart';
import 'package:deepcloud_mobile/core/player/hiker_web_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/line_health_memory.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_relay_cache.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_cache.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_extractor.dart';
import 'package:deepcloud_mobile/core/player/player_quality_switch_coordinator.dart';
import 'package:deepcloud_mobile/core/player/racing_quality_policy.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_aggregation_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUp(() {
    MultiLineTabCache.clearForTesting();
    LineHealthMemory.instance.clear();
    LocalMediaProxyRelayCache.clear();
    MultiLineRacingEngine.instance.debugResolveOverride = null;
    MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
  });

  group('P0-P2 详情聚合优化与无感画质切换测试', () {
    test('P0: MultiLineTabCache 双层缓存写入并在重复进入时 0ms 命中 TTL 快照', () async {
      final db = <String, String>{};
      final payload = MultiLineTabPayload(
        lineNames: const ['线路A', '线路B'],
        lines: [
          [RuleItem(title: '第1集', colType: ArticleColType.text4, url: 'https://cdn.a/1.m3u8')],
          [RuleItem(title: '第1集', colType: ArticleColType.text4, url: 'https://cdn.b/1.m3u8')],
        ],
      );

      await MultiLineTabCache.saveCached(
        ruleTitle: 'TestAnime',
        candidateUrls: const ['https://example.com/detail/100'],
        payload: payload,
        varWriterOverride: (k, v) async => db[k] = v,
      );
      expect(db.isNotEmpty, isTrue);

      // 先测内存 LRU 命中，再清内存测 DB TTL 快照还原
      final memHit = await MultiLineTabCache.loadCached(
        ruleTitle: 'TestAnime',
        candidateUrls: const ['https://example.com/detail/100'],
      );
      expect(memHit?.lineCount, 2);

      MultiLineTabCache.clearForTesting();
      final dbHit = await MultiLineTabCache.loadCached(
        ruleTitle: 'TestAnime',
        candidateUrls: const ['https://example.com/detail/100'],
        varReaderOverride: (k) async => db[k],
      );
      expect(dbHit?.lineCount, 2);
      expect(dbHit?.lines[1].first.url, 'https://cdn.b/1.m3u8');
    });

    test('P1: prewarmFrameViewport 与 resolvePlayPayloadAndPlaylist 共享缓存不二次重算，且保留各 Tab 原生规则', () async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setRuleAggregationOverride('DemoCacheSync', true);
      addTearDown(() => AppSettings.instance.setRuleAggregationOverride('DemoCacheSync', null));

      final rule = HikerRule(id: 'demo_cs', title: 'DemoCacheSync', url: 'https://demo.invalid');
      final rawItems = <RuleItem>[
        RuleItem(title: '测试剧集', colType: ArticleColType.movie1VerticalPic, img: 'https://demo.invalid/c.jpg', url: 'hiker://empty'),
        RuleItem(title: '•线1', colType: ArticleColType.scrollButton, url: "hiker://empty@lazyRule=.js:putVar('l','0')"),
        RuleItem(title: '第1集', colType: ArticleColType.text4, url: 'https://demo.invalid/ep1@lazyRule=.js:return input'),
        RuleItem(title: '第2集', colType: ArticleColType.text4, url: 'https://demo.invalid/ep2@lazyRule=.js:return input'),
      ];
      final payload = MultiLineTabPayload(
        lineNames: const ['线1', '线2'],
        lines: [
          [rawItems[2], rawItems[3]],
          [
            RuleItem(title: '第1集', colType: ArticleColType.text4, url: 'x5Rule://https://other.invalid/p1'),
            RuleItem(title: '第2集', colType: ArticleColType.text4, url: 'video://https://other.invalid/2.m3u8'),
          ],
        ],
      );
      final frame = PageFrame(
        sessionId: 'sync_1',
        rule: rule,
        entry: 'detail',
        targetUrl: 'https://demo.invalid/detail/99',
        pageTitle: '测试剧集',
        items: rawItems,
        multiLineData: payload,
      );

      final warmed = HomeDetailAggregationHelper.prewarmFrameViewport(
        frame: frame,
        rule: rule,
        isFullscreenWebview: false,
      );
      expect(warmed, isNotNull);
      expect(warmed!.fusedEpisodes.length, 2);
      // 第二条线的 x5Rule:// 与 video:// 必须原样保留，绝不嫁接第一条线的 @lazyRule
      final ep1Line2 = warmed.fusedEpisodes.first.sources.firstWhere((s) => s.name == '线2').url;
      expect(ep1Line2, 'x5Rule://https://other.invalid/p1');

      // 传入原始 topFrame.items（含 Banner）必须仍直接命中 MultiLineAggregator 别名缓存
      expect(
        MultiLineAggregator.peekCachedEpisodes(rawItems, enabled: true, multiLineData: payload),
        isNotNull,
      );

      final largeItems = List.generate(
        140,
        (i) => RuleItem(title: '第${i + 1}集', colType: ArticleColType.text4, url: 'https://demo.invalid/$i.m3u8'),
      );
      final asyncRes = await EpisodeTokenIndex.aggregateOffMainIfLarge(largeItems, enabled: true);
      expect(asyncRes.length, 140);
    });

    test('P2: 4 路分层竞速 + 探针体积/广告惩罚 + 240ms 宽限窗选出真高清，并记忆实测分辨率', () async {
      // 1) 验证低码/高广告断层 M3U8 惩罚 vs 大体积直链加分
      final cleanHighBitrateBonus = RacingQualityPolicy.evaluateProbeQualityBonus(
        url: 'https://cdn.example.com/movie.mp4',
        totalBytes: 1200 * 1024 * 1024,
      );
      final adHeavyM3u8Penalty = RacingQualityPolicy.evaluateProbeQualityBonus(
        url: 'https://cdn.example.com/index.m3u8',
        data: '#EXTM3U\n#EXTINF:5.0,\na.ts\n#EXT-X-DISCONTINUITY\n#EXTINF:5.0,\nb.ts\n#EXT-X-DISCONTINUITY\n#EXTINF:5.0,\nc.ts\n'.codeUnits,
      );
      expect(cleanHighBitrateBonus, greaterThan(0));
      expect(adHeavyM3u8Penalty, lessThan(0));

      // 2) 黑马无标线路在第 4 位先用分层抽样入围，低清快速流先回包但被 240ms 宽限窗拦住让 1080P 胜出
      MultiLineRacingEngine.instance.debugHttpProbeOverride = (url, _, __) async {
        if (url.contains('fast_sd')) {
          await Future.delayed(const Duration(milliseconds: 20));
          return (statusCode: 200, data: '#EXTM3U\n#EXTINF:5,\nsd.ts\n#EXT-X-ENDLIST\n'.codeUnits, contentType: 'application/vnd.apple.mpegurl');
        }
        if (url.contains('darkhorse_hd')) {
          await Future.delayed(const Duration(milliseconds: 90));
          return (
            statusCode: 200,
            data: '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080\n1080p.m3u8\n'.codeUnits,
            contentType: 'application/vnd.apple.mpegurl',
          );
        }
        return (statusCode: 404, data: null, contentType: null);
      };

      const payload = '{"names":["极速体验","推荐A","备用A","樱花线"],"urls":["https://a/fast_sd.m3u8","https://b/404.m3u8","https://c/404.m3u8","https://d/darkhorse_hd.m3u8"]}';
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: payload,
        ruleTitle: 'DemoHdRule',
      );
      expect(winner.playUrl, contains('1080p.m3u8'));

      // 3) 实测分辨率回写后，同规则裸名 1080P 站点分压过 360P 站点
      LineHealthMemory.instance.recordMeasuredResolution(
        ruleTitle: 'DemoHdRule', lineLabel: '樱花线', url: 'https://d/stream.m3u8', width: 1920, height: 1080,
      );
      LineHealthMemory.instance.recordMeasuredResolution(
        ruleTitle: 'DemoHdRule', lineLabel: '极速体验', url: 'https://a/stream.m3u8', width: 640, height: 360,
      );
      expect(
        LineHealthMemory.instance.scoreBonus(ruleTitle: 'DemoHdRule', lineLabel: '樱花线', url: 'https://d/stream.m3u8'),
        greaterThan(LineHealthMemory.instance.scoreBonus(ruleTitle: 'DemoHdRule', lineLabel: '极速体验', url: 'https://a/stream.m3u8')),
      );
    });

    test('无缝切换: Tier A 匹配原生视频轨，Tier B 后台预热进 RelayCache 失败保留原流', () async {
      // Tier A 原生多视频轨匹配
      final tracks = [
        VideoTrack.auto(),
        VideoTrack.no(),
        const VideoTrack('v1', 'albumart', null, w: 400, h: 400),
        const VideoTrack('v2', '1080p', 'zh', w: 1920, h: 1080, bitrate: 5000000),
        const VideoTrack('v3', '720p', 'zh', w: 1280, h: 720, bitrate: 2200000),
      ];
      final picked720 = PlayerQualitySwitchCoordinator.findMatchingNativeVideoTrack(
        tracks,
        const M3u8Track(label: '720P', url: 'https://cdn/720.m3u8', bandwidth: 2200000, resolution: '1280x720'),
      );
      expect(picked720?.id, 'v3');

      // Tier B Play-While-Switch 后台预热与失败保留验证
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
        await LocalMediaProxyService.instance.stop();
      });
      server.listen((req) async {
        if (req.uri.path == '/high/index.m3u8') {
          req.response
            ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
            ..write('#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:5.0,\nseg0.ts\n#EXT-X-ENDLIST\n');
        } else if (req.uri.path == '/high/seg0.ts') {
          req.response.add([1, 2, 3, 4]);
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final base = 'http://127.0.0.1:${server.port}';
      final goodReq = Completer<void>();
      final prep = await PlayerQualitySwitchCoordinator.prepareCrossSourceInBackground(
        track: M3u8Track(label: '1080P', url: '$base/high/index.m3u8', bandwidth: 0),
        prepareRequest: goodReq,
        existingTracks: const [],
        failedTrackUrls: const {},
        ruleTitle: 'DemoRule',
        currentPlaybackIsLive: false,
        resolveTrack: (t, _) async => [t],
      );
      expect(prep, isNotNull);
      expect(prep!.chosen.url, '$base/high/index.m3u8');
      expect(LocalMediaProxyRelayCache.take('$base/high/seg0.ts'), isNotNull);

      final failReq = Completer<void>();
      final failedPrep = await PlayerQualitySwitchCoordinator.prepareCrossSourceInBackground(
        track: M3u8Track(label: '坏线', url: '$base/missing.m3u8', bandwidth: 0),
        prepareRequest: failReq,
        existingTracks: const [],
        failedTrackUrls: const {},
        ruleTitle: 'DemoRule',
        currentPlaybackIsLive: false,
        resolveTrack: (t, _) async => [t],
      );
      expect(failedPrep, isNull);

      // 回归: prepareRequest 不同于 episodeRequest 时不得因错位比对返回空列表，且 WebProxy 规则源不被直连探针误杀
      final episodeReq = Completer<void>();
      final switchPrepReq = Completer<void>();
      final resolvedDirect = await PlayerTrackController.resolveSingleTrack(
        track: M3u8Track(label: '480P', url: '$base/high/index.m3u8', bandwidth: 800000),
        request: switchPrepReq,
        ruleTitle: 'DemoRule',
        detailUrl: 'https://demo/detail',
        currentEpIndex: 0,
        isCurrentEpisode: (r) => identical(r, switchPrepReq) && !r.isCompleted && !episodeReq.isCompleted,
        onSubtitlesFound: (_) {},
      );
      expect(resolvedDirect, isNotEmpty);

      HikerWebProxyService.instance.addRule('test-proxyonly', {
        'pattern': 'proxyonly.invalid',
        'headers': {'Referer': 'https://ok.invalid/'},
      });
      addTearDown(HikerWebProxyService.instance.clearAll);
      final webProxyPrep = await PlayerQualitySwitchCoordinator.prepareCrossSourceInBackground(
        track: const M3u8Track(label: '自动画质', url: 'https://proxyonly.invalid/stream.mp4', bandwidth: 0),
        prepareRequest: switchPrepReq,
        existingTracks: const [],
        failedTrackUrls: const {},
        ruleTitle: 'DemoRule',
        currentPlaybackIsLive: false,
        resolveTrack: (t, _) async => [t],
      );
      expect(webProxyPrep, isNotNull);
      expect(webProxyPrep!.chosen.url, 'https://proxyonly.invalid/stream.mp4');
    });
  });
}
