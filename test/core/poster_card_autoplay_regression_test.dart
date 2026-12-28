import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  group('Poster cards are never treated as auto-playable episodes', () {
    test('movie_2 card with JSON urls payload is not an episode', () {
      final item = RuleItem(
        title: '玉兔资源示例影片',
        url: '{"urls":["https://example.invalid/a.m3u8"],"names":["线路1"]}',
        colType: ArticleColType.movie2,
      );
      expect(MultiLineAggregator.isPlayableEpisode(item), isFalse);
      expect(
        MultiLineAggregator.aggregateAndCollapseEpisodes([item], enabled: false),
        isEmpty,
      );
    });

    test('other poster/grid card types with m3u8 payloads are not episodes', () {
      for (final col in [
        ArticleColType.movie1,
        ArticleColType.movie3,
        ArticleColType.pic1Card,
        ArticleColType.cardPic2,
        ArticleColType.cardPic3,
      ]) {
        final item = RuleItem(
          title: '影片卡片',
          url: 'https://example.invalid/play/index.m3u8',
          colType: col,
        );
        expect(
          MultiLineAggregator.isPlayableEpisode(item),
          isFalse,
          reason: '${col.code} must not trigger detail auto-play',
        );
      }
    });

    test('text_2 episode item still resolves as playable', () {
      final ep = RuleItem(
        title: '第1集',
        url: 'https://example.invalid/ep1.m3u8',
        colType: ArticleColType.text2,
      );
      expect(MultiLineAggregator.isPlayableEpisode(ep), isTrue);
    });
  });
}
