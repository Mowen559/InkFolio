import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/racing_quality_policy.dart';

void main() {
  group('High-quality priority & multi-line track memory', () {
    tearDown(() {
      clearHikerMediaActionCache();
      debugExecuteMediaActionOverride = null;
      PlayerQualityMemory.instance.clearForTesting();
      MultiLineRacingEngine.instance.debugResolveOverride = null;
      MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
    });

    test('quality tiers dominate keyword tie-breakers so fast 720P never outscores 4K/1080P', () {
      final score4k = RacingQualityPolicy.scoreCandidateQuality(
        label: '4K',
        url: 'https://cdn-a.example/stream.m3u8',
      );
      final score1080 = RacingQualityPolicy.scoreCandidateQuality(
        label: '1080P',
        url: 'https://cdn-b.example/stream.m3u8',
      );
      final scoreFast720 = RacingQualityPolicy.scoreCandidateQuality(
        label: '腾讯极速秒播专线720P',
        url: 'https://cdn-c.example/720.m3u8',
      );
      final score360 = RacingQualityPolicy.scoreCandidateQuality(
        label: '流畅360P',
        url: 'https://cdn-d.example/360.m3u8',
      );

      expect(score4k, greaterThan(score1080));
      expect(score1080, greaterThan(scoreFast720));
      expect(scoreFast720, greaterThan(score360));
    });

    test('MultiLineRacingEngine waits within grace window for slower unresolved lazyRule 4K and preserves duplicate-labeled lines', () async {
      final engine = MultiLineRacingEngine.instance;
      engine.debugResolveOverride = (url) async {
        if (url.contains('line_a')) {
          await Future.delayed(const Duration(milliseconds: 140));
          return 'https://cdn.example/4k_hidden.m3u8';
        }
        await Future.delayed(const Duration(milliseconds: 15));
        return 'https://cdn.example/360p_fast.m3u8';
      };
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async => (
        statusCode: 206,
        data: utf8.encode('#EXTM3U\n#EXTINF:5'),
        contentType: 'application/vnd.apple.mpegurl',
      );

      final payload = jsonEncode({
        'names': ['默认线路', '默认线路'],
        'urls': [
          'https://site.example/play_line_a@lazyRule=.js:1',
          'https://site.example/play_line_b@lazyRule=.js:2',
        ],
      });

      final winner = await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        qualityGraceWindowMs: 400,
        overallTimeoutMs: 1500,
      );

      expect(winner.playUrl, 'https://cdn.example/4k_hidden.m3u8');
      expect(winner.candidateTracks.length, 2);
      expect(winner.candidateTracks.any((t) => t.url.contains('4k_hidden')), isTrue);
      expect(winner.candidateTracks.any((t) => t.url.contains('360p_fast')), isTrue);
    });

    test('discoverRemainingTracks preserves playable M3U8 line even if playlist fetch fails, while pruning dead 404', () async {
      const active = M3u8Track(label: '1080P', url: 'https://cdn-a.example/1080.m3u8', bandwidth: 4500000);
      const rawLineB = M3u8Track(label: '超清备线', url: 'https://lazy.example/b', bandwidth: 0);
      const rawLineC = M3u8Track(label: '失效线路', url: 'https://lazy.example/c', bandwidth: 0);

      final discovery = await PlayerTrackQualityEnricher.discoverRemainingTracks(
        candidateTracks: const [active, rawLineB, rawLineC],
        activeTrack: active,
        resolveTrack: (t) async {
          if (t.url.contains('/b')) {
            return [const M3u8Track(label: '720P', url: 'https://cdn-b.example/720.m3u8', bandwidth: 0)];
          }
          return [const M3u8Track(label: '失效', url: 'https://cdn-c.example/dead.m3u8', bandwidth: 0)];
        },
        analyzeM3u8: (url, headers) async => const [],
        probePlayableStream: (url, headers) async => !url.contains('dead'),
        isSensitiveAuthUrl: (_) => false,
        isCancelled: () => false,
      );

      final merged = PlayerTrackQualityEnricher.mergeDiscoveredTracks(
        currentTracks: const [active, rawLineB, rawLineC],
        activeTrack: active,
        replacementsByRawUrl: discovery.replacements,
        failedRawUrls: discovery.failedUrls,
      );

      expect(merged.length, 2);
      expect(merged.any((t) => t.url == 'https://cdn-b.example/720.m3u8'), isTrue);
      expect(merged.any((t) => t.url.contains('dead')), isFalse);
    });

    test('PlayerQualityMemory defaults highest quality, remembers user preference & multi-line episode tracks', () async {
      final memory = PlayerQualityMemory.instance;
      const tracks = [
        M3u8Track(label: '360P', url: 'https://cdn.example/360.m3u8', bandwidth: 700000),
        M3u8Track(label: '4K', url: 'https://cdn.example/4k.m3u8', bandwidth: 15000000),
        M3u8Track(label: '1080P', url: 'https://cdn.example/1080.m3u8', bandwidth: 4500000),
      ];

      expect(PlayerQualityMemory.pickBestOrPreferredTrack(tracks).label, '4K');

      memory.rememberEpisodeTracks(
        ruleTitle: '测试规则',
        detailUrl: 'https://site/detail/1',
        rawPlayUrl: 'raw-ep-1',
        tracks: tracks,
        activeTrack: tracks[1],
      );
      final recalled = memory.recallEpisodeTracks(
        ruleTitle: '测试规则',
        detailUrl: 'https://site/detail/1',
        rawPlayUrl: 'raw-ep-1',
      );
      expect(recalled, isNotNull);
      expect(recalled!.tracks.map((t) => t.label).toList(), ['4K', '1080P', '360P']);

      await memory.rememberUserSelectedQuality(
        tracks[2],
        ruleTitle: '测试规则',
        detailUrl: 'https://site/detail/1',
      );
      final pref = await memory.loadPreferredQuality(
        ruleTitle: '测试规则',
        detailUrl: 'https://site/detail/1',
      );
      expect(pref, '1080P');
      expect(PlayerQualityMemory.pickBestOrPreferredTrack(tracks, preferredQuality: pref).label, '1080P');

      expect(
        PlayerQualityMemory.shouldAutoUpgrade(
          current: tracks[0],
          candidate: tracks[1],
          manualLocked: false,
        ),
        isTrue,
      );
      expect(
        PlayerQualityMemory.shouldAutoUpgrade(
          current: tracks[0],
          candidate: tracks[1],
          manualLocked: true,
        ),
        isFalse,
      );
    });

    test('resolveHikerMediaAction coalesces concurrent calls and hits short TTL cache unless bypassCache is true', () async {
      int execCount = 0;
      debugExecuteMediaActionOverride = (url) async {
        execCount++;
        await Future.delayed(const Duration(milliseconds: 30));
        return 'https://cdn.example/resolved_$execCount.m3u8';
      };

      const lazyUrl = "https://site.example/ep1@lazyRule=.js:'ok'";
      final concurrent = await Future.wait([
        resolveHikerMediaAction(lazyUrl, ruleTitle: '动漫共和国', detailUrl: 'd1', position: 0),
        resolveHikerMediaAction(lazyUrl, ruleTitle: '动漫共和国', detailUrl: 'd1', position: 0),
        resolveHikerMediaAction(lazyUrl, ruleTitle: '动漫共和国', detailUrl: 'd1', position: 0),
      ]);
      expect(concurrent, everyElement('https://cdn.example/resolved_1.m3u8'));
      expect(execCount, 1);

      final cachedHit = await resolveHikerMediaAction(lazyUrl, ruleTitle: '动漫共和国', detailUrl: 'd1', position: 0);
      expect(cachedHit, 'https://cdn.example/resolved_1.m3u8');
      expect(execCount, 1);

      final freshBypass = await resolveHikerMediaAction(
        lazyUrl,
        ruleTitle: '动漫共和国',
        detailUrl: 'd1',
        position: 0,
        bypassCache: true,
      );
      expect(freshBypass, 'https://cdn.example/resolved_2.m3u8');
      expect(execCount, 2);
    });

    test('MultiLineRacingEngine onTimeout promotes highest-quality resolved snapshot instead of falling back to raw lazyRule', () async {
      final engine = MultiLineRacingEngine.instance;
      engine.debugResolveOverride = (url) async {
        await Future.delayed(const Duration(milliseconds: 20));
        if (url.contains('line_a')) return 'https://cdn.example/4k_slow_probe.mp4';
        return 'https://cdn.example/720p_slow_probe.m3u8';
      };
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async {
        await Future.delayed(const Duration(milliseconds: 600));
        return (
          statusCode: 206,
          data: [1, 2, 3],
          contentType: 'video/mp4',
        );
      };

      final payload = jsonEncode({
        'names': ['线路1', '线路2'],
        'urls': [
          'https://site.example/line_b@lazyRule=.js:1',
          'https://site.example/line_a@lazyRule=.js:2',
        ],
      });

      final winner = await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        overallTimeoutMs: 120,
      );
      expect(winner.isDirectlyPlayable, isTrue);
      expect(winner.playUrl, 'https://cdn.example/4k_slow_probe.mp4');
    });
  });
}
