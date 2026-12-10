import 'dart:io';
import 'package:archive/archive.dart';
import 'package:deepcloud_mobile/core/market/export/hiker_single_rule_exporter.dart';
import 'package:deepcloud_mobile/core/player/episode_preloader_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/sleep_timer_service.dart';
import 'package:deepcloud_mobile/core/reader/txt_content_processor.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/sync/lan_sync_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Experience Pack V1 (#1, #2, #4, #5, #6)', () {
    test('#1 PlaybackPayloadParser extracts external subtitle / subtitles metadata', () {
      const payload = '''
{
  "urls": ["https://cdn.example.com/movie_4k.mkv"],
  "names": ["4K蓝光原盘"],
  "headers": {"Referer": "https://pan.example.com/"},
  "subtitles": [
    {"name": "简英双语特效", "url": "https://cdn.example.com/sub_chs.ass"},
    "繁体中字\$https://cdn.example.com/sub_cht.srt"
  ]
}
''';
      final entries = HikerActionParser.parsePlaybackPayload(payload);
      expect(entries.length, 1);
      expect(entries.first.subtitles.length, 2);
      expect(entries.first.subtitles[0].title, '简英双语特效');
      expect(entries.first.subtitles[0].url, 'https://cdn.example.com/sub_chs.ass');
      expect(entries.first.subtitles[1].title, '繁体中字');
      expect(entries.first.subtitles[1].url, 'https://cdn.example.com/sub_cht.srt');
    });

    test('#2 EpisodePreloaderService triggers in tail window and respects TTL cache', () {
      expect(
        EpisodePreloaderService.shouldTriggerPreload(
          position: const Duration(minutes: 20),
          duration: const Duration(minutes: 24),
          currentEpIndex: 0,
          totalEpisodes: 12,
        ),
        isFalse,
      );
      expect(
        EpisodePreloaderService.shouldTriggerPreload(
          position: const Duration(minutes: 22, seconds: 40),
          duration: const Duration(minutes: 24),
          currentEpIndex: 0,
          totalEpisodes: 12,
        ),
        isTrue,
      );
      expect(
        EpisodePreloaderService.shouldTriggerPreload(
          position: const Duration(minutes: 21, seconds: 40),
          duration: const Duration(minutes: 24),
          currentEpIndex: 0,
          totalEpisodes: 12,
        ),
        isTrue,
      );
      expect(
        EpisodePreloaderService.shouldTriggerPreload(
          position: const Duration(minutes: 21, seconds: 40),
          duration: const Duration(minutes: 24),
          currentEpIndex: 0,
          totalEpisodes: 12,
          rememberedOutroSeconds: 120,
        ),
        isTrue,
      );

      final preloader = EpisodePreloaderService.instance;
      preloader.clearAll();
      final t0 = DateTime(2026, 11, 26, 1, 0, 0);
      final key = EpisodePreloaderService.buildCacheKey(
        ruleTitle: '测试规则',
        detailUrl: 'https://example.com/vod/1',
        episodeIndex: 1,
        rawUrl: 'ep2@lazyRule=.js:input',
      );
      const track = M3u8Track(
        label: '蓝光',
        url: 'https://cdn.example.com/ep2.m3u8',
        bandwidth: 0,
        isDefault: true,
      );
      preloader.putEntry(PreloadedEpisodeEntry(
        key: key,
        playUrl: track.url,
        primaryTrack: track,
        candidateTracks: const [track],
        subtitles: const [],
        resolvedAt: t0,
      ));

      expect(
        preloader
            .peekFresh(
              ruleTitle: '测试规则',
              detailUrl: 'https://example.com/vod/1',
              episodeIndex: 1,
              rawUrl: 'ep2@lazyRule=.js:input',
              now: t0.add(const Duration(minutes: 3)),
            )
            ?.playUrl,
        'https://cdn.example.com/ep2.m3u8',
      );
      expect(
        preloader.peekFresh(
          ruleTitle: '测试规则',
          detailUrl: 'https://example.com/vod/1',
          episodeIndex: 1,
          rawUrl: 'ep2@lazyRule=.js:input',
          now: t0.add(const Duration(minutes: 10)),
        ),
        isNull,
      );
    });

    test('#4 HikerSingleRuleExporter packs rule JSON and referenced sandbox assets into .hkzip', () async {
      final tempDir = await Directory.systemTemp.createTemp('single_hkzip_test_');
      try {
        final sandboxRoot = p.join(tempDir.path, 'sandbox');
        final ruleAsset = File(p.join(sandboxRoot, 'rules', '星河影院', 'init.js'));
        final libAsset = File(p.join(sandboxRoot, 'libs', 'crypto_helper.js'));
        await ruleAsset.parent.create(recursive: true);
        await libAsset.parent.create(recursive: true);
        await ruleAsset.writeAsString('function init() { return 1; }');
        await libAsset.writeAsString('function sign() { return "ok"; }');

        final rule = HikerRule(
          id: 'r-single',
          title: '星河影院',
          author: 'tester',
          version: '3',
          url: 'https://example.com',
          preRule: 'require("hiker://files/libs/crypto_helper.js");',
          findRule: 'js:setResult([]);',
        );

        final outZip = p.join(tempDir.path, '星河影院.hkzip');
        final res = await HikerSingleRuleExporter.instance.exportRuleToZip(
          rule,
          outZip,
          sandboxRootOverride: sandboxRoot,
        );
        expect(res.success, isTrue);
        expect(res.assetCount, 2);

        final zipBytes = await File(outZip).readAsBytes();
        final decoded = ZipDecoder().decodeBytes(zipBytes);
        final names = decoded.files.map((f) => f.name).toSet();
        expect(names.contains('rule.json'), isTrue);
        expect(names.contains('星河影院.json'), isTrue);
        expect(names.contains('rules.json'), isTrue);
        expect(names.contains('libs.zip'), isTrue);
        expect(names.contains('data.zip'), isTrue);
        expect(names.contains('rules/星河影院/init.js'), isTrue);
        expect(names.contains('libs/crypto_helper.js'), isTrue);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('#5 LanSyncService handles /api/lan/ping and /api/lan/handoff playback relay', () async {
      final lan = LanSyncService.instance;
      LanPlaybackHandoffPayload? received;
      lan.onHandoffReceived = (payload) => received = payload;
      try {
        final addr = await lan.startServer(preferredPort: 0, enableUdpDiscovery: false);
        expect(addr, isNotNull);
        final target = '127.0.0.1:${lan.port}';

        final peer = await lan.probeTarget(target);
        expect(peer, isNotNull);
        expect(peer!.port, lan.port);

        final (ok, _) = await lan.sendPlaybackHandoff(
          target,
          const LanPlaybackHandoffPayload(
            title: '凡人修仙传 - 第15集',
            seriesTitle: '凡人修仙传',
            episodeTitle: '第15集',
            videoUrl: 'https://cdn.example.com/ep15.m3u8',
            sourceUrl: 'ep15@lazyRule=.js:input',
            detailUrl: 'https://example.com/vod/99',
            ruleTitle: '动漫源',
            positionSeconds: 365,
            durationSeconds: 1420,
            episodes: [
              {'title': '第14集', 'url': 'ep14'},
              {'title': '第15集', 'url': 'ep15'},
            ],
            episodeIndex: 1,
          ),
        );
        expect(ok, isTrue);
        expect(received, isNotNull);
        expect(received!.seriesTitle, '凡人修仙传');
        expect(received!.positionSeconds, 365);
        expect(received!.episodes.length, 2);
        expect(received!.episodeIndex, 1);
      } finally {
        lan.onHandoffReceived = null;
        await lan.stopServer();
      }
    });

    test('#6 TxtContentProcessor decodes GBK Chinese novels without garbled characters and filters chapters', () {
      const sampleNovel = '序章 星空古路\n苍茫星域，万族林立，少年抬头望向星辰大海，心中豪情万丈，踏出坚定的第一步。\n'
          '第一章 初入山门\n清风拂过青石台阶，云雾缭绕的仙峰在晨曦中若隐若现。\n'
          '第二章 藏经阁奇遇\n古籍斑驳，墨香犹存，一卷无字天书静静躺在角落。';
      final gbkBytes = gbk.encode(sampleNovel);

      final decoded = TxtContentProcessor.decodeBytesSmart(gbkBytes);
      expect(decoded.contains('\uFFFD'), isFalse);
      expect(decoded, contains('藏经阁奇遇'));

      final chapters = TxtContentProcessor.splitChapters(decoded);
      expect(chapters.length, 3);
      expect(chapters[0].title, '序章 星空古路');
      expect(chapters[2].title, '第二章 藏经阁奇遇');

      final matched = TxtContentProcessor.filterChapters(chapters, '藏经阁');
      expect(matched.length, 1);
      expect(matched.first.index, 2);
    });

    test('#3 SleepTimerService supports countdown, +10m extend, expiration pause, and one-shot stopAfterCurrent', () async {
      final sleep = SleepTimerService.instance;
      var videoPaused = 0;
      var audioPaused = 0;
      try {
        sleep.cancel();
        sleep.registerVideoPauseHandler(() => videoPaused++);
        sleep.registerAudioPauseHandler(() => audioPaused++);

        // 1. 预设分钟与格式化、+10分钟顺延
        sleep.startTimer(15);
        expect(sleep.isActive, isTrue);
        expect(sleep.remainingSeconds, 900);
        expect(sleep.formattedRemaining, '15:00');
        sleep.addMinutes(10);
        expect(sleep.remainingSeconds, 1500);
        expect(sleep.formattedRemaining, '25:00');

        // 2. 播完当前集一次性消费语义
        sleep.setStopAfterCurrent(true);
        expect(sleep.remainingSeconds, 0);
        expect(sleep.stopAfterCurrent, isTrue);
        expect(sleep.consumeStopAfterCurrent(), isTrue);
        expect(sleep.consumeStopAfterCurrent(), isFalse);
        expect(sleep.isActive, isFalse);

        // 3. 短倒计时归零自动暂停音视频回调
        sleep.startTimerSecondsForTest(1);
        await Future.delayed(const Duration(milliseconds: 1200));
        expect(videoPaused, 1);
        expect(audioPaused, 1);
        expect(sleep.isActive, isFalse);
      } finally {
        sleep.cancel();
        sleep.registerVideoPauseHandler(null);
        sleep.registerAudioPauseHandler(null);
      }
    });
  });
}
