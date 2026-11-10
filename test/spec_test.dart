import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/deepcloud_spec.dart';

void main() {
  group('DeepCloud Source Spec 2.0 & Hiker Adapter Tests', () {
    test('HikerToDeepAdapter correctly maps col_type to LayoutIntent', () {
      final oldMovie = RuleItem(
        title: '肖申克的救赎',
        desc: '9.7分 经典必看',
        img: 'https://example.com/cover.jpg',
        url: 'https://example.com/movie/1',
        colType: ArticleColType.movie3,
      );

      final deepItem = HikerToDeepAdapter.fromRuleItem(oldMovie);
      expect(deepItem.title, '肖申克的救赎');
      expect(deepItem.cover, 'https://example.com/cover.jpg');
      expect(deepItem.badge, '9.7分 经典必看');
      expect(deepItem.layoutIntent, DeepLayoutIntent.posterGrid);
      expect(deepItem.action.type, DeepActionType.detail);
      expect(deepItem.action.target, 'https://example.com/movie/1');
    });

    test('HikerToDeepAdapter maps banner, video, and filter items', () {
      final banner = RuleItem(
        title: '顶部大轮播',
        url: 'https://example.com/banner',
        colType: ArticleColType.pic1Card,
      );
      expect(HikerToDeepAdapter.fromRuleItem(banner).layoutIntent, DeepLayoutIntent.bannerCarousel);

      final video = RuleItem(
        title: '直链视频',
        url: 'https://example.com/test.m3u8',
        colType: ArticleColType.video,
      );
      final videoItem = HikerToDeepAdapter.fromRuleItem(video);
      expect(videoItem.layoutIntent, DeepLayoutIntent.landscapeGrid);
      expect(videoItem.action.type, DeepActionType.play);

      final filterBtn = RuleItem(
        title: '年份: 2024',
        colType: ArticleColType.scrollButton,
      );
      expect(HikerToDeepAdapter.fromRuleItem(filterBtn).layoutIntent, DeepLayoutIntent.filterBar);
    });

    test('DeepMediaDetail and PlayResult serialization roundtrip', () {
      final detail = DeepMediaDetail(
        id: 'media_1001',
        title: '星际穿越',
        cover: 'https://example.com/interstellar.jpg',
        description: '一组宇航员通过虫洞寻找人类新家园的故事',
        releaseYear: '2014',
        rating: 9.4,
        directors: ['克里斯托弗·诺兰'],
        actors: ['马修·麦康纳', '安妮·海瑟薇'],
        playlists: [
          DeepPlaylist(
            sourceId: 'src_4k',
            sourceName: '4K超清原画',
            episodes: [
              DeepEpisode(id: 'ep_1', name: '全片', rawUrl: 'https://stream.example.com/ep1.m3u8', badge: '4K'),
            ],
          ),
        ],
      );

      final json = detail.toJson();
      expect(json['id'], 'media_1001');
      expect(json['title'], '星际穿越');
      expect(json['year'], '2014');
      expect(json['rating'], 9.4);
      expect((json['playlists'] as List).length, 1);

      final reconstructed = DeepMediaDetail.fromJson(json);
      expect(reconstructed.id, detail.id);
      expect(reconstructed.title, detail.title);
      expect(reconstructed.playlists.first.sourceName, '4K超清原画');
      expect(reconstructed.playlists.first.episodes.first.name, '全片');
      expect(reconstructed.playlists.first.episodes.first.badge, '4K');
    });
  });
}
