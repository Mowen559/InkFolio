import 'dart:convert';
import 'package:deepcloud_mobile/core/history/history_episode_snapshot.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HistoryCoverResolver (via HistoryEpisodeSnapshot)', () {
    test('extractPersistedCoverUrl supports common cover keys across detailExtra, pageParams, and top-level', () {
      expect(
        HistoryEpisodeSnapshot.extractPersistedCoverUrl({'pic': 'https://img.example.com/a.jpg'}),
        'https://img.example.com/a.jpg',
      );
      expect(
        HistoryEpisodeSnapshot.extractPersistedCoverUrl({'pic_url': 'https://img.example.com/b.jpg'}),
        'https://img.example.com/b.jpg',
      );
      expect(
        HistoryEpisodeSnapshot.extractPersistedCoverUrl({'detailExtra': {'poster': 'https://img.example.com/c.jpg'}}),
        'https://img.example.com/c.jpg',
      );
      expect(
        HistoryEpisodeSnapshot.extractPersistedCoverUrl({'pageParams': {'img': 'https://img.example.com/d.jpg'}}),
        'https://img.example.com/d.jpg',
      );
      expect(
        HistoryEpisodeSnapshot.extractPersistedCoverUrl(
          {'detailExtra': {'__coverUrl': 'https://img.example.com/nested.jpg'}},
          rowPicUrl: 'null',
        ),
        'https://img.example.com/nested.jpg',
      );
      expect(
        HistoryEpisodeSnapshot.extractPersistedCoverUrl(
          {'cover': 'hiker://empty'},
          rowPicUrl: 'hiker://images/null',
        ),
        isNull,
      );
    });

    test('extractCoverFromExtraJson handles valid and malformed JSON safely', () {
      final raw = jsonEncode({
        'detailExtra': {'__coverUrl': 'https://img.example.com/ok.jpg'},
      });
      expect(HistoryEpisodeSnapshot.extractCoverFromExtraJson(raw), 'https://img.example.com/ok.jpg');
      expect(HistoryEpisodeSnapshot.extractCoverFromExtraJson('not-json'), isNull);
      expect(HistoryEpisodeSnapshot.extractCoverFromExtraJson(''), isNull);
    });

    test('resolveDetailCoverUrl falls back from empty rootItem.img to extra or poster detail item', () {
      final rootWithImg = RuleItem(
        title: '电影A',
        img: 'https://img.example.com/root.jpg',
        colType: ArticleColType.movie3,
      );
      expect(
        HistoryEpisodeSnapshot.resolveDetailCoverUrl(rootWithImg, [
          RuleItem(title: 'poster', img: 'https://img.example.com/other.jpg', colType: ArticleColType.movie1VerticalPic),
        ]),
        'https://img.example.com/root.jpg',
      );

      final rootEmpty = RuleItem(
        title: '电影B',
        img: '  ',
        colType: ArticleColType.text1,
      );
      final resolved = HistoryEpisodeSnapshot.resolveDetailCoverUrl(rootEmpty, [
        RuleItem(title: 'icon', img: 'https://img.example.com/icon.png', colType: ArticleColType.icon4),
        RuleItem(title: 'logo', img: 'https://img.example.com/logo.png', colType: ArticleColType.movie3),
        RuleItem(title: 'header', img: 'https://img.example.com/hero.jpg', colType: ArticleColType.movie1VerticalPic),
      ]);
      expect(resolved, 'https://img.example.com/hero.jpg');

      final wrapped = HistoryEpisodeSnapshot.withResolvedCover(rootEmpty, [
        RuleItem(title: 'avatar', img: 'https://img.example.com/avatar.jpg', colType: ArticleColType.avatar),
        RuleItem(title: 'favicon', img: 'https://img.example.com/favicon.ico', colType: ArticleColType.movie3),
        RuleItem(title: 'card', img: 'https://img.example.com/card.jpg', colType: ArticleColType.movie3),
      ]);
      expect(wrapped.img, 'https://img.example.com/card.jpg');

      final rootFromExtra = RuleItem(
        title: '电影C',
        img: '',
        extra: const {'poster': 'https://img.example.com/from-extra.jpg'},
      );
      expect(HistoryEpisodeSnapshot.resolveDetailCoverUrl(rootFromExtra, const []), 'https://img.example.com/from-extra.jpg');
    });
  });
}
