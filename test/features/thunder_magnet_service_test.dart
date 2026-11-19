import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/thunder_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('迅雷磁力解析与边下边播服务 (ThunderService) 协议测试', () {
    test('1. 验证磁力链接与迅雷直链协议识别契约 (isMagnetOrThunder)', () {
      // 磁力链接标准协议
      expect(
        ThunderService.isMagnetOrThunder('magnet:?xt=urn:btih:d0b7d7f7e91cf5489f6655c65a7f290d24f0c4bb'),
        isTrue,
      );
      expect(
        ThunderService.isMagnetOrThunder('  MAGNET:?xt=urn:btih:ABCDEF123456&dn=Test.mp4  '),
        isTrue,
      );

      // 迅雷专用协议与电驴
      expect(
        ThunderService.isMagnetOrThunder('thunder://QUFodHRwOi8veHh4L3ZpZGVvLm1wNFpa'),
        isTrue,
      );
      expect(
        ThunderService.isMagnetOrThunder('ed2k://|file|test.mkv|104857600|abcdef|/'),
        isTrue,
      );

      // 普通直链绝不触发磁力拦截
      expect(ThunderService.isMagnetOrThunder('https://example.com/live/index.m3u8'), isFalse);
      expect(ThunderService.isMagnetOrThunder('http://127.0.0.1:8080/vod/play.mp4'), isFalse);
      expect(ThunderService.isMagnetOrThunder(''), isFalse);
      expect(ThunderService.isMagnetOrThunder(null), isFalse);
    });

    test('2. 验证 TorrentFileItem 视频文件智能识别与大小格式化', () {
      final videoItem1 = TorrentFileItem.fromMap({
        'fileIndex': 0,
        'fileName': 'Episode.01.1080p.mkv',
        'fileSize': 1572864000, // 1.5 GB
        'subPath': 'Season1',
      });
      expect(videoItem1.isVideo, isTrue);
      expect(videoItem1.formattedSize, '1.5 GB');

      final videoItem2 = TorrentFileItem.fromMap({
        'fileIndex': 1,
        'fileName': 'Movie.4K.HDR.mp4',
        'fileSize': 524288000, // 500 MB
        'subPath': '',
      });
      expect(videoItem2.isVideo, isTrue);
      expect(videoItem2.formattedSize, '500.0 MB');

      final nonVideoItem = TorrentFileItem.fromMap({
        'fileIndex': 2,
        'fileName': 'Sample_Poster.jpg',
        'fileSize': 204800, // 200 KB
        'subPath': '',
      });
      expect(nonVideoItem.isVideo, isFalse);
      expect(nonVideoItem.formattedSize, '200.0 KB');
    });

    test('3. 验证 TorrentMetadataResult 视频文件智能过滤与按体积倒序排列', () {
      final metadata = TorrentMetadataResult.fromMap({
        'torrentPath': '/cache/thunder_torrents/test.torrent',
        'multiFile': true,
        'fileCount': 4,
        'files': [
          {'fileIndex': 0, 'fileName': 'intro.txt', 'fileSize': 1024},
          {'fileIndex': 1, 'fileName': 'Episode_02.mp4', 'fileSize': 800000000},
          {'fileIndex': 2, 'fileName': 'Episode_01.mp4', 'fileSize': 950000000},
          {'fileIndex': 3, 'fileName': 'poster.png', 'fileSize': 2048},
        ],
      });

      expect(metadata.fileCount, 4);
      expect(metadata.files.length, 4);

      // videoFiles 必须只过滤出 mp4 视频，且按体积由大到小排序 (Episode 01 > Episode 02)
      final videos = metadata.videoFiles;
      expect(videos.length, 2);
      expect(videos[0].fileName, 'Episode_01.mp4');
      expect(videos[1].fileName, 'Episode_02.mp4');
    });

    test('4. 验证 ThunderTaskProgress 实时速率与进度计算', () {
      const progress1 = ThunderTaskProgress(
        status: 1,
        downloadSpeed: 3670016, // ~3.5 MB/s
        downloadSize: 500000000,
        fileSize: 1000000000,
      );
      expect(progress1.formattedSpeed, '3.5 MB/s');
      expect(progress1.progressPercent, 0.5);

      const progress2 = ThunderTaskProgress(
        status: 1,
        downloadSpeed: 512000, // 500 KB/s
        downloadSize: 100000000,
        fileSize: 100000000,
      );
      expect(progress2.formattedSpeed, '500 KB/s');
      expect(progress2.progressPercent, 1.0);
    });

    test('5. 验证单例未初始化与空任务停止的安全性与幂等性', () async {
      final service = ThunderService.instance;
      expect(service.activeTaskId, -1);

      // 在无任务时调用 stopTask 安全返回
      final stopped = await service.stopTask(-1);
      expect(stopped, isTrue);
    });
  });
}
