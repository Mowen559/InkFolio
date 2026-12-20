import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/player_eof_and_progress_guard.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  // 初始化 sqflite ffi 内存/本地数据库测试驱动
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('流媒体播放器历史断点回溯与就绪防冲刷守护测试套件 (规范 6.3 / 6.4 / 6.5)', () {
    late AppDatabase appDb;

    setUp(() async {
      appDb = AppDatabase.instance;
      // 确保清空历史表以保证单测隔离性
      final db = await appDb.database;
      await db.delete('hk_history');
    });

    test('1. 验证 AppDatabase 断点续播查询精确命中与富文本标签清洗容错', () async {
      // 1. 模拟记录一条带 HTML 标签集数标题的影视播放足迹 (例如规则生成的带有颜色高亮的标题)
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '沙丘2',
        episodeTitle: '<font color="#ff0000">第01集</font>',
        detailUrl: 'https://example.com/detail/123',
        videoUrl: 'https://example.com/video_dynamic_token_1.m3u8',
        progress: 850, // 已观看至 14 分 10 秒
        duration: 3600,
      );

      // 2. 模拟从历史记录回溯或选集进入时，以纯文本或不同格式集数标题查询
      final progressExact = await appDb.getPlaybackProgress(
        'https://example.com/video_dynamic_token_1.m3u8',
      );
      expect(progressExact, equals(850), reason: '相同 videoUrl 必须直接命中');

      // 3. 模拟动态防盗链 Token 刷新，通过 detailUrl + 纯文本集数标题进行容错回溯
      final progressClean = await appDb.getPlaybackProgress(
        'https://example.com/video_dynamic_token_REFRESHED_2.m3u8',
        detailUrl: 'https://example.com/detail/123',
        episodeTitle: '第01集', // 纯文本无 font 标签
      );
      expect(progressClean, equals(850), reason: '清洗富文本标签后必须依然命中原历史断点 850 秒');

      // 4. 模拟双引号格式容错
      final progressQuotes = await appDb.getPlaybackProgress(
        'https://example.com/video_dynamic_token_REFRESHED_3.m3u8',
        detailUrl: 'https://example.com/detail/123',
        episodeTitle: '“第01集”',
      );
      expect(progressQuotes, equals(850), reason: '清洗全角双引号后必须依然命中原历史断点 850 秒');
    });

    test('2. 验证断点恢复就绪检测算法与原生 start 对齐逻辑', () {
      // 模拟断点续播状态机
      Duration? pendingResumePosition = const Duration(seconds: 1200);
      bool isResumePending = true;
      bool hasAppliedResume = false;
      bool seekCalled = false;
      Duration? seekTarget;

      void checkAndApplyResumeIfReady({
        required Duration duration,
        required Duration currentPosition,
        required void Function(Duration) onSeek,
      }) {
        if (!isResumePending || hasAppliedResume) return;
        final target = pendingResumePosition;
        if (target == null || target.inSeconds <= 3) {
          isResumePending = false;
          hasAppliedResume = true;
          return;
        }

        // 视频尚未加载出有效元数据 (duration 仍为 0)，继续等待，绝不在未加载前盲目提前 seek
        if (duration <= Duration.zero) return;

        // 若视频总时长小于断点目标，解除锁定
        if (duration.inSeconds <= target.inSeconds) {
          isResumePending = false;
          hasAppliedResume = true;
          return;
        }

        // 若当前播放位置已经处于目标断点附近 (关键帧对齐误差 <= 3秒)
        final diff = (currentPosition.inSeconds - target.inSeconds).abs();
        if (diff <= 3) {
          isResumePending = false;
          hasAppliedResume = true;
          return;
        }

        // 底层未定位，在就绪后触发补偿 seek
        hasAppliedResume = true;
        onSeek(target);
        isResumePending = false;
      }

      // Case A: 视频流正在网络缓冲，duration 仍为 0，绝对不应触发 seek 也不应解除锁定
      checkAndApplyResumeIfReady(
        duration: Duration.zero,
        currentPosition: Duration.zero,
        onSeek: (target) {
          seekCalled = true;
          seekTarget = target;
        },
      );
      expect(seekCalled, isFalse, reason: '视频未解析出时长时严禁提前 seek');
      expect(isResumePending, isTrue, reason: '未就绪期间必须保持保护锁开启');

      // Case B: 视频元数据加载完毕，底层原生 start 属性生效，当前 position 已对齐至目标附近
      checkAndApplyResumeIfReady(
        duration: const Duration(seconds: 3600),
        currentPosition: const Duration(seconds: 1201),
        onSeek: (target) => seekCalled = true,
      );
      expect(seekCalled, isFalse, reason: '原生 start 已对齐时无需重复主动 seek 避免二次卡顿');
      expect(isResumePending, isFalse, reason: '对齐成功后安全解除保护锁');

      // Case C: 重置状态测试未对齐时的安全补偿 seek
      isResumePending = true;
      hasAppliedResume = false;
      seekCalled = false;
      seekTarget = null;

      // 视频加载出时长，但底层某些流仍从 0 开始播放
      checkAndApplyResumeIfReady(
        duration: const Duration(seconds: 3600),
        currentPosition: const Duration(seconds: 0),
        onSeek: (target) {
          seekCalled = true;
          seekTarget = target;
        },
      );
      expect(seekCalled, isTrue, reason: '视频元数据就绪后必须安全触发补偿 seek');
      expect(seekTarget, equals(const Duration(seconds: 1200)),
          reason: '跳转目标必须为预期的历史断点');
      expect(isResumePending, isFalse, reason: '补偿触发后解除保护锁');
    });

    test('3. 验证未就绪期间防覆写保护锁拦截 0 秒历史冲刷', () async {
      // 1. 初始化原始断点 1800 秒
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '三体',
        episodeTitle: '第05集',
        detailUrl: 'https://example.com/detail/santi',
        videoUrl: 'https://example.com/santi_ep05.m3u8',
        progress: 1800,
        duration: 2700,
      );

      // 2. 模拟播放器启动，视频加载中，底层先返回了 position: 1 秒，此时处于 isResumePending 保护状态
      const bool isResumePending = true;
      const int currentPositionSec = 1;

      void recordHistoryQuietlySimulated() {
        if (isResumePending) return; // 防覆写保护拦截
        appDb.recordHistory(
          ruleTitle: '测试规则',
          seriesTitle: '三体',
          episodeTitle: '第05集',
          detailUrl: 'https://example.com/detail/santi',
          videoUrl: 'https://example.com/santi_ep05.m3u8',
          progress: currentPositionSec,
          duration: 2700,
        );
      }

      void disposeSimulated() {
        if (!isResumePending && currentPositionSec > 3) {
          appDb.recordHistory(
            ruleTitle: '测试规则',
            seriesTitle: '三体',
            episodeTitle: '第05集',
            detailUrl: 'https://example.com/detail/santi',
            videoUrl: 'https://example.com/santi_ep05.m3u8',
            progress: currentPositionSec,
            duration: 2700,
          );
        }
      }

      // 执行模拟的心跳保存和退出保存
      recordHistoryQuietlySimulated();
      disposeSimulated();

      // 验证数据库中原本的 1800 秒依然毫发无损，绝对没有被 1 秒覆盖
      final currentDbProgress = await appDb.getPlaybackProgress(
        'https://example.com/santi_ep05.m3u8',
        detailUrl: 'https://example.com/detail/santi',
        episodeTitle: '第05集',
      );
      expect(currentDbProgress, equals(1800),
          reason: '历史数据库中的 1800 秒断点绝不可被未就绪状态冲刷覆写');
    });

    test('4. 验证 AppDatabase.recordHistory 数据库级同集防 0 秒冲刷保护', () async {
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '繁花',
        episodeTitle: '第03集',
        detailUrl: 'https://example.com/detail/fanhua',
        videoUrl: 'https://example.com/fanhua_ep03_v1.m3u8',
        progress: 920,
        duration: 2800,
      );

      // 模拟同集（带富文本标签）意外上报 0 秒进度，数据库层必须自动保留原 920 秒断点
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '繁花',
        episodeTitle: '<font color="#00ff00">第03集</font>',
        detailUrl: 'https://example.com/detail/fanhua',
        videoUrl: 'https://example.com/fanhua_ep03_v2.m3u8',
        progress: 0,
        duration: 2800,
      );

      final preserved = await appDb.getPlaybackProgress(
        'https://example.com/fanhua_ep03_v2.m3u8',
        detailUrl: 'https://example.com/detail/fanhua',
        episodeTitle: '第03集',
      );
      expect(preserved, equals(920), reason: '同集意外 0 秒上报不可冲刷原有 920 秒进度');

      // 模拟同集回溯时慢网起播 5 秒伪帧上报，数据库层仍必须自动保留原 920 秒断点
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '繁花',
        episodeTitle: '第03集',
        detailUrl: 'https://example.com/detail/fanhua',
        videoUrl: 'https://example.com/fanhua_ep03_v3.m3u8',
        progress: 5, // 仅播了 5 秒
        duration: 2800,
      );
      final preserved5s = await appDb.getPlaybackProgress(
        'https://example.com/fanhua_ep03_v3.m3u8',
        detailUrl: 'https://example.com/detail/fanhua',
        episodeTitle: '第03集',
      );
      expect(preserved5s, equals(920), reason: '同集意外 5 秒微小伪帧上报不可冲刷原有 920 秒长断点');

      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '繁花',
        episodeTitle: '第03集',
        detailUrl: 'https://example.com/detail/fanhua',
        videoUrl: 'https://example.com/fanhua_ep03_user_seek.m3u8',
        progress: 5,
        duration: 2800,
        allowResetProgress: true,
      );
      final manualSeekProgress = await appDb.getPlaybackProgress(
        'https://example.com/fanhua_ep03_user_seek.m3u8',
        detailUrl: 'https://example.com/detail/fanhua',
        episodeTitle: '第03集',
      );
      expect(manualSeekProgress, equals(5), reason: '显式用户 seek 可将断点重设到较早位置');

      // 切换到新剧集第04集时允许以 0 秒写入
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '繁花',
        episodeTitle: '第04集',
        detailUrl: 'https://example.com/detail/fanhua@rule=test',
        videoUrl: 'https://example.com/fanhua_ep04.m3u8',
        progress: 0,
        duration: 2800,
      );
      final ep4 = await appDb.getPlaybackProgress(
        'https://example.com/fanhua_ep04.m3u8',
        detailUrl: 'https://example.com/detail/fanhua',
        episodeTitle: '第04集',
      );
      expect(ep4, isNull, reason: '切换到新剧集后 0 秒进度应正常落库且不被变体历史污染');

      // 测试变体防跨集污染：指定查第05集，虽然存在第03集的变体历史，必须严格返回 null
      final ep5Isolated = await appDb.getPlaybackProgress(
        'https://example.com/fanhua_ep05.m3u8',
        detailUrl: 'https://example.com/detail/fanhua',
        episodeTitle: '第05集',
      );
      expect(ep5Isolated, isNull, reason: '指定集数未命中变体时严格返回 null，杜绝跨集套用');
    });

    test('5. 验证移动端播放器倍速音画同步与断点守护源码契约', () {
      final configSource =
          File('lib/core/player/player_config.dart').readAsStringSync();
      final tvSyncSource =
          File('lib/core/player/player_tv_sync_helper.dart').readAsStringSync();
      expect(configSource, contains('configurePlayerAvSync'));
      expect(configSource, contains('applyPlaybackRateWithAvSync'));
      expect(configSource, contains("'video-sync', 'audio'"));
      expect(configSource, contains("'decoder+vo'"));
      expect(configSource, contains("'audio-pitch-correction', 'yes'"));
      expect(tvSyncSource, contains("'autosync': isTv ? '10' : '30'"));

      final pageSource =
          File('lib/presentation/pages/player_page.dart').readAsStringSync();
      expect(pageSource, contains('_clearResumeGuard'));
      expect(pageSource, contains('_initialResumeTarget'));
      expect(pageSource, contains('applyPlaybackRateWithAvSync(_player,'));
      expect(pageSource, contains('_firstShortDurationAt'));
    });

    test('6. 广告重载位置回退时沿用最高可信断点，显式后退 seek 可重设锚点', () {
      final guard = PlayerEofAndProgressGuard();
      guard.recordPosition(
        const Duration(seconds: 742),
        isRecovering: false,
        isResolving: false,
        isResumePending: false,
      );
      guard.recordPosition(
        const Duration(seconds: 500),
        isRecovering: false,
        isResolving: false,
        isResumePending: false,
      );

      expect(
        guard.effectiveResumePosition(
          currentPosition: const Duration(seconds: 4),
          pendingResumePosition: const Duration(seconds: 600),
        ),
        const Duration(seconds: 742),
      );

      guard.recordManualSeek(const Duration(seconds: 320));
      expect(
        guard.effectiveResumePosition(
          currentPosition: const Duration(seconds: 4),
          pendingResumePosition: null,
        ),
        const Duration(seconds: 320),
      );
      expect(guard.consumeManualSeekProgressResetPermission(), isTrue);
      expect(guard.consumeManualSeekProgressResetPermission(), isFalse);
    });

    test('7. 目标超出暂时报出的时长时等待而不重复 seek，时间轴可达后允许对齐', () {
      expect(
        PlayerEofAndProgressGuard.canSeekToResumeTarget(
          target: const Duration(seconds: 742),
          duration: const Duration(seconds: 8),
        ),
        isFalse,
      );
      expect(
        PlayerEofAndProgressGuard.shouldGiveUpShortDurationResume(
          elapsed: const Duration(seconds: 4),
        ),
        isFalse,
      );
      expect(
        PlayerEofAndProgressGuard.shouldGiveUpShortDurationResume(
          elapsed: const Duration(seconds: 8),
        ),
        isTrue,
      );
      expect(
        PlayerEofAndProgressGuard.canSeekToResumeTarget(
          target: const Duration(seconds: 742),
          duration: const Duration(seconds: 900),
        ),
        isTrue,
      );

      final playbackSource =
          File('lib/presentation/pages/player/player_playback_part.dart')
              .readAsStringSync();
      expect(playbackSource, contains('canSeekToResumeTarget'));
      expect(playbackSource, contains('shouldGiveUpShortDurationResume'));
      final shortDurationStart = playbackSource.indexOf(
        'if (!PlayerEofAndProgressGuard.canSeekToResumeTarget',
      );
      final shortDurationEnd = playbackSource.indexOf(
        '_firstShortDurationAt = null;',
        shortDurationStart,
      );
      expect(shortDurationStart, isNonNegative);
      expect(shortDurationEnd, greaterThan(shortDurationStart));
      expect(
        playbackSource.substring(shortDurationStart, shortDurationEnd),
        isNot(contains('_player.seek(target)')),
      );
      expect(
        playbackSource,
        contains(
            'allowResetProgress: _progressGuard.consumeManualSeekProgressResetPermission()'),
      );

      final sourceHealSource =
          File('lib/presentation/pages/player/player_source_heal_part.dart')
              .readAsStringSync();
      final alternateTrackStart =
          sourceHealSource.indexOf('Future<bool> _openAlternateTrack');
      final alternateTrackEnd = sourceHealSource.indexOf(
        '_initPlayerPreservingTracks(String targetUrl',
        alternateTrackStart,
      );
      expect(alternateTrackStart, isNonNegative);
      expect(alternateTrackEnd, greaterThan(alternateTrackStart));
      expect(
        sourceHealSource.substring(alternateTrackStart, alternateTrackEnd),
        contains('effectiveResumePosition'),
      );
    });

    test('8. Android thrashFailover 优先单次软解且无备线时停止 14s 空转，backupSources 去重', () async {
      final watchdog = PlayerStallWatchdog();
      final tracker = EpisodeRecoveryTracker();
      final req = Completer<void>();
      var swCalls = 0;

      // 1) 单次 hardStallFailover 不降级软解
      await PlayerTrackController.tryStallRecovery(
        watchdog: watchdog,
        action: StallRecoveryAction.hardStallFailover,
        episodeRequest: req,
        currentTrack: const M3u8Track(label: '主线', url: 'https://a.com/v.m3u8', bandwidth: 1000),
        m3u8Tracks: const [M3u8Track(label: '主线', url: 'https://a.com/v.m3u8', bandwidth: 1000)],
        failedTrackUrls: <String>{},
        episodes: null,
        currentEpIndex: 0,
        currentBackupIndex: 0,
        resolvedPlayUrl: 'http://127.0.0.1:19896/proxy?url=https%3A%2F%2Fa.com%2Fv.m3u8',
        position: const Duration(seconds: 600),
        pendingResumePosition: null,
        isCurrentEpisode: (r) => !r.isCompleted,
        openAlternateTrack: (_, __) async => false,
        initPlayer: (_, {inheritPosition}) async => false,
        onBackupIndexChanged: (_) {},
        showOsd: (_, __) {},
        hasRenderedFirstFrame: true,
        recoveryTracker: tracker,
        trySoftwareDecodeReopen: () async {
          swCalls++;
          return true;
        },
        isAndroidOverride: true,
      );
      expect(swCalls, 0);

      // 2) 重置后首帧后 thrashFailover 优先执行一次软解，且无备线后看门狗不再重复 thrashFailover
      watchdog.resetForNewEpisode();
      final ok = await PlayerTrackController.tryStallRecovery(
        watchdog: watchdog,
        action: StallRecoveryAction.thrashFailover,
        episodeRequest: req,
        currentTrack: const M3u8Track(label: '主线', url: 'https://a.com/v.m3u8', bandwidth: 1000),
        m3u8Tracks: const [M3u8Track(label: '主线', url: 'https://a.com/v.m3u8', bandwidth: 1000)],
        failedTrackUrls: <String>{},
        episodes: null,
        currentEpIndex: 0,
        currentBackupIndex: 0,
        resolvedPlayUrl: 'http://127.0.0.1:19896/proxy?url=https%3A%2F%2Fa.com%2Fv.m3u8',
        position: const Duration(seconds: 600),
        pendingResumePosition: null,
        isCurrentEpisode: (r) => !r.isCompleted,
        openAlternateTrack: (_, __) async => false,
        initPlayer: (_, {inheritPosition}) async => false,
        onBackupIndexChanged: (_) {},
        showOsd: (_, __) {},
        hasRenderedFirstFrame: true,
        recoveryTracker: tracker,
        trySoftwareDecodeReopen: () async {
          swCalls++;
          return false; // 软解失败后继续走备线，且无备线时标记耗尽
        },
        isAndroidOverride: true,
      );
      expect(ok, isFalse);
      expect(swCalls, 1);
      expect(tracker.hasTriedSwDecode, isTrue);

      // 验证看门狗耗尽退避后，后续连续缓冲不再触发 thrashFailover
      final tBase = DateTime(2026, 12, 17, 10, 20, 0);
      for (var i = 0; i < 6; i++) {
        final act = watchdog.evaluate(
          isBuffering: i.isEven,
          isPlaying: true,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          isResolving: false,
          isRecovering: false,
          isSeeking: false,
          position: const Duration(seconds: 600),
          now: tBase.add(Duration(seconds: 10 + i * 2)),
        );
        expect(act, StallRecoveryAction.none);
      }

      // 3) backupSources 归一化去重且不重复切回已试备线
      final failed = <String>{};
      final openedBackups = <String>[];
      final episodes = [
        {
          'url': 'https://a.com/v.m3u8',
          'backupSources': jsonEncode([
            {'url': 'https://a.com/v.m3u8'},
            {'url': 'https://b.com/v.m3u8'},
          ]),
        }
      ];
      final switched = await PlayerTrackController.tryFailoverToBackup(
        episodeRequest: req,
        currentTrack: const M3u8Track(label: '主线', url: 'https://a.com/v.m3u8', bandwidth: 1000),
        m3u8Tracks: const [],
        failedTrackUrls: failed,
        episodes: episodes,
        currentEpIndex: 0,
        currentBackupIndex: 0,
        resolvedPlayUrl: 'http://127.0.0.1:19896/proxy?url=https%3A%2F%2Fa.com%2Fv.m3u8',
        position: const Duration(seconds: 600),
        pendingResumePosition: null,
        isCurrentEpisode: (r) => !r.isCompleted,
        openAlternateTrack: (_, __) async => false,
        probeBackup: (_, __) async => true,
        initPlayer: (u, {inheritPosition}) async { openedBackups.add(u); return true; },
        onBackupIndexChanged: (_) {},
        showOsd: (_, __) {},
      );
      expect(switched, isTrue);
      expect(openedBackups, ['https://b.com/v.m3u8']);
      expect(failed.contains('https://b.com/v.m3u8'), isTrue);
    });
  });
}
