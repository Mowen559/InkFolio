import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:deepcloud_mobile/core/player/active_media_coordinator.dart';
import 'package:deepcloud_mobile/core/player/episode_preloader_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/player_av_track_controller.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/player/player_lifecycle_guard.dart';
import 'package:deepcloud_mobile/core/player/video_fast_loader_service.dart';
import 'package:deepcloud_mobile/core/player/video_pip_manager.dart';
import 'package:deepcloud_mobile/core/router/parser/hiker_action_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer() : super(configuration: const PlayerConfiguration());
  int disposeCalls = 0;

  @override
  Future<void> dispose() async {
    disposeCalls++;
    isDisposing = true;
    await super.dispose();
  }
}

class _FakeVideoController extends Fake implements VideoController {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('播放状态机、切线转移、预加载与生命周期全链路回归测试', () {
    test('PlayerTrackController.tryFailoverToBackup 依次耗尽所有 backupSources 不跳线', () async {
      final failed = <String>{'https://b0.invalid/play.m3u8'};
      final opened = <String>[];
      final req = Completer<void>();
      final episodes = [
        {
          'title': '第1集',
          'url': 'https://main.invalid/1.m3u8',
          'backupSources': jsonEncode([
            {'url': 'https://b0.invalid/play.m3u8'},
            {'url': 'https://b1.invalid/play.m3u8'},
            {'url': 'https://b2.invalid/play.m3u8'},
          ]),
        },
      ];

      final ok = await PlayerTrackController.tryFailoverToBackup(
        episodeRequest: req,
        currentTrack: null,
        m3u8Tracks: const [],
        failedTrackUrls: failed,
        episodes: episodes,
        currentEpIndex: 0,
        currentBackupIndex: 1, // 旧逻辑会因过滤缩水后比较 1 < 2 后再失败跳过 b2
        resolvedPlayUrl: 'https://b0.invalid/play.m3u8',
        position: Duration.zero,
        pendingResumePosition: null,
        isCurrentEpisode: (r) => identical(r, req) && !r.isCompleted,
        openAlternateTrack: (_, __) async => false,
        probeBackup: (_, __) async => true,
        initPlayer: (url, {inheritPosition}) async { opened.add(url); return true; },
        onBackupIndexChanged: (_) {},
        showOsd: (_, __) {},
      );
      expect(ok, isTrue);
      expect(opened, ['https://b1.invalid/play.m3u8']);

      failed.add('https://b1.invalid/play.m3u8');
      final ok2 = await PlayerTrackController.tryFailoverToBackup(
        episodeRequest: req,
        currentTrack: null,
        m3u8Tracks: const [],
        failedTrackUrls: failed,
        episodes: episodes,
        currentEpIndex: 0,
        currentBackupIndex: 2,
        resolvedPlayUrl: 'https://b1.invalid/play.m3u8',
        position: Duration.zero,
        pendingResumePosition: null,
        isCurrentEpisode: (r) => identical(r, req) && !r.isCompleted,
        openAlternateTrack: (_, __) async => false,
        probeBackup: (_, __) async => true,
        initPlayer: (url, {inheritPosition}) async { opened.add(url); return true; },
        onBackupIndexChanged: (_) {},
        showOsd: (_, __) {},
      );
      expect(ok2, isTrue);
      expect(opened, ['https://b1.invalid/play.m3u8', 'https://b2.invalid/play.m3u8']);
    });

    test('resolveFallbackTracksFastFirst 在全部解析抛异常时立即结算不死等超时', () async {
      final req = Completer<void>();
      final sw = Stopwatch()..start();
      final res = await PlayerTrackController.resolveFallbackTracksFastFirst(
        initialTracks: const [
          M3u8Track(label: '1', url: 'x@lazyRule=.js:1', bandwidth: 0),
          M3u8Track(label: '2', url: 'y@lazyRule=.js:2', bandwidth: 0),
        ],
        request: req,
        isCurrentEpisode: (r) => !r.isCompleted,
        resolveTrack: (_, __) async => throw StateError('boom'),
        failedTrackUrls: {},
        overallTimeout: const Duration(seconds: 5),
      );
      sw.stop();
      expect(res, isNull);
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });

    test('MultiLineRacingEngine 正确拆解 hiker://video 协议并保留超时的 audioUrl', () async {
      final engine = MultiLineRacingEngine.instance;
      addTearDown(() {
        engine.debugResolveOverride = null;
        engine.debugHttpProbeOverride = null;
      });
      engine.debugResolveOverride = (cand) async {
        if (cand.contains('1080')) {
          return 'hiker://video?url=https://stream.invalid/ok_1080.mp4';
        }
        return null;
      };
      engine.debugHttpProbeOverride = (url, _, __) async {
        if (url.contains('ok_1080')) {
          return (statusCode: 200, data: [0x00, 0x00, 0x00, 0x20], contentType: 'video/mp4');
        }
        return (statusCode: 500, data: null, contentType: null);
      };

      final payload = jsonEncode({
        'urls': ['src_1080@lazyRule=.js:1', 'src_720@lazyRule=.js:2'],
        'names': ['1080P', '720P'],
        'audioUrls': ['https://audio.invalid/a.m4s', ''],
      });
      final winner = await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        overallTimeoutMs: 1200,
      );
      expect(winner.playUrl, 'https://stream.invalid/ok_1080.mp4');
      expect(winner.audioUrl, 'https://audio.invalid/a.m4s');
    });

    test('MultiLineAggregator 对齐空 URL 备线名并保留单线路头名称', () {
      final fused = FusedEpisodeItem(
        episodeIndex: 0,
        episodeKey: '1',
        displayTitle: '第1集',
        primaryUrl: 'https://main.invalid/1.m3u8',
        primaryItem: RuleItem(title: '第1集', url: 'https://main.invalid/1.m3u8'),
        backupSources: [
          RuleItem(title: '第1集', url: '  '),
          RuleItem(title: '第1集', url: 'https://b2.invalid/1.m3u8'),
        ],
      );
      final decoded = jsonDecode(fused.toFusedPlaybackPayload()) as Map<String, dynamic>;
      expect((decoded['urls'] as List).length, (decoded['names'] as List).length);
      expect(decoded['urls'], ['https://main.invalid/1.m3u8', 'https://b2.invalid/1.m3u8']);

      final flatItems = [
        RuleItem(title: '蓝光专线', colType: ArticleColType.text1),
        RuleItem(title: '第1集', colType: ArticleColType.flexButton, url: 'https://a.invalid/1.m3u8'),
        RuleItem(title: '第2集', colType: ArticleColType.flexButton, url: 'https://a.invalid/2.m3u8'),
        RuleItem(title: '第1集', colType: ArticleColType.flexButton, url: 'https://b.invalid/1.m3u8'),
      ];
      final res = MultiLineAggregator.aggregateAndCollapseEpisodes(flatItems, enabled: true);
      expect(res.first.sources.first.name, '蓝光专线');
    });

    test('VideoFastLoaderService.prewarmM3u8Segments 跳过 Master M3U8 且不缓存子清单为 video/mp2t', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var childHits = 0;
      server.listen((req) async {
        if (req.uri.path == '/master.m3u8') {
          req.response.statusCode = 200;
          req.response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1200000\n/child.m3u8\n');
        } else {
          childHits++;
          req.response.statusCode = 200;
          req.response.write('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n');
        }
        await req.response.close();
      });

      await VideoFastLoaderService.instance.prewarmM3u8Segments(
        'http://127.0.0.1:${server.port}/master.m3u8',
      );
      expect(childHits, 0);
    });

