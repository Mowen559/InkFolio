import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/history/history_episode_matcher.dart';

void main() {
  group('HistoryEpisodeMatcher 跨源集数归一化与剧名隔离测试', () {
    test('泛化剧名与规则名本身返回空 seriesKey，避免跨源误匹配', () {
      expect(HistoryEpisodeMatcher.normalizeSeriesKey('未知影片'), '');
      expect(HistoryEpisodeMatcher.normalizeSeriesKey('默认'), '');
      expect(HistoryEpisodeMatcher.normalizeSeriesKey('正在播放'), '');
      expect(
        HistoryEpisodeMatcher.normalizeSeriesKey('某影视', ruleTitle: '某影视'),
        '',
      );
      expect(
        HistoryEpisodeMatcher.normalizeSeriesKey('庆余年 - 第03集', episodeTitle: '第03集'),
        '庆余年',
      );
    });

    test('不同集名格式精确对齐同一集号且不把 3 误判为 13', () {
      expect(HistoryEpisodeMatcher.normalizeEpisodeKey('第03集'), '3');
      expect(HistoryEpisodeMatcher.normalizeEpisodeKey('03'), '3');
      expect(HistoryEpisodeMatcher.normalizeEpisodeKey('EP3'), '3');
      expect(HistoryEpisodeMatcher.normalizeEpisodeKey('S01E03'), 'S1-E3');
      expect(HistoryEpisodeMatcher.normalizeEpisodeKey('正片'), 'MOVIE_MAIN');
      expect(HistoryEpisodeMatcher.normalizeEpisodeKey('HD国语'), 'MOVIE_MAIN');

      expect(HistoryEpisodeMatcher.isSameEpisode('第03集', '03'), isTrue);
      expect(HistoryEpisodeMatcher.isSameEpisode('第3集', '第13集'), isFalse);
      expect(HistoryEpisodeMatcher.isSameEpisode('正片', '蓝光中字'), isTrue);
    });

    test('findBestEpisodeIndex 支持传统 title 与 DSL name 选集列表对齐', () {
      final eps = [
        {'name': '《鬼灭之刃》 01', 'url': 'u1'},
        {'name': '《鬼灭之刃》 03', 'url': 'u3'},
        {'name': '《鬼灭之刃》 13', 'url': 'u13'},
      ];
      expect(
        HistoryEpisodeMatcher.findBestEpisodeIndex(eps, episodeTitle: '第3集'),
        1,
      );
      expect(
        HistoryEpisodeMatcher.findBestEpisodeIndex(eps, episodeTitle: '第13集'),
        2,
      );
      expect(
        HistoryEpisodeMatcher.findBestEpisodeIndex(eps, episodeTitle: '第99集'),
        -1,
      );
    });

    test('formatDurationShort 准确格式化 mm:ss 与 h:mm:ss', () {
      expect(HistoryEpisodeMatcher.formatDurationShort(0), '00:00');
      expect(HistoryEpisodeMatcher.formatDurationShort(75), '01:15');
      expect(HistoryEpisodeMatcher.formatDurationShort(3665), '1:01:05');
    });
  });
}
