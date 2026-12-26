import 'package:deepcloud_mobile/core/engine/episode_playlist_guard.dart';
import 'package:deepcloud_mobile/core/engine/netdisk_episode_cleaner.dart';
import 'package:deepcloud_mobile/core/history/history_episode_sanitizer.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:flutter_test/flutter_test.dart';

RuleItem _item(String title, String url) => RuleItem(
      title: title,
      url: url,
      colType: ArticleColType.text3,
    );

void main() {
  group('真实用户数据审计 - 剧集清洗与播放队列守卫', () {
    test('打印全部真实样本清洗与守卫判定结果', () {
      final singleSamples = <({
        String input,
        String? parentPath,
        String note,
        String? expectSeries,
        int? expectSeason,
        int? expectEp,
        int? expectEpEnd,
        EpisodeMediaKind? expectKind,
        bool? expectBlocked,
      })>[
        (
          input: '庆余年.第二季.S02E01.2160p.HDR10.60fps.DDP5.1.WEB-DL.H265-GP.mkv',
          parentPath: null,
          note: '标准4K HDR网盘命名',
          expectSeries: '庆余年',
          expectSeason: 2,
          expectEp: 1,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '庆余年2 每日更新 第02集 4K高码率.mp4',
          parentPath: null,
          note: '正片备注含“每日更新”',
          expectSeries: '庆余年2',
          expectSeason: null,
          expectEp: 2,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '庆余年2 第03集 提取码abc1 4K.mp4',
          parentPath: null,
          note: '正片备注含“提取码”',
          expectSeries: '庆余年2',
          expectSeason: null,
          expectEp: 3,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '繁花.Blossoms.Shanghai.E01.4K.国语.mkv',
          parentPath: null,
          note: '中英双名+E01',
          expectSeries: null,
          expectSeason: null,
          expectEp: 1,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '仙逆 [02] 特别篇 PV 4K.mp4',
          parentPath: null,
          note: '纯数字集号+PV字样',
          expectSeries: null,
          expectSeason: null,
          expectEp: 2,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '仙逆 [03] 特辑 4K.mp4',
          parentPath: null,
          note: '纯数字集号+特辑字样',
          expectSeries: null,
          expectSeason: null,
          expectEp: 3,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '大奉打更人 03 花絮.mp4',
          parentPath: null,
          note: '纯花絮视频',
          expectSeries: null,
          expectSeason: null,
          expectEp: 3,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.extra,
          expectBlocked: false,
        ),
        (
          input: '三体 01.mp4',
          parentPath: '/夸克网盘/三体4K高码/花絮预告合集',
          note: '父目录含“花絮预告合集”但子文件是正片',
          expectSeries: '三体',
          expectSeason: null,
          expectEp: 1,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: 'Web.2025.01.mp4',
          parentPath: null,
          note: '短词剧名 Web',
          expectSeries: 'Web',
          expectSeason: null,
          expectEp: 1,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '凡人修仙传 第100集 完结 4K臻彩.mkv',
          parentPath: null,
          note: '百集国漫+完结',
          expectSeries: '凡人修仙传',
          expectSeason: null,
          expectEp: 100,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '凡人修仙传 第101集 主题曲MV 4K.mkv',
          parentPath: null,
          note: '正片标题含MV',
          expectSeries: null,
          expectSeason: null,
          expectEp: 101,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '2012.1080p.BluRay.x264.mp4',
          parentPath: null,
          note: '纯年份电影名 2012',
          expectSeries: '2012',
          expectSeason: null,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '沙丘2.Dune.Part.Two.2024.2160p.DV.HDR10+.mkv',
          parentPath: null,
          note: '续集数字不应误判为第2集',
          expectSeries: null,
          expectSeason: null,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '流浪地球2.2023.4K.60帧.mp4',
          parentPath: null,
          note: '续集数字电影不应误判为第2集',
          expectSeries: '流浪地球2',
          expectSeason: null,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '唐朝诡事录之西行 S01E01-E02 合并集 4K.mkv',
          parentPath: null,
          note: '合并集范围',
          expectSeries: null,
          expectSeason: 1,
          expectEp: 1,
          expectEpEnd: 2,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '奔跑吧第12季 20240426.mp4',
          parentPath: null,
          note: '日期型综艺',
          expectSeries: '奔跑吧',
          expectSeason: 12,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '关注公众号领取更多资源.mp4',
          parentPath: null,
          note: '广告推广视频',
          expectSeries: null,
          expectSeason: null,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.promo,
          expectBlocked: true,
        ),
        (
          input: '第01集 4K.srt',
          parentPath: null,
          note: '外挂字幕文件',
          expectSeries: null,
          expectSeason: null,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.nonVideo,
          expectBlocked: true,
        ),
        (
          input: '全部转存',
          parentPath: null,
          note: '网盘控制按钮',
          expectSeries: null,
          expectSeason: null,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.control,
          expectBlocked: true,
        ),
        (
          input: 'sample.1080p.mkv',
          parentPath: null,
          note: '样片',
          expectSeries: null,
          expectSeason: null,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.sample,
          expectBlocked: true,
        ),
        (
          input: '庆余年2 官方预告.mp4',
          parentPath: null,
          note: '预告片',
          expectSeries: null,
          expectSeason: null,
          expectEp: null,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.trailer,
          expectBlocked: false,
        ),
        (
          input: '001.mp4',
          parentPath: '/三体 第一季/4K原盘',
          note: '纯编号文件继承父目录剧名与季号',
          expectSeries: '三体',
          expectSeason: 1,
          expectEp: 1,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: 'E01_264_1080p.mp4',
          parentPath: null,
          note: '带264技术数字',
          expectSeries: null,
          expectSeason: null,
          expectEp: 1,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
        (
          input: '某剧 第01集 2024 每日更新',
          parentPath: null,
          note: '海阔列表正片标题带“每日更新”',
          expectSeries: null,
          expectSeason: null,
          expectEp: 1,
          expectEpEnd: null,
          expectKind: EpisodeMediaKind.episode,
          expectBlocked: false,
        ),
      ];

      final mismatches = <String>[];
      for (final s in singleSamples) {
        final meta = NetdiskEpisodeCleaner.parse(s.input, parentPath: s.parentPath);
        final blocked = EpisodePlaylistGuard.isBlockedNonMediaItem(
          _item(s.input, 'https://pan.example/video/test.mp4'),
        );
        final polluted = HistoryEpisodeSanitizer.isPollutedSnapshotEntry(
          s.input,
          url: 'https://pan.example/video/test.mp4',
        );
        final errs = <String>[];
        if (s.expectSeries != null && meta.seriesTitle != s.expectSeries) {
          errs.add('series="${meta.seriesTitle}" (期望 "${s.expectSeries}")');
        }
        if (s.expectSeason != null && meta.season != s.expectSeason) {
          errs.add('season=${meta.season} (期望 ${s.expectSeason})');
        }
        if (s.expectEp != null && meta.episode != s.expectEp) {
          errs.add('ep=${meta.episode} (期望 ${s.expectEp})');
        } else if (s.expectEp == null && s.note.contains('不应误判') && meta.episode != null) {
          errs.add('ep=${meta.episode} (期望 null)');
        }
        if (s.expectEpEnd != null && meta.episodeEnd != s.expectEpEnd) {
          errs.add('epEnd=${meta.episodeEnd} (期望 ${s.expectEpEnd})');
        }
        if (s.expectKind != null && meta.kind != s.expectKind) {
          errs.add('kind=${meta.kind.name} (期望 ${s.expectKind!.name})');
        }
        if (s.expectBlocked != null && blocked != s.expectBlocked) {
          errs.add('blocked=$blocked (期望 ${s.expectBlocked})');
        }
        if (s.expectBlocked == false && polluted) {
          errs.add('snapshotPolluted=true (期望 false)');
        }
        if (errs.isNotEmpty) {
          mismatches.add('❌ [${s.note}] "${s.input}" -> ${errs.join(', ')}');
        }
      }

      // 批量测试：同目录含纯数字正片 + 广告 + 字幕 + 花絮 + 每日更新备注
      final batchFiles = [
        '庆余年2 01 4K.mp4',
        '庆余年2 02 4K 每日更新.mp4',
        '庆余年2 03 4K.mp4',
        '庆余年2 04 4K.mp4',
        '庆余年2 01 1080P.mp4',
        '关注公众号领取更多资源.mp4',
        '庆余年2.srt',
        '庆余年2 预告.mp4',
      ];
      final grouped = NetdiskEpisodeCleaner.groupBatchByEpisode(batchFiles);
      // 预期 4 集正片（01折叠2个版本，02/03/04各1个），若 02 被误判 promo 就会只剩 3 集
      expect(grouped.length, 4);

      // 播放队列守卫测试：锚点点第 1 集，列表含第 2 集（每日更新备注）与推广视频
      final cluster = [
        _item('庆余年2 第01集 4K.mp4', 'https://pan.example/1.mp4'),
        _item('庆余年2 第02集 4K 每日更新.mp4', 'https://pan.example/2.mp4'),
        _item('庆余年2 第03集 4K.mp4', 'https://pan.example/3.mp4'),
        _item('关注公众号获取密码.mp4', 'https://pan.example/ad.mp4'),
        _item('庆余年2.srt', 'https://pan.example/sub.srt'),
        _item('全部转存', 'https://pan.example/save'),
      ];
      final q = EpisodePlaylistGuard.filterCleanPlaylist(cluster, cluster.first);
      final queueTitles = q.items.map((e) => e.title).toList();

      expect(mismatches, isEmpty, reason: '存在真实样本误判:\n${mismatches.join('\n')}');
      expect(grouped, hasLength(4), reason: '批量折叠应保留全部 4 集正片（含“每日更新”第 2 集）');
      expect(
        queueTitles,
        [
          '庆余年2 第01集 4K.mp4',
          '庆余年2 第02集 4K 每日更新.mp4',
          '庆余年2 第03集 4K.mp4',
        ],
        reason: '播放队列不得误踢带“每日更新”的正片第 2 集',
      );
    });
  });
}
