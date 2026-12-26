import 'package:deepcloud_mobile/core/engine/episode_catalog_enhancer.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/engine/netdisk_episode_cleaner.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NetdiskEpisodeCleaner V2 三层清洗与播放队列净化', () {
    test('保留分辨率/HDR/语言/字幕/版本/合并集并正确分类非视频与广告推广', () {
      final merged = NetdiskEpisodeCleaner.parse(
        '[神秘组] 庆余年 S02E01-E02 2160p HDR10 国语 中字 v2.mkv',
      );
      expect(merged.seriesTitle, '庆余年');
      expect(merged.season, 2);
      expect(merged.episode, 1);
      expect(merged.episodeEnd, 2);
      expect(merged.isMergedEpisode, isTrue);
      expect(merged.resolution, '2160P');
      expect(merged.hdr, 'HDR10');
      expect(merged.audioLang, '国语');
      expect(merged.subtitle, '中字');
      expect(merged.version, 'v2');
      expect(merged.formattedEpisodeLabel, 'S2·第01-02集');
      expect(merged.kind, EpisodeMediaKind.episode);

      for (final junk in [
        '更多4K资源关注公众号.mp4',
        '防失联说明.txt',
        '第01集.ass',
        'Sample.mkv',
        'NCOP01.mkv',
        '官方预告片.mp4',
        '转存全部',
      ]) {
        final m = NetdiskEpisodeCleaner.parse(junk);
        expect(m.kind.isMainPlaybackCandidate, isFalse, reason: '$junk 不应作为正片');
      }

      // 防误杀：含明确正片编号前缀时不得归为预告/花絮
      final safeEp = NetdiskEpisodeCleaner.parse('第01集 预告之外.mp4');
      expect(safeEp.kind, EpisodeMediaKind.episode);
      expect(safeEp.episode, 1);
    });

    test('跨文件 LCP/LCS 差分对齐在未知压制组与多余数字下精准提取递增集号', () {
      final batch = NetdiskEpisodeCleaner.cleanBatch([
        '[神秘组] 狂飙 - 01 [60帧][新编码][尾巴99].mkv',
        '[神秘组] 狂飙 - 02 [60帧][新编码][尾巴99].mkv',
        '[神秘组] 狂飙 - 03 [60帧][新编码][尾巴99].mkv',
        '[神秘组] 狂飙 - 04 [60帧][新编码][尾巴99].mkv',
      ]);
      expect(batch.map((e) => e.episode), [1, 2, 3, 4]);
      for (final m in batch) {
        expect(m.kind, EpisodeMediaKind.episode);
      }
    });

    test('忽略 4K/国语等版本目录并继承剧名与 Extras 非正片语义', () {
      final nested = NetdiskEpisodeCleaner.parse(
        '03.mkv',
        parentPath: '/夸克网盘/繁花/Season 1/4K国语版',
      );
      expect(nested.seriesTitle, '繁花');
      expect(nested.season, 1);
      expect(nested.episode, 3);

      final extra = NetdiskEpisodeCleaner.parse(
        'clip01.mp4',
        parentPath: '/夸克网盘/繁花/Extras',
      );
      expect(extra.kind, EpisodeMediaKind.extra);
      expect(extra.kind.isMainPlaybackCandidate, isFalse);
    });

    test('同集多版本折叠排序优选更高画质/HDR/国语', () {
      final groups = NetdiskEpisodeCleaner.groupBatchByEpisode([
        '繁花 S01E01 1080p.mkv',
        '繁花 S01E01 2160p HDR10 国语 v2.mkv',
        '更多资源关注公众号.mp4',
        '繁花 S01E02 1080p.mkv',
      ]);
      expect(groups, hasLength(2));
      expect(groups.first.versionCount, 2);
      expect(groups.first.primary.resolution, '2160P');
      expect(groups.first.primary.hdr, 'HDR10');
    });

    test('播放队列净化守卫剔除非视频、广告、Sample、花絮且不中断后续正片', () {
      final items = [
        RuleItem(title: 'EP01.mkv', colType: ArticleColType.text1, url: 'https://v.com/1@lazyRule=play'),
        RuleItem(title: '防失联说明.txt', colType: ArticleColType.text1, url: 'https://v.com/readme@lazyRule=play'),
        RuleItem(title: '字幕.ass', colType: ArticleColType.text1, url: 'https://v.com/sub.ass@lazyRule=play'),
        RuleItem(title: 'Sample.mkv', colType: ArticleColType.text1, url: 'https://v.com/sample@lazyRule=play'),
        RuleItem(title: 'EP02.mkv', colType: ArticleColType.text1, url: 'https://v.com/2@lazyRule=play'),
        RuleItem(title: 'NCOP01.mkv', colType: ArticleColType.text1, url: 'https://v.com/ncop@lazyRule=play'),
        RuleItem(title: 'EP03.mkv', colType: ArticleColType.text1, url: 'https://v.com/3@lazyRule=play'),
        RuleItem(title: '转存全部', colType: ArticleColType.flexButton, url: 'https://v.com/save@lazyRule=play'),
      ];
      expect(EpisodeCluster.isPlayableEpisode(items[1]), isFalse);
      expect(EpisodeCluster.isPlayableEpisode(items[2]), isFalse);
      expect(EpisodeCluster.isPlayableEpisode(items[3]), isFalse);
      expect(EpisodeCluster.isPlayableEpisode(items[7]), isFalse);

      final playlist = EpisodeCluster.buildPlayerPlaylist(items, items[0]);
      expect(playlist.episodes.map((e) => e['title']), ['EP01.mkv', 'EP02.mkv', 'EP03.mkv']);
      expect(playlist.initialIndex, 0);

      // 用户主动点播预告片时保底保留该单条
      final trailer = RuleItem(title: '官方预告片.mp4', colType: ArticleColType.text1, url: 'https://v.com/t@lazyRule=play');
      final trailerList = EpisodeCluster.buildPlayerPlaylist([items[0], trailer], trailer);
      expect(trailerList.episodes.map((e) => e['title']), ['官方预告片.mp4']);
    });

    test('第 2 层 TMDB 绝对集号跨季映射与第 3 层手动校正 / AI 整理边界校验', () {
      final raw = [
        NetdiskEpisodeCleaner.parse('某番剧 13.mkv'),
        NetdiskEpisodeCleaner.parse('某番剧 14.mkv'),
      ];
      final mapped = EpisodeCatalogEnhancer.applyTmdbSeasonMap(
        raw,
        officialSeriesTitle: '某番剧',
        seasonEpisodes: {
          1: [for (var i = 1; i <= 12; i++) TmdbEpisodeRef(season: 1, episode: i, title: 'S1E$i')],
          2: const [
            TmdbEpisodeRef(season: 2, episode: 1, title: '新的篇章'),
            TmdbEpisodeRef(season: 2, episode: 2, title: '再会'),
          ],
        },
      );
      expect(mapped[0].season, 2);
      expect(mapped[0].episode, 1);
      expect(mapped[0].formattedEpisodeLabel, 'S2·第01集 · 新的篇章');
      expect(mapped[1].season, 2);
      expect(mapped[1].episode, 2);

      final corrected = EpisodeCatalogEnhancer.applyCorrectionRule(
        raw,
        const EpisodeCorrectionRule(seasonOverride: 3, episodeOffset: -12, excludedIndices: {1}),
      );
      expect(corrected[0].season, 3);
      expect(corrected[0].episode, 1);
      expect(corrected[1].kind, EpisodeMediaKind.control);

      final prompt = EpisodeCatalogEnhancer.buildAiCleanupPrompt(['乱码A.mp4'], folderName: '测试目录');
      expect(prompt, contains('测试目录'));
      expect(prompt, contains('0: 乱码A.mp4'));

      final aiParsed = EpisodeCatalogEnhancer.parseAiCleanupResponse(
        '```json\n[{"index":0,"season":1,"episode":5,"episodeEnd":6,"kind":"episode"},{"index":99,"season":1,"episode":1,"kind":"episode"},{"index":1,"season":-1,"episode":-2,"kind":"extra"}]\n```',
        raw,
      );
      expect(aiParsed[0].season, 1);
      expect(aiParsed[0].episode, 5);
      expect(aiParsed[0].episodeEnd, 6);
      expect(aiParsed[1].kind, EpisodeMediaKind.extra);
      expect(aiParsed[1].episode, 14); // 非法负数集号被拒绝，保留原值
    });
  });
}
