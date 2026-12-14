import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/favorite_history_dao.dart';
import 'package:deepcloud_mobile/core/history/history_display_formatter.dart';
import 'package:deepcloud_mobile/core/history/history_replay_service.dart';
import 'package:deepcloud_mobile/core/player/models/music_track.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('HistoryReplayService 媒体分流与防过期重解析决策', () {
    final musicRule = HikerRule(
      id: 'rule_music_1',
      title: '测试音乐库',
      url: 'hiker://empty',
      type: 'audio',
    );
    final videoRule = HikerRule(
      id: 'rule_video_1',
      title: '测试影视站',
      url: 'https://video.example.com',
      type: 'video',
    );

    test('1. 新版音乐历史携带 @lazyRule= source_url 时，优先实时重求值并走音频播放器', () {
      final plan = HistoryReplayService.planReplay(
        {
          'rule_title': '测试音乐库',
          'series_title': '周杰伦',
          'episode_title': '晴天',
          'detail_url': 'hiker://empty',
          'video_url': 'https://cdn.example.com/expired.mp3?token=old',
          'media_type': 'audio',
          'source_url': 'https://api.example.com/song/123@lazyRule=.js:input',
          'progress': 45,
        },
        matchedRule: musicRule,
        localFileExists: (_) => false,
      );

      expect(plan.kind, equals(HistoryMediaKind.audio));
      expect(plan.strategy, equals(HistoryReplayStrategy.openAudioResolvable));
      expect(plan.targetUrl, equals('https://api.example.com/song/123@lazyRule=.js:input'));
      expect(plan.audioTrack, isNotNull);
      expect(plan.audioTrack!.url, equals('https://api.example.com/song/123@lazyRule=.js:input'));
      expect(plan.audioTrack!.sourceUrl, equals('https://api.example.com/song/123@lazyRule=.js:input'));
    });

    test('2. 存量旧音乐历史（无 media_type 字段）绝不误判为视频播放器', () {
      final byExt = HistoryReplayService.planReplay(
        {
          'rule_title': '通用规则',
          'series_title': '林俊杰',
          'episode_title': '江南',
          'detail_url': '',
          'video_url': 'https://cdn.example.com/jiangnan.mp3#isMusic=true#',
          'progress': 12,
        },
        localFileExists: (_) => false,
      );
      expect(byExt.kind, equals(HistoryMediaKind.audio));
      expect(byExt.strategy, equals(HistoryReplayStrategy.openAudioFallback));

      final byRuleName = HistoryReplayService.planReplay(
        {
          'rule_title': '测试音乐库',
          'series_title': '陈奕迅',
          'episode_title': '十年',
          'detail_url': '',
          'video_url': 'https://cdn.example.com/stream?id=999',
          'progress': 20,
        },
        matchedRule: musicRule,
        localFileExists: (_) => false,
      );
      expect(byRuleName.kind, equals(HistoryMediaKind.audio));
      expect(byRuleName.strategy, equals(HistoryReplayStrategy.openAudioFallback));
    });

    test('3. 本地音乐文件存在时直接秒播音频，无需重新走网络解析', () {
      final plan = HistoryReplayService.planReplay(
        {
          'rule_title': '测试音乐库',
          'series_title': '本地音乐',
          'episode_title': 'night.flac',
          'detail_url': '',
          'video_url': 'file:///storage/emulated/0/Music/night.flac',
          'media_type': 'audio',
          'source_url': 'hiker://empty@lazyRule=.js:input',
        },
        matchedRule: musicRule,
        localFileExists: (u) => u.contains('night.flac'),
      );

      expect(plan.kind, equals(HistoryMediaKind.audio));
      expect(plan.strategy, equals(HistoryReplayStrategy.openAudioLocal));
      expect(plan.audioTrack!.url, equals('file:///storage/emulated/0/Music/night.flac'));
    });

    test('4. 网络影视剧集具备 detail_url 与规则时优先回溯详情页自动刷新续播（防直链过期）', () {
      final plan = HistoryReplayService.planReplay(
        {
          'rule_title': '测试影视站',
          'series_title': '庆余年',
          'episode_title': '第12集',
          'detail_url': 'https://video.example.com/vod/10086.html',
          'video_url': 'https://cdn.example.com/expired.m3u8?sign=expired',
          'media_type': 'video',
          'source_url': 'https://video.example.com/play/12@lazyRule=.js:input',
          'progress': 640,
        },
        matchedRule: videoRule,
        localFileExists: (_) => false,
      );

      expect(plan.kind, equals(HistoryMediaKind.video));
      expect(plan.strategy, equals(HistoryReplayStrategy.openDetailAutoPlay));
      expect(plan.detailUrl, equals('https://video.example.com/vod/10086.html'));
      expect(plan.episodeTitle, equals('第12集'));
      expect(plan.progressSec, equals(640));
    });

    test('5. 无详情页但有可重算 source_url 的视频使用 source_url 重新求值而非旧直链', () {
      final plan = HistoryReplayService.planReplay(
        {
          'rule_title': '测试影视站',
          'series_title': '单集直出片源',
          'episode_title': '正片',
          'detail_url': 'hiker://empty',
          'video_url': 'https://cdn.example.com/old.m3u8?token=dead',
          'media_type': 'video',
          'source_url': 'https://video.example.com/play/1@lazyRule=.js:input',
          'progress': 120,
        },
        matchedRule: videoRule,
        localFileExists: (_) => false,
      );

      expect(plan.kind, equals(HistoryMediaKind.video));
      expect(plan.strategy, equals(HistoryReplayStrategy.openVideoResolvable));
      expect(plan.targetUrl, equals('https://video.example.com/play/1@lazyRule=.js:input'));
    });

    test('6. buildAudioHistoryMetadata 完整保留 sourceUrl 与 audiobook 标识', () {
      const track = AudioTrack(
        id: 't1',
        title: '第一回',
        artist: '单田芳',
        url: 'https://cdn.example.com/ep1.mp3',
        sourceUrl: 'https://book.example.com/ep1@lazyRule=.js:input',
        isAudiobook: true,
        ruleTitle: '评书听书',
      );
      final meta = HistoryReplayService.buildAudioHistoryMetadata(track);
      expect(meta.mediaType, equals('audiobook'));
      expect(meta.sourceUrl, equals('https://book.example.com/ep1@lazyRule=.js:input'));
      expect(meta.extraJson, contains('"isAudiobook":true'));
    });

    test('7. FavoriteHistoryDao 单曲音频互不覆盖且完整持久化新列', () async {
      final db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: DatabaseSchemaMigrator.createDB,
        ),
      );
      try {
        await DatabaseSchemaMigrator.ensureTableColumns(db);
        final dao = FavoriteHistoryDao(() async => db);

        await dao.recordHistory(
          ruleTitle: '测试音乐库',
          seriesTitle: '周杰伦',
          episodeTitle: '晴天',
          detailUrl: 'hiker://empty',
          videoUrl: 'https://cdn.example.com/a.mp3',
          mediaType: 'audio',
          sourceUrl: 'https://api.example.com/a@lazyRule=.js:input',
          extraJson: '{"mediaType":"audio","isAudio":true}',
        );
        await dao.recordHistory(
          ruleTitle: '测试音乐库',
          seriesTitle: '林俊杰',
          episodeTitle: '江南',
          detailUrl: 'hiker://empty',
          videoUrl: 'https://cdn.example.com/b.mp3',
          mediaType: 'audio',
          sourceUrl: 'https://api.example.com/b@lazyRule=.js:input',
          extraJson: '{"mediaType":"audio","isAudio":true}',
        );
        // 重复播放第一首时更新而非新增重复行
        await dao.recordHistory(
          ruleTitle: '测试音乐库',
          seriesTitle: '周杰伦',
          episodeTitle: '晴天',
          detailUrl: 'hiker://empty',
          videoUrl: 'https://cdn.example.com/a_new.mp3',
          mediaType: 'audio',
          sourceUrl: 'https://api.example.com/a@lazyRule=.js:input',
          extraJson: '{"mediaType":"audio","isAudio":true}',
        );

        final rows = await dao.getHistoryList(limit: 10);
        expect(rows.length, equals(2));
        expect(rows.first['episode_title'], equals('晴天'));
        expect(rows.first['media_type'], equals('audio'));
        expect(rows.first['source_url'], equals('https://api.example.com/a@lazyRule=.js:input'));
      } finally {
        await db.close();
      }
    });
  });

  group('HistoryDisplayFormatter 剧名与集数提取纠偏', () {
    test('1. 播放器从第01集切到第02集后，干净分离剧名且不残留第01集后缀', () {
      final res = HistoryDisplayFormatter.extractSeriesAndEpisode(
        rawTitle: '庆余年 - 第01集',
        episodeTitle: '<font color=red>第02集</font>',
        initialEpisodeTitle: '第01集',
        ruleTitle: '某某影视',
        episodeIndex: 1,
        episodeCount: 46,
      );
      expect(res.seriesTitle, equals('庆余年'));
      expect(res.episodeTitle, equals('第02集'));
    });

    test('2. 展示存量合并标题与纯数字集数时自动拆解为剧名+集数徽章并弱化小程序名', () {
      final info1 = HistoryDisplayFormatter.format(
        {
          'rule_title': '某某影视',
          'series_title': '某某影视 · 凡人修仙传 - 第108集',
          'episode_title': '',
        },
        kind: HistoryMediaKind.video,
      );
      expect(info1.title, equals('凡人修仙传'));
      expect(info1.episodeBadge, equals('第108集'));
      expect(info1.ruleLabel, equals('某某影视'));

      final info2 = HistoryDisplayFormatter.format(
        {
          'rule_title': '某某影视',
          'series_title': '三体',
          'episode_title': '05',
        },
        kind: HistoryMediaKind.video,
      );
      expect(info2.title, equals('三体'));
      expect(info2.episodeBadge, equals('第5集'));

      final audioInfo = HistoryDisplayFormatter.format(
        {
          'rule_title': 'MY音乐',
          'series_title': '周杰伦',
          'episode_title': '晴天',
        },
        kind: HistoryMediaKind.audio,
      );
      expect(audioInfo.title, equals('晴天'));
      expect(audioInfo.artistSubtitle, equals('周杰伦'));
      expect(audioInfo.episodeBadge, isEmpty);
      expect(audioInfo.ruleLabel, equals('MY音乐'));
    });
  });

  group('有声书详情队列回溯与进度轻更新', () {
    final bookRule = HikerRule(
      id: 'book_rule_1',
      title: '书音FM听书',
      group: '听书',
      url: 'https://book.example.com',
      type: 'music',
    );

    test('带真实详情页的有声书历史记录即使包含 @lazyRule= 也优先回溯详情页加载完整队列', () {
      final plan = HistoryReplayService.planReplay(
        {
          'rule_title': '书音FM听书',
          'series_title': '斗破苍穹之无上之境',
          'episode_title': '0002 新的开始',
          'detail_url': 'https://book.example.com/detail/23737',
          'video_url': 'https://cdn.example.com/old.mp3',
          'media_type': 'audiobook',
          'source_url': 'https://book.example.com/ep/2@lazyRule=.js:input',
          'progress': 185,
        },
        matchedRule: bookRule,
        localFileExists: (_) => false,
      );

      expect(plan.kind, equals(HistoryMediaKind.audiobook));
      expect(plan.strategy, equals(HistoryReplayStrategy.openDetailAutoPlay));
      expect(plan.detailUrl, equals('https://book.example.com/detail/23737'));
      expect(plan.progressSec, equals(185));
    });

    test('FavoriteHistoryDao.updateHistoryProgress 同步更新 hk_history 进度与 play_pos 断点', () async {
      final db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
      );
      final vars = <String, String>{};
      try {
        await DatabaseSchemaMigrator.ensureTableColumns(db);
        final dao = FavoriteHistoryDao(
          () async => db,
          putVar: (k, v) async => vars[k] = v,
        );
        await dao.recordHistory(
          ruleTitle: '书音FM听书',
          seriesTitle: '斗破苍穹之无上之境',
          episodeTitle: '第1集',
          detailUrl: 'https://book.example.com/detail/23737',
          videoUrl: 'https://cdn.example.com/1.mp3',
          mediaType: 'audiobook',
          progress: 0,
          duration: 600,
        );
        await dao.updateHistoryProgress(
          ruleTitle: '书音FM听书',
          seriesTitle: '斗破苍穹之无上之境',
          episodeTitle: '第1集',
          detailUrl: 'https://book.example.com/detail/23737',
          progress: 245,
          duration: 600,
        );
        final rows = await dao.getHistoryList(limit: 5);
        expect(rows.single['progress'], equals(245));
        expect(vars['play_pos:https://book.example.com/detail/23737#第1集'], startsWith('245|600|'));
      } finally {
        await db.close();
      }
    });

    test('存量 media_type=audio 的听书历史按规则关键词升级为 audiobook 并回溯详情队列', () {
      final plan = HistoryReplayService.planReplay(
        {
          'rule_title': '书音FM听书',
          'series_title': '斗破苍穹之无上之境',
          'episode_title': '0002 新的开始',
          'detail_url': 'https://book.example.com/detail/23737',
          'video_url': 'https://cdn.example.com/2.mp3',
          'media_type': 'audio',
          'source_url': 'https://book.example.com/ep/2@lazyRule=.js:input',
          'progress': 90,
        },
        matchedRule: bookRule,
        localFileExists: (_) => false,
      );

      expect(plan.kind, equals(HistoryMediaKind.audiobook));
      expect(plan.strategy, equals(HistoryReplayStrategy.openDetailAutoPlay));
    });

    test('无 matchedRule 时从 buildAudioHistoryMetadata 快照还原完整音频队列', () {
      const ch1 = AudioTrack(
        id: 'https://book.example.com/ep/1',
        title: '0001 告别',
        artist: '书音FM听书',
        album: '斗破苍穹之无上之境',
        url: 'https://book.example.com/ep/1@lazyRule=.js:input',
        sourceUrl: 'https://book.example.com/ep/1@lazyRule=.js:input',
        isAudiobook: true,
        bookId: 'https://book.example.com/detail/23737',
        chapterIndex: 0,
        ruleTitle: '书音FM听书',
        detailUrl: 'https://book.example.com/detail/23737',
      );
      const ch2 = AudioTrack(
        id: 'https://book.example.com/ep/2',
        title: '0002 新的开始',
        artist: '书音FM听书',
        album: '斗破苍穹之无上之境',
        url: 'https://cdn.example.com/2.mp3',
        sourceUrl: 'https://book.example.com/ep/2@lazyRule=.js:input',
        isAudiobook: true,
        bookId: 'https://book.example.com/detail/23737',
        chapterIndex: 1,
        ruleTitle: '书音FM听书',
        detailUrl: 'https://book.example.com/detail/23737',
      );
      const ch3 = AudioTrack(
        id: 'https://book.example.com/ep/3',
        title: '0003 云岚宗',
        artist: '书音FM听书',
        album: '斗破苍穹之无上之境',
        url: 'https://book.example.com/ep/3@lazyRule=.js:input',
        sourceUrl: 'https://book.example.com/ep/3@lazyRule=.js:input',
        isAudiobook: true,
        bookId: 'https://book.example.com/detail/23737',
        chapterIndex: 2,
        ruleTitle: '书音FM听书',
        detailUrl: 'https://book.example.com/detail/23737',
      );

      final meta = HistoryReplayService.buildAudioHistoryMetadata(
        ch2,
        playlist: [ch1, ch2, ch3],
        currentIndex: 1,
      );
      final plan = HistoryReplayService.planReplay(
        {
          'rule_title': '书音FM听书',
          'series_title': '斗破苍穹之无上之境',
          'episode_title': '0002 新的开始',
          'detail_url': 'https://book.example.com/detail/23737',
          'video_url': 'https://cdn.example.com/2.mp3',
          'media_type': meta.mediaType,
          'source_url': meta.sourceUrl,
          'extra_json': meta.extraJson,
          'progress': 65,
        },
        matchedRule: null,
        localFileExists: (_) => false,
      );

      expect(plan.kind, equals(HistoryMediaKind.audiobook));
      expect(plan.strategy, equals(HistoryReplayStrategy.openAudioResolvable));
      expect(plan.audioPlaylist.length, equals(3));
      expect(plan.audioPlaylist[1].chapterIndex, equals(1));
      expect(plan.audioPlaylist[2].title, equals('0003 云岚宗'));
      expect(plan.audioTrack?.isAudiobook, isTrue);
      expect(plan.audioTrack?.bookId, equals('https://book.example.com/detail/23737'));
    });
  });
}
