import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/line_health_memory.dart';
import 'package:deepcloud_mobile/core/player/streaming/backup_line_probe_helper.dart';

void main() {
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
      resolvedPlayUrl: 'http://127.0.0.1:18888/proxy?url=https%3A%2F%2Fprimary.example.com%2Fmain.m3u8',
      position: const Duration(seconds: 125),
      pendingResumePosition: null,
      isCurrentEpisode: (r) => identical(r, req),
      openAlternateTrack: (_, __) async => false,
      initPlayer: (url, {Duration? inheritPosition}) async {
        switchedUrls.add(url);
        inheritedPos = inheritPosition;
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
    expect(backupIdx, 1);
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
