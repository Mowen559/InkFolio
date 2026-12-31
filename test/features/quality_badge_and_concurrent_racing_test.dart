import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_aggregation_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_picker_sheet.dart';

void main() {
  group('Video quality badge resolution (4K / 1080P / 720P / 360P)', () {
    test('parseMasterPlaylist classifies 4K, 1080P, 720P, 360P cleanly in descending order', () {
      const master = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=700000,RESOLUTION=640x360
360.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=15000000,RESOLUTION=3840x2160
uhd.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720
hd.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=4500000,RESOLUTION=1920x1080
fhd.m3u8
''';
      final tracks = M3u8QualityService.instance.parseMasterPlaylist(
        master,
        'https://cdn.example.com/hls/master.m3u8',
      );
      expect(tracks.map((t) => t.label).toList(), ['4K', '1080P', '720P', '360P']);
      expect(tracks.first.isDefault, isTrue);
    });

    test('resolveDisplayBadgeLabel replaces 默认线路 with detected resolution (4K/1080P/720P/360P)', () {
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '默认线路',
          videoWidth: 3840,
          videoHeight: 1608,
        ),
        '4K',
      );
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '默认线路',
          videoWidth: 1920,
          videoHeight: 800,
        ),
        '1080P',
      );
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '原画直链',
          videoWidth: 1280,
          videoHeight: 720,
        ),
        '720P',
      );
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '默认线路',
          videoWidth: 640,
          videoHeight: 360,
        ),
        '360P',
      );
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '默认线路',
          trackUrl: 'https://cdn.example.com/vod/720p/index.m3u8',
        ),
        '720P',
      );
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '高码云',
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        '1080P',
      );
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '⚡优质极速线 (低延迟)',
        ),
        '优质极速线',
      );
      // 词边界与超宽屏防误判
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '默认线路',
          trackUrl: 'https://cdn.example.com/vod/file_1080234.mp4',
        ),
        '自动画质',
      );
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '默认线路',
          trackUrl: 'https://cdn.example.com/vod/token_a4k9b.mp4',
        ),
        '自动画质',
      );
      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '默认线路',
          videoWidth: 3440,
          videoHeight: 1440,
        ),
        '2K',
      );
      // 过滤冗余 Master 入口并识别是否包含多个不同画质档位
      const dupMaster = M3u8Track(label: '4K', url: 'https://cdn.example/master.m3u8', bandwidth: 0);
      const sub4k = M3u8Track(label: '4K', url: 'https://cdn.example/4k.m3u8', bandwidth: 14000000);
      const sub1080 = M3u8Track(label: '1080P', url: 'https://cdn.example/1080.m3u8', bandwidth: 4500000);
      final menuTracks = PlayerTrackQualityEnricher.filterVisibleMenuTracks(
        const [dupMaster, sub4k, sub1080],
        masterUrls: const {'https://cdn.example/master.m3u8'},
      );
      expect(menuTracks.length, 2);
      expect(menuTracks.any((t) => t.url == dupMaster.url), isFalse);
      expect(PlayerTrackQualityEnricher.hasMultipleQualityTiers(menuTracks), isTrue);
      expect(PlayerTrackQualityEnricher.hasMultipleQualityTiers(const [sub4k]), isFalse);
    });
  });

  group('MultiLineRacingEngine concurrent priority & speed arbitration', () {
    tearDown(() {
      MultiLineRacingEngine.instance.debugResolveOverride = null;
      MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
    });

    test('includes high-quality lines beyond index 4, launches concurrently, and picks highest-quality fast winner', () async {
      final engine = MultiLineRacingEngine.instance;
      final startedUrls = <String>[];
      engine.debugResolveOverride = (url) async => url;
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async {
        startedUrls.add(url);
        if (url.contains('line5_4k')) {
          await Future.delayed(const Duration(milliseconds: 50));
          return (
            statusCode: 206,
            data: utf8.encode('#EXTM3U\n#EXTINF:5'),
            contentType: 'application/vnd.apple.mpegurl',
          );
        }
        await Future.delayed(const Duration(milliseconds: 10));
        return (
          statusCode: 206,
          data: utf8.encode('#EXTM3U\n#EXTINF:5'),
          contentType: 'application/vnd.apple.mpegurl',
        );
      };

      final payload = jsonEncode({
        'names': ['流畅360P', '线路2', '线路3', '标清360P', '超清720P', '4K原画'],
        'urls': [
          'https://cdn.example/line1_360p.m3u8',
          'https://cdn.example/line2.m3u8',
          'https://cdn.example/line3.m3u8',
          'https://cdn.example/line4_360p.m3u8',
          'https://cdn.example/line6_720p.m3u8',
          'https://cdn.example/line5_4k.m3u8',
        ],
      });

      final winner = await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        qualityGraceWindowMs: 200,
        overallTimeoutMs: 1500,
        maxConcurrentLines: 6,
        staggerIntervalMs: 0,
      );

      expect(winner.lineName, '4K原画');
      expect(winner.playUrl, 'https://cdn.example/line5_4k.m3u8');
      expect(startedUrls.length, 6);
    });

    test('picks fast working higher-quality line when top 4K fails and resolves all-failed fast', () async {
      final engine = MultiLineRacingEngine.instance;
      engine.debugResolveOverride = (url) async => url;
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async {
        if (url.contains('4k_slow_dead')) {
          await Future.delayed(const Duration(milliseconds: 30));
          return (statusCode: 502, data: utf8.encode('Bad Gateway'), contentType: 'text/plain');
        }
        if (url.contains('1080p_fast')) {
          await Future.delayed(const Duration(milliseconds: 20));
          return (
            statusCode: 206,
            data: utf8.encode('#EXTM3U\n#EXTINF:5'),
            contentType: 'application/vnd.apple.mpegurl',
          );
        }
        return (
          statusCode: 206,
          data: utf8.encode('#EXTM3U\n#EXTINF:5'),
          contentType: 'application/vnd.apple.mpegurl',
        );
      };

      final payload = jsonEncode({
        'names': ['线路1', '线路2', '线路3'],
        'urls': [
          'https://cdn.example/4k_slow_dead.m3u8',
          'https://cdn.example/1080p_fast.m3u8',
          'https://cdn.example/360p_fast.m3u8',
        ],
      });

      final winner = await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        qualityGraceWindowMs: 200,
        overallTimeoutMs: 1500,
        maxConcurrentLines: 6,
        staggerIntervalMs: 0,
      );
      expect(winner.playUrl, 'https://cdn.example/1080p_fast.m3u8');
      expect(winner.candidateTracks.any((t) => t.url.contains('4k_slow_dead')), isFalse);

      // All failing lines settle immediately without hanging for overallTimeoutMs
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async =>
          (statusCode: 404, data: utf8.encode('Not Found'), contentType: 'text/plain');
      final sw = Stopwatch()..start();
      await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        overallTimeoutMs: 2500,
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(400));
    });

    test('default quality grace window prioritizes 4K over faster 360P instead of settling prematurely', () async {
      final engine = MultiLineRacingEngine.instance;
      engine.debugResolveOverride = (url) async => url;
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async {
        if (url.contains('4k_cdn')) {
          await Future.delayed(const Duration(milliseconds: 110));
          return (
            statusCode: 206,
            data: utf8.encode('#EXTM3U\n#EXTINF:5'),
            contentType: 'application/vnd.apple.mpegurl',
          );
        }
        await Future.delayed(const Duration(milliseconds: 10));
        return (
          statusCode: 206,
          data: utf8.encode('#EXTM3U\n#EXTINF:5'),
          contentType: 'application/vnd.apple.mpegurl',
        );
      };

      final payload = jsonEncode({
        'names': ['流畅备用', '超清4K'],
        'urls': [
          'https://cdn.example/360p_fast.m3u8',
          'https://cdn.example/4k_cdn.m3u8',
        ],
      });

      final winner = await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        overallTimeoutMs: 2000,
      );
      expect(winner.playUrl, 'https://cdn.example/4k_cdn.m3u8');
    });
  });

  group('Multi-line & Master M3U8 quality enrichment & recording', () {
    test('mergeAnalyzedMasterTracks expands 4K/1080P/720P/360P sub-tracks even when multiple lines exist', () {
      const line1Master = M3u8Track(
        label: '高码云',
        url: 'https://cdn-a.example/master.m3u8',
        bandwidth: 0,
        isDefault: true,
      );
      const line2Backup = M3u8Track(
        label: '极速云',
        url: 'https://cdn-b.example/720p.m3u8',
        bandwidth: 0,
      );

      const masterSubTracks = [
        M3u8Track(label: '4K', url: 'https://cdn-a.example/4k.m3u8', bandwidth: 14000000, resolution: '3840x2160', isDefault: true),
        M3u8Track(label: '1080P', url: 'https://cdn-a.example/1080.m3u8', bandwidth: 4500000, resolution: '1920x1080'),
        M3u8Track(label: '720P', url: 'https://cdn-a.example/720.m3u8', bandwidth: 2000000, resolution: '1280x720'),
        M3u8Track(label: '360P', url: 'https://cdn-a.example/360.m3u8', bandwidth: 700000, resolution: '640x360'),
      ];

      final merged = PlayerTrackQualityEnricher.mergeAnalyzedMasterTracks(
        existingTracks: const [line1Master, line2Backup],
        sourceTrack: line1Master,
        analyzedSubTracks: masterSubTracks,
      );

      expect(merged.active, same(line1Master));
      expect(merged.preferred.url, 'https://cdn-a.example/4k.m3u8');
      expect(merged.preferred.label, '4K');
      expect(merged.tracks.length, 6);
      expect(merged.tracks.first.label, '4K');
      expect(merged.tracks.any((t) => t.url == 'https://cdn-a.example/1080.m3u8'), isTrue);
      expect(merged.tracks.any((t) => t.url == 'https://cdn-a.example/720.m3u8'), isTrue);
      expect(merged.tracks.any((t) => t.url == 'https://cdn-a.example/360.m3u8'), isTrue);
      expect(merged.tracks.any((t) => t.url == 'https://cdn-b.example/720p.m3u8'), isTrue);

      expect(merged.tracks.any((t) => t.url == line1Master.url), isTrue);
      final menuLabels = PlayerTrackQualityEnricher.formatMenuLabels(merged.tracks);
      expect(menuLabels.first, '4K');
      expect(menuLabels.contains('1080P'), isTrue);
      expect(menuLabels.contains('360P'), isTrue);
      // 两条同为 720P 的线路自动区分展示，其余画质纯享呈现
      expect(menuLabels.where((l) => l.startsWith('720P · ')).length, 2);
    });

    test('discoverRemainingTracks enriches valid qualities and prunes dead 404/unreachable sources', () async {
      const active = M3u8Track(
        label: '1080P · 专线A',
        url: 'https://cdn-a.example/1080p.m3u8',
        bandwidth: 4500000,
        isDefault: true,
      );
      const rawLineB = M3u8Track(
        label: '专线B',
        url: 'https://lazy.example/lineB',
        bandwidth: 0,
      );
      const deadLineC = M3u8Track(
        label: '失效专线C',
        url: 'https://cdn-c.example/dead.m3u8',
        bandwidth: 0,
      );

      final discovery = await PlayerTrackQualityEnricher.discoverRemainingTracks(
        candidateTracks: const [active, rawLineB, deadLineC],
        activeTrack: active,
        resolveTrack: (track) async {
          if (track.url.contains('dead.m3u8')) return [track];
          return [M3u8Track(label: track.label, url: 'https://cdn-b.example/master.m3u8', bandwidth: 0)];
        },
        analyzeM3u8: (url, headers) async {
          if (url.contains('dead.m3u8')) return const [];
          return const [
            M3u8Track(label: '4K', url: 'https://cdn-b.example/4k.m3u8', bandwidth: 15000000, resolution: '3840x2160'),
            M3u8Track(label: '720P', url: 'https://cdn-b.example/720.m3u8', bandwidth: 2000000, resolution: '1280x720'),
          ];
        },
        probePlayableStream: (url, headers) async => !url.contains('dead'),
        isSensitiveAuthUrl: (_) => false,
        isCancelled: () => false,
      );

      final merged = PlayerTrackQualityEnricher.mergeDiscoveredTracks(
        currentTracks: const [active, rawLineB, deadLineC],
        activeTrack: active,
        replacementsByRawUrl: discovery.replacements,
        failedRawUrls: discovery.failedUrls,
      );

      expect(merged.length, 3);
      expect(merged.any((t) => t.url.contains('dead.m3u8')), isFalse);
      expect(merged.first.url, 'https://cdn-b.example/4k.m3u8');
      expect(merged.first.label, '4K');
      expect(merged[1].url, 'https://cdn-a.example/1080p.m3u8');
      expect(merged[2].url, 'https://cdn-b.example/720.m3u8');

      // 手动切换清晰度后保留先前全部可用画质，绝不因切换单条流丢失其余选项
      final afterSwitch = PlayerTrackQualityEnricher.mergePreservedTracksAfterSwitch(
        preservedTracks: merged,
        switchedFrom: merged[2],
        resolvedBatch: const [
          M3u8Track(label: '默认线路', url: 'https://cdn-b.example/720_fresh.m3u8', bandwidth: 2000000),
        ],
      );
      expect(afterSwitch.tracks.length, 3);
      expect(afterSwitch.tracks.any((t) => t.url == 'https://cdn-b.example/4k.m3u8'), isTrue);
      expect(afterSwitch.tracks.any((t) => t.url == 'https://cdn-a.example/1080p.m3u8'), isTrue);
      expect(afterSwitch.tracks.any((t) => t.url == 'https://cdn-b.example/720_fresh.m3u8'), isTrue);
      expect(afterSwitch.currentTrack?.label, '720P');

      final synced = PlayerTrackQualityEnricher.applyDecodedDimensionsToTracks(
        tracks: merged,
        currentTrack: const M3u8Track(label: '默认线路', url: 'https://cdn-a.example/1080p.m3u8', bandwidth: 0),
        width: 1920,
        height: 1080,
      );
      expect(synced.changed, isTrue);
      expect(synced.currentTrack?.label, '1080P');
    });

    testWidgets('PlayerTrackPickerSheet.showAnchoredMenu renders compact dropdown menu directly under pill without bottom sheet', (tester) async {
      final anchorKey = GlobalKey();
      const tracks = [
        M3u8Track(label: '4K', url: 'https://cdn.example/4k.m3u8', bandwidth: 14000000, isDefault: true),
        M3u8Track(label: '1080P', url: 'https://cdn.example/1080.m3u8', bandwidth: 4500000),
        M3u8Track(label: '720P', url: 'https://cdn.example/720.m3u8', bandwidth: 2000000),
      ];
      M3u8Track? selected;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: Builder(
                builder: (ctx) => Padding(
                  padding: const EdgeInsets.only(top: 16, right: 24),
                  child: GestureDetector(
                    key: anchorKey,
                    onTap: () => PlayerTrackPickerSheet.showAnchoredMenu(
                      context: ctx,
                      anchorKey: anchorKey,
                      tracks: tracks,
                      currentTrack: tracks[1],
                      onSelectTrack: (t) => selected = t,
                    ),
                    child: const Text('1080P'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('1080P'));
      await tester.pumpAndSettle();

      // 二级下拉菜单展开，而非「切换线路 / 清晰度」底部弹窗
      expect(find.text('切换线路 / 清晰度'), findsNothing);
      expect(find.text('4K'), findsOneWidget);
      expect(find.text('720P'), findsOneWidget);

      await tester.tap(find.text('4K'));
      await tester.pumpAndSettle();
      expect(selected?.url, 'https://cdn.example/4k.m3u8');
    });
  });

  group('Aggregation header cleans redundant description text', () {
    testWidgets('renders compact count & pill without verbose 多线融合择优 text', (tester) async {
      const aggViewport = HomeViewportAggregationResult(
        items: <RuleItem>[],
        fusedEpisodes: <FusedEpisodeItem>[],
        aggEnabled: true,
        potentialLines: 10,
        episodeCount: 24,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => HomeDetailAggregationHelper.buildAggregationToggleRow(
                context: ctx,
                viewport: aggViewport,
                ruleTitle: '测试影视',
                onToggle: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('共 24 集'), findsOneWidget);
      expect(find.text('聚合线路 (10线)'), findsOneWidget);
      expect(find.textContaining('多线融合择优'), findsNothing);
      expect(find.textContaining('已合并冗余'), findsNothing);
      expect(find.textContaining('当前显示原规则'), findsNothing);
    });
  });

  group('Playback startup speedup & fast-first fallback', () {
    tearDown(() {
      MultiLineRacingEngine.instance.debugResolveOverride = null;
      MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
    });

    test('resolveFallbackTracksFastFirst returns fastest valid track without waiting on hanging lines', () async {
      final request = Completer<void>();
      final slowDone = Completer<void>();
      const slowTrack = M3u8Track(label: '慢速嗅探', url: 'https://slow.example/play.html@lazyRule=.js:1', bandwidth: 0, isDefault: true);
      const fastTrack = M3u8Track(label: '1080P', url: 'https://fast.example/1080.m3u8@lazyRule=.js:2', bandwidth: 0);
      final failed = <String>{};

      final sw = Stopwatch()..start();
      final result = await PlayerTrackController.resolveFallbackTracksFastFirst(
        initialTracks: const [slowTrack, fastTrack],
        request: request,
        isCurrentEpisode: (req) => !req.isCompleted,
        failedTrackUrls: failed,
        resolveTrack: (track, req) async {
          if (track.url.contains('slow.example')) {
            await slowDone.future;
            return const [];
          }
          await Future.delayed(const Duration(milliseconds: 20));
          return const [M3u8Track(label: '1080P', url: 'https://cdn.example/fast_1080.m3u8', bandwidth: 0)];
        },
      );
      sw.stop();

      expect(result, isNotNull);
      expect(result!.chosen.url, 'https://cdn.example/fast_1080.m3u8');
      expect(sw.elapsedMilliseconds, lessThan(250));
      slowDone.complete();
    });

    test('MultiLineRacingEngine handles nested lazyRule hop and fast settlement within budget', () async {
      final engine = MultiLineRacingEngine.instance;
      engine.debugResolveOverride = (url) async {
        if (url.contains('hop1')) return 'https://cdn.example/hop2@lazyRule=.js:next';
        if (url.contains('hop2')) return 'https://cdn.example/final_1080.m3u8';
        await Future.delayed(const Duration(seconds: 3));
        return url;
      };
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async => (
        statusCode: 206,
        data: utf8.encode('#EXTM3U\n#EXTINF:5'),
        contentType: 'application/vnd.apple.mpegurl',
      );

      final payload = jsonEncode({
        'names': ['卡死线路', '极速二次跳转'],
        'urls': ['https://dead.example/hang.html', 'https://cdn.example/hop1@lazyRule=.js:first'],
      });

      final sw = Stopwatch()..start();
      final winner = await engine.raceMultiLinePlayback(rawPlayUrl: payload);
      sw.stop();

      expect(winner.isDirectlyPlayable, isTrue);
      expect(winner.playUrl, 'https://cdn.example/final_1080.m3u8');
      expect(sw.elapsedMilliseconds, lessThan(800));
    });
  });
}