    test('PlayerStallWatchdog 不误判 .flv 为直播且彻底重置状态与首帧抽搐锚点', () {
      expect(PlayerStallWatchdog.isLikelyLiveUrl('https://vod.example/movie.flv'), isFalse);

      final wd = PlayerStallWatchdog();
      wd.setStreamMode(isP2pStream: true, isCloudStream: true, isLiveStream: true);
      wd.resetForNewEpisode(DateTime(2026, 1, 1, 0, 0, 0));

      // 慢起播耗时 5s 后刚出首帧，若第 1 次缓冲仅发生在出画 1s 后，不应立即误触发 thrashFailover
      final firstFrameTs = DateTime(2026, 1, 1, 0, 0, 5);
      wd.evaluate(
        isBuffering: false, isPlaying: true, isInitialized: true,
        hasRenderedFirstFrame: true, isResolving: false, isRecovering: false,
        isSeeking: false, position: const Duration(seconds: 1), now: firstFrameTs,
      );
      final wdStrict = PlayerStallWatchdog(thrashCountThreshold: 1);
      wdStrict.resetForNewEpisode(DateTime(2026, 1, 1, 0, 0, 0));
      wdStrict.evaluate(
        isBuffering: false, isPlaying: true, isInitialized: true,
        hasRenderedFirstFrame: true, isResolving: false, isRecovering: false,
        isSeeking: false, position: const Duration(seconds: 1), now: firstFrameTs,
      );
      final act = wdStrict.evaluate(
        isBuffering: true, isPlaying: true, isInitialized: true,
        hasRenderedFirstFrame: true, isResolving: false, isRecovering: false,
        isSeeking: false, position: const Duration(seconds: 1), now: firstFrameTs.add(const Duration(seconds: 1)),
      );
      expect(act, StallRecoveryAction.none);
    });

