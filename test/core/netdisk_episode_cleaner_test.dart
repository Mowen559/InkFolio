import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/engine/netdisk_episode_cleaner.dart';
import 'package:deepcloud_mobile/core/engine/series_analyzer.dart';
import 'package:deepcloud_mobile/core/history/history_display_formatter.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads/download_series_grouping.dart';

void main() {
  group('NetdiskEpisodeCleaner 网盘不规则命名与多季分集精准清洗', () {
    test('准确清洗网盘多层括号/年份/编码/音轨噪音并提取季与集（不被 2024/2160/265/5.1 误导）', () {
      final m1 = NetdiskEpisodeCleaner.parse(
        '[夸克] 庆余年.2024.第2季.2160p.HEVC.10bit.DDP5.1.EP08-ADE.mkv',
      );
      expect(m1.seriesTitle, equals('庆余年'));
      expect(m1.season, equals(2));
      expect(m1.episode, equals(8));
      expect(m1.year, equals(2024));
      expect(m1.isExplicitSeasonEpisode, isTrue);
      expect(m1.episodeKey, equals('S2-E8'));
      expect(m1.formattedEpisodeLabel, equals('S2·第08集'));

      final m2 = NetdiskEpisodeCleaner.parse(
        '诡秘之主 S01E12 4K HDR10 x265 AAC2.0 [4B12F8A9].mp4',
      );
      expect(m2.seriesTitle, equals('诡秘之主'));
      expect(m2.season, equals(1));
      expect(m2.episode, equals(12));
      expect(m2.episodeKey, equals('S1-E12'));

      final m3 = NetdiskEpisodeCleaner.parse('三体 第二季 第十二集 1080P 中字.mkv');
      expect(m3.seriesTitle, equals('三体'));
      expect(m3.season, equals(2));
      expect(m3.episode, equals(12));
      expect(m3.isExplicitSeasonEpisode, isTrue);
    });

    test('支持从父目录层级继承剧名与季号，且支持 SP/OVA 特辑与同组批量众数补全', () {
      final nested = NetdiskEpisodeCleaner.parse(
        '1080p_x265_07.mkv',
        parentPath: '/阿里云盘/凡人修仙传/Season 3',
      );
      expect(nested.seriesTitle, equals('凡人修仙传'));
      expect(nested.season, equals(3));
      expect(nested.episode, equals(7));

      final special = NetdiskEpisodeCleaner.parse('葬送的芙莉莲 S01 OVA 1080p.mkv');
      expect(special.specialTag, equals('OVA'));
      expect(special.episodeKey, contains('_OVA'));

      final batch = NetdiskEpisodeCleaner.cleanBatch([
        '剑来.第1季.2160p.EP01.mkv',
        '剑来.第1季.2160p.EP02.mkv',
        'EP03_1080p.mkv',
      ]);
      expect(batch[2].seriesTitle, equals('剑来'));
      expect(batch[2].season, equals(1));
      expect(batch[2].episode, equals(3));
    });

    test('多线路聚合与 Cluster Key 对跨站「第2季 第08集」与「S02E08」同集归一融合', () {
      final k1 = MultiLineAggregator.extractUniversalEpisodeKey(
        '庆余年.2024.第2季.2160p.HEVC.10bit.EP08.mkv',
      );
      final k2 = MultiLineAggregator.extractUniversalEpisodeKey('S02E08');
      expect(k1.key, equals('S2-E8'));
      expect(k2.key, equals('S2-E8'));
      expect(EpisodeCluster.extractUniversalEpisodeKey('第2季 第08集'), equals('S2-E8'));

      // 日期分期保护：不应把 2026-11-03 拆成第 3 集
      final d = MultiLineAggregator.extractUniversalEpisodeKey('Running.Man.2026-11-03.1080p.mp4');
      expect(d.key, equals('20261103'));

      // 系列标题清洗：仅对网盘噪声文件名去噪，普通带季名保持完整
      expect(SeriesAnalyzer.resolveTrueSeriesTitle(
        pageTitle: '详情',
        parentItemTitle: '庆余年.2024.第2季.2160p.HEVC.mkv',
      ), equals('庆余年'));
      expect(SeriesAnalyzer.resolveTrueSeriesTitle(
        pageTitle: '第01集',
        parentItemTitle: '庆余年 第二季',
      ), equals('庆余年 第二季'));

      // 多线路聚合不混淆不同季的同集号
      final raw = [
        RuleItem(title: '第1季 第01集', colType: ArticleColType.flexButton, url: 'https://v.com/s1e1.m3u8'),
        RuleItem(title: '第2季 第01集', colType: ArticleColType.flexButton, url: 'https://v.com/s2e1.m3u8'),
        RuleItem(title: 'S02E01', colType: ArticleColType.flexButton, url: 'https://v2.com/s2e1.m3u8'),
      ];
      final fused = EpisodeCluster.aggregateAndCollapseEpisodes(raw);
      expect(fused.length, equals(2));
      expect(fused.firstWhere((e) => e.episodeKey == 'S2-E1').lineCount, equals(2));
    });

    test('历史记录与离线缓存分组同步精准拆分网盘文件名并按 S*100000+E 升序排序', () {
      final hist = HistoryDisplayFormatter.extractSeriesAndEpisode(
        rawTitle: '[夸克] 庆余年.2024.第2季.2160p.HEVC.EP08-ADE.mkv',
      );
      expect(hist.seriesTitle, equals('庆余年'));
      expect(hist.episodeTitle, equals('S2·第08集'));

      final dl = DownloadSeriesGrouping.extractSeriesAndEpisode({
        'series_title': '漫长的季节.2023.S01E06.2160p.x265.10bit.mp4',
      });
      expect(dl.seriesName, equals('漫长的季节'));
      expect(dl.episodeLabel, equals('S1·第06集'));

      final s1e10 = DownloadSeriesGrouping.extractEpisodeSortNumber('S1·第10集');
      final s2e01 = DownloadSeriesGrouping.extractEpisodeSortNumber('S2·第01集');
      expect(s1e10! < s2e01!, isTrue);
    });
  });
}
