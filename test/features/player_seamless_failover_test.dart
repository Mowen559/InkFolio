import 'dart:async';
import 'dart:convert';
import 'package:media_kit/media_kit.dart';
import 'package:deepcloud_mobile/core/player/player_lifecycle_guard.dart';
import 'package:deepcloud_mobile/core/player/active_media_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/line_health_memory.dart';
import 'package:deepcloud_mobile/core/player/streaming/backup_line_probe_helper.dart';

class _DeferredOpenPlayer extends PlatformPlayer {
  _DeferredOpenPlayer() : super(configuration: const PlayerConfiguration());
  final loaded = Completer<void>();
  bool? openedWithAutoplay;
  int playCalls = 0;

  @override
  Future<void> open(Playable playable, {bool play = true}) {
    openedWithAutoplay = play;
    return loaded.future;
  }

  @override
  Future<void> play() async {
    playCalls++;
  }
}

void main() {
  for (final handoff in [false, true]) {
    test('异步开流完成时仅持有播放权的实例起播 (handoff=$handoff)', () async {
      final coordinator = ActiveMediaCoordinator.instance;
      addTearDown(coordinator.resetForTest);
      final backend = _DeferredOpenPlayer();
      final player = Player(platformPlayer: backend);
      final token = coordinator.claimVideoSlot(player: player, onPause: () {});
      final result = openMediaWhileCurrent(player, Media('memory://test'),
          isCurrent: () => coordinator.isSlotActive(token));
      expect(backend.openedWithAutoplay, isFalse);
      if (handoff) {
        coordinator.claimVideoSlot(
            player: player, isHandoff: true, onPause: () {});
      }
      backend.loaded.complete();
      expect(await result, !handoff);
      expect(backend.playCalls, handoff ? 0 : 1);
    });
  }

  test('旧页面迟到的 playing 和 dispose 不能解除当前视频的暂停回调', () {
    final media = ActiveMediaCoordinator.instance;
    addTearDown(media.resetForTest);
    final old = media.claimVideoSlot(onPause: () {});
    var currentPaused = false;
    final current = media.claimVideoSlot(onPause: () => currentPaused = true);
    media.notifyVideoResumed(old);
    media.releaseVideoSlot(old);
    expect(media.isSlotActive(current), isTrue);
    media.claimVideoSlot(onPause: () {});
    expect(currentPaused, isTrue);
  });

  test('同一解码器交接后忽略旧事件，独立旧解码器必须暂停', () {
    final media = ActiveMediaCoordinator.instance;
    addTearDown(media.resetForTest);
    final decoder = Object();
    var stalePauses = 0;
    final old =
        media.claimVideoSlot(player: decoder, onPause: () => stalePauses++);
    final handoff =
        media.claimVideoSlot(player: decoder, isHandoff: true, onPause: () {});
    expect(
        media.notifyVideoResumed(old,
            player: decoder, pauseStale: () => stalePauses++),
        isFalse);
    expect(stalePauses, 0);
    media.claimVideoSlot(player: Object(), onPause: () {});
    expect(
        media.notifyVideoResumed(handoff,
            player: decoder, pauseStale: () => stalePauses++),
        isFalse);
    expect(stalePauses, 1);
  });

  test('备线探测超时返回空结果', () async {
    final pending = Completer<bool>();
    final target = await BackupLineProbeHelper.pickFastestHealthyBackup(
      [(url: 'https://timeout.invalid/stream', label: '超时')],
      probe: (_, __) => pending.future,
    );
    expect(target, isNull);
    pending.complete(true);
  });

  for (final probeOk in [false, true]) {
    test('备线探测或实际打开失败时不更新索引 (probeOk=$probeOk)', () async {
      final opened = <String>[];
      final indices = <int>[];
      final req = Completer<void>();
      final recovered = await BackupLineProbeHelper.tryFailoverToBackup(
        episodeRequest: req,
        currentTrack: null,
        m3u8Tracks: const [],
        failedTrackUrls: {},
        currentEpIndex: 0,
        currentBackupIndex: 0,
        episodes: [
          {
            'backupSources': jsonEncode([
              {'url': 'https://backup-a.invalid/v'},
              {'url': 'https://backup-b.invalid/v'},
            ])
          }
        ],
        resolvedPlayUrl: 'https://primary.invalid/v',
        position: Duration.zero,
        pendingResumePosition: null,
        isCurrentEpisode: (r) => identical(r, req),
        openAlternateTrack: (_, __) async => false,
        initPlayer: (url, {inheritPosition}) async {
          opened.add(url);
          return false;
        },
        onBackupIndexChanged: indices.add,
        showOsd: (_, __) {},
        probeBackup: (url, headers) async => probeOk,
      );
      expect(opened, hasLength(probeOk ? 1 : 0));
      expect(indices, isEmpty);
      expect(recovered, isFalse);
    });
  }
  test('并发探测 backupSources 去重、按 LineHealthMemory 优先择优并对齐时间戳续播', () async {
    const rule = '测试规则_failover';
    LineHealthMemory.instance.recordSuccess(
      ruleTitle: rule,
      lineLabel: '备线C',
      url: 'https://fast-c.example.com/c.m3u8',
      latencyMs: 80,
    );

    final probedUrls = <String>[];
    final switchedUrls = <String>[];
    Duration? inheritedPos;
    var backupIdx = 0;
    final req = Completer<void>();

    final episodes = [
      {
        'title': '第1集',
        'url': 'https://primary.example.com/main.m3u8',
        'backupSources': jsonEncode([
          // 与当前失败的代理目标相同 -> 必须归一化跳过
          {'name': '重复主线', 'url': 'https://primary.example.com/main.m3u8'},
          // 慢且失效的备线 A
          {'name': '备线A', 'url': 'https://dead-a.example.com/a.m3u8'},
          // 健康且快速的备线 C
          {'name': '备线C', 'url': 'https://fast-c.example.com/c.m3u8'},
        ]),
      },
    ];

    final failedSet = <String>{};
    final ok = await BackupLineProbeHelper.tryFailoverToBackup(
      episodeRequest: req,
      currentTrack: null,
      m3u8Tracks: const [],
      failedTrackUrls: failedSet,
      episodes: episodes,
      currentEpIndex: 0,
      currentBackupIndex: backupIdx,
      resolvedPlayUrl:
          'http://127.0.0.1:18888/proxy?url=https%3A%2F%2Fprimary.example.com%2Fmain.m3u8',
      position: const Duration(seconds: 125),
      pendingResumePosition: null,
      isCurrentEpisode: (r) => identical(r, req),
      openAlternateTrack: (_, __) async => false,
      initPlayer: (url, {Duration? inheritPosition}) async {
        switchedUrls.add(url);
        inheritedPos = inheritPosition;
        return true;
      },
      onBackupIndexChanged: (next) => backupIdx = next,
      showOsd: (_, __) {},
      ruleTitle: rule,
      probeBackup: (url, _) async {
        probedUrls.add(url);
        if (url.contains('dead-a')) return false;
        return url.contains('fast-c');
      },
    );

    expect(ok, isTrue);
    expect(probedUrls.any((u) => u.contains('primary.example.com')), isFalse);
    expect(switchedUrls.single, 'https://fast-c.example.com/c.m3u8');
    expect(inheritedPos, const Duration(seconds: 125));
    expect(backupIdx, 3); // 默认线路在第 0 项，探活胜出的是原始备线列表第 3 项。
    expect(
      LineHealthMemory.instance.scoreBonus(
        ruleTitle: rule,
        lineLabel: '备线C',
        url: 'https://fast-c.example.com/c.m3u8',
      ),
      greaterThan(0),
    );
  });
}