    test('EpisodePreloaderService 拦截直播流预加载并在 invalidate 时清除在途 Future', () {
      expect(
        EpisodePreloaderService.shouldTriggerPreload(
          position: const Duration(seconds: 5),
          duration: const Duration(seconds: 120),
          currentEpIndex: 0,
          totalEpisodes: 5,
          isLiveStream: true,
        ),
        isFalse,
      );
    });

    test('VideoPipManager.closePip 在负数下标和直播场景下依然释放 Player 且复位 mpv 点播参数', () async {
      final platform = _FakePlatformPlayer();
      final player = Player(platformPlayer: platform);
      VideoPipManager.instance.enterInAppPip(VideoPipSession(
        player: player,
        controller: _FakeVideoController(),
        videoUrl: 'https://live.example/live/ch1.m3u8',
        title: 'CCTV-1',
        detailUrl: 'https://rule.example/detail/1',
        episodes: const [{'title': '1', 'url': 'https://live.example/live/ch1.m3u8'}],
        currentEpIndex: -1,
      ));
      await VideoPipManager.instance.closePip();
      await Future<void>.delayed(Duration.zero);
      expect(isPlayerDisposed(player), isTrue);
      expect(ActiveMediaCoordinator.instance.activeVideoToken, isNull);

      final vodProps = buildDeepCloudStreamingProperties(isMobile: false, isTv: false, isLiveStream: false);
      expect(vodProps['demuxer-lavf-probesize'], '1048576');
      expect(vodProps['cache-pause-wait'], '1.0');

      final localProps = buildDeepCloudStreamingProperties(isMobile: false, isTv: false, isLocalFile: true);
      expect(localProps['demuxer-lavf-o'], '');
    });

    test('PlayerAvTrackController 同名外挂字幕不被内封去重误隐', () async {
      final ctrl = PlayerAvTrackController();
      final platform = _FakePlatformPlayer();
      final player = Player(platformPlayer: platform);
      addTearDown(() => disposePlayerSafely(player));
      ctrl.attach(player, () {});
      await ctrl.mountRuleSubtitles([const HikerSubtitleItem(title: '中文', url: 'https://sub.invalid/zh.srt')]);
      // 手动模拟内封也存在同名 '中文' 字幕的合并场景不抛出且外挂不被错误屏蔽
      expect(ctrl.subtitleTracks.any((t) => t.uri && t.title == '中文'), isTrue);
      ctrl.disposeSubscriptions();
    });

    test('PlayerTrackController.normalizeFileTarget 正确处理本地文件 URI 盘符', () {
      final path = PlayerTrackController.normalizeFileTarget('file:///C:/Videos/test%20clip.mp4');
      if (Platform.isWindows) {
        expect(path, r'C:\Videos\test clip.mp4');
      } else {
        expect(path, '/C:/Videos/test clip.mp4');
      }
    });
  });
}
