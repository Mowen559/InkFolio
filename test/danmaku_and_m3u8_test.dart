import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DanmakuService 弹幕双擎网关与规范 6.3 验证', () {
    test('片名清洗与集数提取算法', () {
      final service = DanmakuService.instance;

      expect(service.cleanSearchTitle('咒术回战 涉谷事变 [4K 60fps]'), equals('咒术回战 涉谷事变'));
      expect(service.cleanSearchTitle('流浪地球2.2023.1080p.hevc.mkv'), equals('流浪地球2'));
      expect(service.cleanSearchTitle('【4K杜比视界】沙丘 2.mp4'), equals('沙丘 2'));

      expect(service.extractEpisodeIndex('第 07 话'), equals(7));
      expect(service.extractEpisodeIndex('第12集 最终回'), equals(12));
      expect(service.extractEpisodeIndex('EP03'), equals(3));
      expect(service.extractEpisodeIndex('ep.05'), equals(5));
      expect(service.extractEpisodeIndex('08'), equals(8));
    });

    test('DanmakuItem DDP 列表格式解析', () {
      final raw = [12.5, 1, 16777215, 'user', '高能预警！'];
      final item = DanmakuItem.fromDdpList(raw);

      expect(item.time, equals(12.5));
      expect(item.mode, equals(1));
      expect(item.text, equals('高能预警！'));
      expect(item.color.value, equals(0xFFFFFFFF));
    });

    test('脱机自治与静默降级：非法或不可达片名不抛出异常', () async {
      final service = DanmakuService.instance;
      // 测试极端输入，确保 100% 静默返回空列表，杜绝弹窗或异常崩溃
      final result = await service.fetchDanmaku(
        seriesTitle: '一串完全不存在的测试番剧_xyz_99999999',
        episodeTitle: '第999集',
      );
      expect(result, isEmpty);
    });
  });

  group('M3u8QualityService 码率感知与画质置顶验证 (规范 6.3)', () {
    test('解析多码率 Master Playlist 并最高画质置顶', () {
      final service = M3u8QualityService.instance;
      const masterContent = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
360p.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=4042000,RESOLUTION=1920x1080
1080p.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2100000,RESOLUTION=1280x720
720p.m3u8
''';
      final tracks = service.parseMasterPlaylist(masterContent, 'https://cdn.example.com/live/master.m3u8');

      expect(tracks.length, equals(3));
      // 必须最高码率 (4042000) 置顶第一顺位
      expect(tracks[0].bandwidth, equals(4042000));
      expect(tracks[0].label, contains('1080P'));
      expect(tracks[0].isDefault, isTrue);
      expect(tracks[0].url, equals('https://cdn.example.com/live/1080p.m3u8'));

      // 第二顺位 720P
      expect(tracks[1].bandwidth, equals(2100000));
      expect(tracks[1].isDefault, isFalse);
      expect(tracks[1].url, equals('https://cdn.example.com/live/720p.m3u8'));

      // 第三顺位 360P
      expect(tracks[2].bandwidth, equals(800000));
      expect(tracks[2].isDefault, isFalse);
    });

    test('恶意广告源与停运假源过滤拦截', () {
      final service = M3u8QualityService.instance;
      expect(service.isBlockedOrDecommissioned('https://v.trgfd.cn/66.m3u8'), isTrue);
      expect(service.isBlockedOrDecommissioned('https://badhost.com/404.mp4'), isTrue);
      expect(service.isBlockedOrDecommissioned('https://good.cdn.com/stream.m3u8'), isFalse);
    });
  });
}
