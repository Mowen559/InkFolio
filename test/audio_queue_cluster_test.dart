import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/audio_queue_cluster.dart';
import 'package:deepcloud_mobile/core/player/audio_error_breaker.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart' hide AudioTrack;
import 'package:deepcloud_mobile/core/player/models/music_track.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  group('AudioQueueCluster & AudioErrorBreaker 音乐队列与容错测试', () {
    test('isAudioUrl 应正确识别 REST 音频路径、#isMusic=true# 及携带 Referer 修饰符的曲目', () {
      expect(
        AudioQueueCluster.isAudioUrl(
          'http://s1.htqyy.com/play9/33/mp3/1;{Referer@http://www.htqyy.com/}#isMusic=true#',
        ),
        isTrue,
      );
      expect(AudioQueueCluster.isAudioUrl('https://cdn.example.com/tracks/42/mp3/1'), isTrue);
      expect(AudioQueueCluster.isAudioUrl('https://cdn.example.com/song.flac?token=abc'), isTrue);
      expect(AudioQueueCluster.isAudioUrl('hiker://empty'), isFalse);
      expect(AudioQueueCluster.isAudioUrl('https://example.com/cat@rule=js:...'), isFalse);
    });

    test('splitTitleAndArtist 应精准拆分歌名与歌手且保留数字分集后缀', () {
      final t1 = AudioQueueCluster.splitTitleAndArtist('清晨 - 班得瑞');
      expect(t1.title, '清晨');
      expect(t1.artist, '班得瑞');

      final t2 = AudioQueueCluster.splitTitleAndArtist('热门排行 - 1. 清晨 - 班得瑞');
      expect(t2.title, '热门排行 - 1. 清晨');
      expect(t2.artist, '班得瑞');

      final t3 = AudioQueueCluster.splitTitleAndArtist(
        '雪之梦',
        desc: '班得瑞',
        fallbackRuleTitle: '好听轻音乐',
      );
      expect(t3.title, '雪之梦');
      expect(t3.artist, '班得瑞');

      final t4 = AudioQueueCluster.splitTitleAndArtist(
        '夜曲 - 第1集',
        fallbackRuleTitle: '轻音乐馆',
      );
      expect(t4.title, '夜曲 - 第1集');
      expect(t4.artist, '轻音乐馆');
    });

    test('buildPlaylist 应从好听轻音乐列表聚类生成完整同页兄弟队列并保留 Referer 修饰符', () {
      final rule = HikerRule(
        id: 'htqyy',
        title: '好听轻音乐',
        url: 'http://www.htqyy.com/',
        type: '音频',
      );

      final songItems = List.generate(
        20,
        (i) => RuleItem(
          title: '${i + 1}. 曲目${i + 1} - 班得瑞',
          url: 'http://s1.htqyy.com/play9/${33 + i}/mp3/1;{Referer@http://www.htqyy.com/}#isMusic=true#',
          colType: ArticleColType.text1,
        ),
      );

      final frameItems = <RuleItem>[
        RuleItem(title: '热门排行', url: 'hiker://empty', colType: ArticleColType.scrollButton),
        RuleItem(title: '分类', url: 'http://www.htqyy.com/cat@rule=js:setResult([]);', colType: ArticleColType.scrollButton),
        ...songItems,
      ];

      final anchor = songItems[4];
      final activeTrack = AudioTrack(
        id: anchor.url!,
        title: anchor.title,
        artist: rule.title,
        url: anchor.url!,
        ruleTitle: rule.title,
        sourceUrl: anchor.url,
        rule: rule,
      );

      final built = AudioQueueCluster.buildPlaylist(
        frameItems: frameItems,
        anchorItem: anchor,
        activeTrack: activeTrack,
        rule: rule,
      );

      expect(built.playlist.length, 20);
      expect(built.current.title, '5. 曲目5');
      expect(built.current.artist, '班得瑞');
      expect(built.playlist[4].url, contains(';{Referer@http://www.htqyy.com/}#isMusic=true#'));
      expect(built.playlist[19].title, '20. 曲目20');
    });

    test('AudioErrorBreaker 应在连续 5 次异常后熔断并在有效推进 > 500ms 后清零', () {
      final breaker = AudioErrorBreaker();
      expect(breaker.recordFailureAndShouldAutoAdvance(), isTrue);
      expect(breaker.recordFailureAndShouldAutoAdvance(), isTrue);
      breaker.resetIfProgressed(const Duration(milliseconds: 600));
      expect(breaker.consecutiveErrors, 0);

      expect(breaker.recordFailureAndShouldAutoAdvance(), isTrue); // 1
      expect(breaker.recordFailureAndShouldAutoAdvance(), isTrue); // 2
      expect(breaker.recordFailureAndShouldAutoAdvance(), isTrue); // 3
      expect(breaker.recordFailureAndShouldAutoAdvance(), isTrue); // 4
      expect(breaker.recordFailureAndShouldAutoAdvance(), isFalse); // 5 -> trip
      expect(breaker.isTripped, isTrue);
    });

    test('buildPlaylist 应对听书详情页条目自动注入 isAudiobook、bookId、chapterIndex 与 album', () {
      final bookRule = HikerRule(
        id: 'book_1',
        title: '有声听书馆',
        group: '听书',
        url: 'https://book.example.com/',
        type: 'music',
      );
      const detailUrl = 'https://book.example.com/detail/23737';
      final chapters = List.generate(
        5,
        (i) => RuleItem(
          title: '第${i + 1}集',
          url: 'https://book.example.com/ep/${i + 1}@lazyRule=.js:input',
          colType: ArticleColType.text2,
          img: 'https://img.example.com/cover.jpg',
        ),
      );
      final frameItems = [
        RuleItem(title: '剧名：龙王传说', url: 'hiker://empty', colType: ArticleColType.pic1Card),
        ...chapters,
      ];
      final anchor = chapters[1].copyWith(extra: {'__seriesTitle': '龙王传说'});
      final active = AudioTrack(
        id: anchor.url!,
        title: anchor.title,
        artist: bookRule.title,
        url: anchor.url!,
        ruleTitle: bookRule.title,
        detailUrl: detailUrl,
        sourceUrl: anchor.url,
        rule: bookRule,
      );

      final built = AudioQueueCluster.buildPlaylist(
        frameItems: frameItems,
        anchorItem: anchor,
        activeTrack: active,
        rule: bookRule,
        detailUrl: detailUrl,
      );

      expect(built.playlist.length, 5);
      expect(built.current.isAudiobook, isTrue);
      expect(built.current.bookId, detailUrl);
      expect(built.current.album, '龙王传说');
      expect(built.current.chapterIndex, 1);
      expect(built.playlist.every((t) => t.isAudiobook && t.bookId == detailUrl && t.album == '龙王传说'), isTrue);
    });

    test('AudioService 应维护 lastPlaybackError 与 clearPlaybackError 状态生命周期', () {
      final svc = AudioService();
      svc.seedStateForTest(
        track: const AudioTrack(id: 't1', title: '曲目一', artist: '歌手', url: 'https://example.com/1.mp3'),
        playlist: const [
          AudioTrack(id: 't1', title: '曲目一', artist: '歌手', url: 'https://example.com/1.mp3'),
          AudioTrack(id: 't2', title: '曲目二', artist: '歌手', url: 'https://example.com/2.mp3'),
        ],
        currentIndex: 0,
      );
      svc.clearPlaybackError();
      expect(svc.lastPlaybackError, isNull);
    });
  });
}
