import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/player/active_media_coordinator.dart';
import 'package:deepcloud_mobile/core/player/line_health_memory.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_extractor.dart';
import 'package:deepcloud_mobile/core/player/player_launch_guard.dart';
import 'package:deepcloud_mobile/core/player/player_tv_sync_helper.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_aggregation_helper.dart';

RuleItem _ep(String title, String url, [ArticleColType col = ArticleColType.text4]) =>
    RuleItem(title: title, url: url, colType: col);

void main() {
  setUp(() {
    PlayerLaunchGuard.resetForTest();
    LineHealthMemory.instance.clear();
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    DeviceProfile.setNativeCapabilitiesForTest(null);
  });

  group('ActiveMediaCoordinator 音视频互斥与唯一性', () {
    test('claimVideoSlot 会暂停后台音频与前序非交接视频，PIP 交接不重复自杀', () {
      var audioPaused = 0;
      var firstVideoPaused = 0;
      var secondVideoPaused = 0;
      var pipClosed = 0;

      final coord = ActiveMediaCoordinator.instance;
      coord.registerAudioPauseHandler(() => audioPaused++);
      coord.registerPipCloseHandler(() => pipClosed++);

      final token1 = coord.claimVideoSlot(onPause: () => firstVideoPaused++);
      expect(audioPaused, 1);
      expect(firstVideoPaused, 0);

      final token2 = coord.claimVideoSlot(onPause: () => secondVideoPaused++);
      expect(firstVideoPaused, 1);
      expect(audioPaused, 2);

      final token3 = coord.claimVideoSlot(onPause: () {}, isHandoff: true);
      expect(secondVideoPaused, 0);
      expect(audioPaused, 3);

      coord.claimAudioSlot();
      expect(pipClosed, 0);
      expect(coord.isSlotActive(token3), isFalse);

      coord.releaseVideoSlot(token1);
      coord.releaseVideoSlot(token2);
      coord.releaseVideoSlot(token3);
    });

    test('PlayerLaunchGuard 并发与代次递增正确防止旧点击穿透', () async {
      final gate = Completer<void>();
      var entered = 0;
      late int firstGen;
      late int secondGen;

      final f1 = PlayerLaunchGuard.runGuardedAction(() async {
        entered++;
        firstGen = PlayerLaunchGuard.currentGeneration;
        await gate.future;
      }, dedupeKey: 'ep-1');

      final f2 = PlayerLaunchGuard.runGuardedAction(() async {
        entered++;
      }, dedupeKey: 'ep-1');

      gate.complete();
      await Future.wait([f1, f2]);
      expect(entered, 1);

      final f3 = PlayerLaunchGuard.runGuardedAction(() async {
        secondGen = PlayerLaunchGuard.currentGeneration;
      }, dedupeKey: 'ep-2');
      await f3;

      expect(secondGen, greaterThan(firstGen));
      expect(PlayerLaunchGuard.isCurrentGeneration(firstGen), isFalse);
      expect(PlayerLaunchGuard.isCurrentGeneration(secondGen), isTrue);
    });
  });

  group('MultiLineAggregator 聚合识别与容错增强', () {
    test('线路与选集之间含空行或排序控件，以及超过6字的长集名仍可正确聚合', () {
      final items = <RuleItem>[
        RuleItem(title: '极速线路 1080P', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '选集正序', url: 'hiker://empty@lazyRule=.js:refreshPage()', colType: ArticleColType.textCenter1),
        _ep('01 国语中字', 'https://cdn1.example.com/1.html', ArticleColType.text3),
        RuleItem(title: '', url: '', colType: ArticleColType.blankBlock),
        _ep('02 国语中字', 'https://cdn1.example.com/2.html', ArticleColType.text3),
        RuleItem(title: '备用线路2', url: 'hiker://empty', colType: ArticleColType.text1),
        _ep('01 国语中字', 'https://cdn2.example.com/1.html', ArticleColType.text3),
        _ep('02 国语中字', 'https://cdn2.example.com/2.html', ArticleColType.text3),
      ];

      final potential = MultiLineAggregator.countPotentialLines(items);
      expect(potential, greaterThanOrEqualTo(2));

      final fused = MultiLineAggregator.aggregateAndCollapseEpisodes(items, enabled: true);
      expect(fused.length, 2);
      expect(fused.first.backupSources.isNotEmpty, isTrue);
    });

    test('支持异构按钮混排及超过 16 个 Tab 的动态换线识别', () {
      final items = <RuleItem>[
        RuleItem(title: '播放线路', url: 'hiker://empty', colType: ArticleColType.text1),
        for (int i = 0; i < 18; i++)
          RuleItem(
            title: '专线${i + 1}',
            url: 'hiker://empty@lazyRule=.js:putVar("line","$i");refreshPage()',
            colType: i.isEven ? ArticleColType.scrollButton : ArticleColType.flexButton,
          ),
        _ep('第1集', 'https://v.example.com/play/1.mp4'),
      ];

      final det = MultiLineTabExtractor.detectTabLineControls(items);
      expect(det.hasTabLines, isTrue);
      expect(det.tabButtons.length, 18);
    });

    test('详情页存在输入框时只要包含多剧集或有效多线仍允许聚合净化', () {
      final frame = PageFrame(
        sessionId: 's1',
        rule: HikerRule(id: 'r1', title: '测试影视', url: 'https://test.example.com'),
        entry: 'detail',
        targetUrl: 'https://test.example.com/vod/1',
        pageTitle: '测试影视',
        items: [
          RuleItem(title: '快速跳集', url: 'hiker://empty', colType: ArticleColType.input),
          _ep('第1集', 'https://v.example.com/1.m3u8'),
          _ep('第2集', 'https://v.example.com/2.m3u8'),
        ],
      );
      expect(
        HomeDetailAggregationHelper.isAggregatableFrame(
          frame,
          frame.items,
          canPopStack: true,
          isFullscreenWebview: false,
        ),
        isTrue,
      );
    });
  });

  group('MultiLineRacingEngine Top-1 直启与 LineHealthMemory', () {
    test('Top-1 健康直连成功时不触发多余并发兜底请求且记住高分路线', () async {
      final probed = <String>[];
      MultiLineRacingEngine.instance.debugResolveOverride = (url) async => url;
      MultiLineRacingEngine.instance.debugHttpProbeOverride = (url, headers, token) async {
        probed.add(url);
        return (statusCode: 200, data: '#EXTM3U\n'.codeUnits, contentType: 'application/vnd.apple.mpegurl');
      };
      addTearDown(() {
        MultiLineRacingEngine.instance.debugResolveOverride = null;
        MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
      });

      const payload = '{"urls":["https://a.example.com/1.m3u8","https://b.example.com/2.m3u8"],"names":["官源1080P","备用源"]}';
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: payload,
        ruleTitle: 'test-rule',
        hedgedDelayMs: 600,
        overallTimeoutMs: 1500,
      );

      expect(winner.playUrl, 'https://a.example.com/1.m3u8');
      expect(probed, equals(['https://a.example.com/1.m3u8']));
      expect(
        LineHealthMemory.instance.scoreBonus(ruleTitle: 'test-rule', lineLabel: '官源1080P', url: 'https://a.example.com/1.m3u8'),
        greaterThan(0),
      );
    });
  });

  group('PlayerTvSyncHelper TV 端音画同步策略', () {
    test('TV 端启用首帧稳态预缓冲、mediacodec-copy 与紧步长同步，并支持 audio-delay 微调', () {
      final nonTvStream = PlayerTvSyncHelper.buildStreamingSyncOverrides(isTv: false, isWindows: false);
      expect(nonTvStream['cache-pause-initial'], 'no');
      expect(nonTvStream['hwdec'], 'auto-safe');
      expect(nonTvStream['hdr-compute-peak'], 'no');

      final winStream = PlayerTvSyncHelper.buildStreamingSyncOverrides(isTv: false, isWindows: true);
      expect(winStream['hwdec'], 'd3d11va,d3d11va-copy,auto-safe');

      final tvStream = PlayerTvSyncHelper.buildStreamingSyncOverrides(isTv: true);
      expect(tvStream['cache-pause-initial'], 'yes');
      expect(tvStream['cache-pause-wait'], '1.2');
      expect(tvStream['demuxer-lavf-probesize'], '524288');
      expect(tvStream['demuxer-lavf-analyzeduration'], '0.8');
      expect(tvStream['hwdec'], 'mediacodec-copy');

      final tvAv = PlayerTvSyncHelper.buildAvSyncProperties(isTv: true, audioDelaySeconds: 0.15);
      expect(tvAv['autosync'], '10');
      expect(tvAv['mc'], '0.05');
      expect(tvAv['audio-delay'], '0.15');
      expect(tvAv['framedrop'], 'vo');

      final phoneAv = PlayerTvSyncHelper.buildAvSyncProperties(isTv: false, rate: 1.0);
      expect(phoneAv['framedrop'], 'vo');
      expect(phoneAv['speed'], '1.00');

      expect(PlayerTvSyncHelper.resolveEffectiveHwdec(isTv: false, preferredMode: 'd3d11va'), 'd3d11va');
      expect(PlayerTvSyncHelper.resolveEffectiveHwdec(isTv: false, preferredMode: 'd3d11va-copy'), 'd3d11va-copy');
      expect(PlayerTvSyncHelper.resolveEffectiveHwdec(isTv: false, preferredMode: 'videotoolbox'), 'videotoolbox');
      expect(PlayerTvSyncHelper.resolveSoftwareDecodeThreads(isMobile: false, cpuCountOverride: 16), '0');
      expect(PlayerTvSyncHelper.resolveSoftwareDecodeThreads(isMobile: true, cpuCountOverride: 4), '4');
      expect(PlayerTvSyncHelper.resolveSoftwareDecodeThreads(isMobile: true, cpuCountOverride: 8), '6');
      expect(PlayerTvSyncHelper.buildHwdecOptions(isTv: false, isWindows: true, isApple: false).map((e) => e.mode), contains('d3d11va'));
      expect(PlayerTvSyncHelper.buildHwdecOptions(isTv: false, isWindows: false, isApple: true).map((e) => e.mode), contains('videotoolbox'));
      expect(PlayerTvSyncHelper.buildHwdecOptions(isTv: false, isWindows: false, isApple: false).map((e) => e.mode), contains('mediacodec'));
    });
  });
}
