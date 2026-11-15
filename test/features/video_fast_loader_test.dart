import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/video_fast_loader_service.dart';

void main() {
  group('VideoFastLoaderService 移动端秒播并发赛马与分片预热测试', () {
    test('1. 单线路或空列表快速返回，零额外网络开销', () async {
      const track1 = M3u8Track(
        label: '线路 1',
        url: 'https://cdn.example.com/line1.m3u8',
        bandwidth: 2000,
      );

      final result = await VideoFastLoaderService.instance.raceFastestTrack([track1]);
      expect(result.url, equals(track1.url));
      expect(result.label, equals('线路 1'));
    });

    test('2. 多线路赛马若包含本地文件优先秒出', () async {
      const remoteTrack = M3u8Track(
        label: '远程慢速线路',
        url: 'https://slow-cdn.example.com/video.m3u8',
        bandwidth: 3000,
      );
      const localTrack = M3u8Track(
        label: '本地已缓存',
        url: 'file:///data/user/0/cache/video.mp4',
        bandwidth: 0,
      );

      final winner = await VideoFastLoaderService.instance.raceFastestTrack(
        [remoteTrack, localTrack],
        maxTimeoutMs: 1000,
      );

      expect(winner.url, equals(localTrack.url));
      expect(winner.label, equals('本地已缓存'));
    });

    test('3. 过滤已知停运/假源切片，直接赛马剩余有效源', () async {
      const blockedTrack = M3u8Track(
        label: '假源或停运切片',
        url: 'https://v.trgfd.cn/66.m3u8',
        bandwidth: 0,
      );
      const validTrack = M3u8Track(
        label: '备用正常线路',
        url: 'file:///cache/backup.mp4',
        bandwidth: 1500,
      );

      final winner = await VideoFastLoaderService.instance.raceFastestTrack(
        [blockedTrack, validTrack],
        maxTimeoutMs: 1000,
      );

      expect(winner.url, equals(validTrack.url));
      expect(winner.label, equals('备用正常线路'));
    });

    test('4. 探测超时时安全平滑降级，返回第一顺位合法线路', () async {
      const slow1 = M3u8Track(
        label: '不可达线路 A',
        url: 'http://192.0.2.1/timeout_a.m3u8', // 192.0.2.0/24 TEST-NET 不可达
        bandwidth: 2000,
      );
      const slow2 = M3u8Track(
        label: '不可达线路 B',
        url: 'http://192.0.2.2/timeout_b.m3u8',
        bandwidth: 1500,
      );

      final stopwatch = Stopwatch()..start();
      final winner = await VideoFastLoaderService.instance.raceFastestTrack(
        [slow1, slow2],
        maxTimeoutMs: 300, // 缩短测试超时
      );
      stopwatch.stop();

      expect(winner.url, equals(slow1.url));
      expect(stopwatch.elapsedMilliseconds, lessThan(800));
    });

    test('5. prewarmM3u8Segments 对非网络或非 M3U8 格式静默跳过', () async {
      // 验证不会抛出异常
      await expectLater(
        VideoFastLoaderService.instance.prewarmM3u8Segments('file:///local/test.mp4'),
        completes,
      );
      await expectLater(
        VideoFastLoaderService.instance.prewarmM3u8Segments('https://cdn.example.com/test.mp4'),
        completes,
      );
    });

    test('6. hasSensitiveAuthToken 正确识别 auth_key/token/sign 并直通首选线路杜绝 403', () async {
      const sensitiveTrack = M3u8Track(
        label: '原画防盗链流',
        url: 'https://ppvod011.blbtgg.com/splitOut/index.m3u8?auth_key=1794497890-5cc6d3c55c0e4802a6cf8d9386872b9c',
        bandwidth: 3000,
      );
      const backupTrack = M3u8Track(
        label: '备选流',
        url: 'https://ppvod011.blbtgg.com/splitOut/index2.m3u8?auth_key=1794497890-abcdef',
        bandwidth: 2000,
      );

      expect(VideoFastLoaderService.hasSensitiveAuthToken(sensitiveTrack.url), isTrue);

      final winner = await VideoFastLoaderService.instance.raceFastestTrack([sensitiveTrack, backupTrack]);
      // 直接直通返回首选，零探针网络请求
      expect(winner.url, equals(sensitiveTrack.url));
      expect(winner.label, equals('原画防盗链流'));
    });

    test('7. prewarmM3u8Segments 遇敏感 auth_key 静默跳过不产生预请求', () async {
      await expectLater(
        VideoFastLoaderService.instance.prewarmM3u8Segments(
          'https://ppvod011.blbtgg.com/splitOut/index.m3u8?auth_key=1794497890-5cc6d3c55c0e4802a6cf8d9386872b9c',
        ),
        completes,
      );
    });
  });
}
