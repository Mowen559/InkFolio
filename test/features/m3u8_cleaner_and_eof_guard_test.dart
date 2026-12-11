import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/m3u8_cleaner_service.dart';
import 'package:deepcloud_mobile/core/player/player_eof_and_progress_guard.dart';

String _buildMainSegments(String base, int count, {int dur = 10}) {
  final sb = StringBuffer();
  for (var i = 0; i < count; i++) {
    sb.writeln('#EXTINF:$dur.0,');
    sb.writeln('$base/seg_$i.ts');
  }
  return sb.toString().trimRight();
}

void main() {
  group('M3u8CleanerService 中插广告剔除与断层自愈', () {
    test('1. 自动剔除成对 DISCONTINUITY 包裹的中插短广告段并保留 ENDLIST', () {
      final manifest = [
        '#EXTM3U',
        '#EXT-X-VERSION:3',
        _buildMainSegments('https://cdn.movie.com/v1', 6),
        '#EXT-X-DISCONTINUITY',
        '#EXTINF:5.0,',
        'https://ad.server.cn/ad1.ts',
        '#EXTINF:5.0,',
        'https://ad.server.cn/ad2.ts',
        '#EXT-X-DISCONTINUITY',
        _buildMainSegments('https://cdn.movie.com/v2', 6),
        '#EXT-X-ENDLIST',
      ].join('\n');

      final cleaned = M3u8CleanerService.instance.fixM3u8(
        'https://cdn.movie.com/index.m3u8',
        manifest,
      );
      expect(cleaned.contains('ad.server.cn'), isFalse);
      expect(cleaned.contains('https://cdn.movie.com/v1/seg_0.ts'), isTrue);
      expect(cleaned.contains('https://cdn.movie.com/v2/seg_5.ts'), isTrue);
      expect(cleaned.contains('#EXT-X-ENDLIST'), isTrue);
    });

    test('2. 加密流中夹杂 METHOD=NONE 明文广告段自动剔除', () {
      final manifest = [
        '#EXTM3U',
        '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"',
        _buildMainSegments('https://cdn.movie.com/main', 10),
        '#EXT-X-DISCONTINUITY',
        '#EXT-X-KEY:METHOD=NONE',
        '#EXTINF:6.0,',
        'https://cdn.movie.com/ads/mid_ad.ts',
        '#EXT-X-DISCONTINUITY',
        '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"',
        _buildMainSegments('https://cdn.movie.com/main2', 5),
        '#EXT-X-ENDLIST',
      ].join('\n');

      final cleaned = M3u8CleanerService.instance.fixM3u8(
        'https://cdn.movie.com/play/index.m3u8',
        manifest,
      );
      expect(cleaned.contains('mid_ad.ts'), isFalse);
      expect(cleaned.contains('URI="https://cdn.movie.com/play/key.bin"'), isTrue);
      expect(cleaned.contains('https://cdn.movie.com/main2/seg_0.ts'), isTrue);
    });

    test('3. 兼容海阔 M3u8ClearAdRule 按累计时长与正则清洗', () {
      final manifest = [
        '#EXTM3U',
        _buildMainSegments('https://vip.lz.com/m', 10),
        '#EXT-X-DISCONTINUITY',
        '#EXTINF:6.4,',
        'https://vip.lz.com/m/promo_a.ts',
        '#EXTINF:7.1,',
        'https://vip.lz.com/m/promo_b.ts',
        '#EXT-X-DISCONTINUITY',
        _buildMainSegments('https://vip.lz.com/m2', 4),
        '#EXT-X-ENDLIST',
      ].join('\n');

      final cleaned = M3u8CleanerService.instance.fixM3u8(
        'https://vip.lz.com/index.m3u8',
        manifest,
        stripDiscontinuityAds: false,
        clearAdRules: const [
          M3u8ClearAdRule(name: 'lz', hosts: ['lz.com'], regex: ['13.5']),
        ],
      );
      expect(cleaned.contains('promo_a.ts'), isFalse);
      expect(cleaned.contains('https://vip.lz.com/m2/seg_0.ts'), isTrue);
    });

    test('4. 残余跨域切片突变自动补齐 #EXT-X-DISCONTINUITY', () {
      const manifest = '''
#EXTM3U
#EXTINF:10.0,
https://cdn-a.com/1.ts
#EXTINF:10.0,
https://cdn-b.com/2.png
#EXT-X-ENDLIST
''';
      final cleaned = M3u8CleanerService.instance.fixM3u8(
        'https://cdn-a.com/index.m3u8',
        manifest,
      );
      expect(cleaned.contains('#EXT-X-DISCONTINUITY'), isTrue);
    });

    test('5. 高频 #EXT-X-DISCONTINUITY 同域切片拼接流不误删正片分片', () {
      final lines = <String>[
        '#EXTM3U',
        '#EXT-X-VERSION:6',
        _buildMainSegments('https://edge.movie.com/hls', 10, dur: 6),
      ];
      for (var blk = 0; blk < 14; blk++) {
        lines.add('#EXT-X-DISCONTINUITY');
        for (var s = 0; s < 4; s++) {
          lines.add('#EXTINF:5.0,');
          lines.add('https://edge.movie.com/hls/b${blk}_s$s.ts');
        }
      }
      lines.add('#EXT-X-ENDLIST');

      final cleaned = M3u8CleanerService.instance.fixM3u8(
        'https://edge.movie.com/hls/index.m3u8',
        lines.join('\n'),
      );
      for (var blk = 0; blk < 14; blk++) {
        expect(cleaned.contains('b${blk}_s0.ts'), isTrue, reason: '高频断层正片块 $blk 不应被误判为中插广告');
      }
    });
  });

  group('PlayerEofAndProgressGuard 早产 EOF 与断点防重置验证', () {
    test('5. 中插广告引发早产 EOF 时拦截切集并输出递进跳段目标', () {
      expect(
        PlayerEofAndProgressGuard.shouldInterceptPrematureEof(
          isStream: true,
          position: const Duration(seconds: 620),
          duration: const Duration(seconds: 2400),
        ),
        isTrue,
      );
      expect(
        PlayerEofAndProgressGuard.shouldInterceptPrematureEof(
          isStream: true,
          position: const Duration(seconds: 2390),
          duration: const Duration(seconds: 2400),
        ),
        isFalse,
      );

      final guard = PlayerEofAndProgressGuard();
      final jump1 = guard.nextJumpTargetOnPrematureEof(
        position: const Duration(seconds: 620),
        duration: const Duration(seconds: 2400),
      );
      final jump2 = guard.nextJumpTargetOnPrematureEof(
        position: const Duration(seconds: 625),
        duration: const Duration(seconds: 2400),
      );
      final jump3 = guard.nextJumpTargetOnPrematureEof(
        position: const Duration(seconds: 635),
        duration: const Duration(seconds: 2400),
      );
      final jump4 = guard.nextJumpTargetOnPrematureEof(
        position: const Duration(seconds: 650),
        duration: const Duration(seconds: 2400),
      );

      expect(jump1, const Duration(seconds: 625));
      expect(jump2, const Duration(seconds: 635));
      expect(jump3, const Duration(seconds: 650));
      expect(jump4, isNull, reason: '超过最大重试次数后停止自动跳段');
    });

    test('6. 多轮故障恢复期间忽略零位抖动，始终保留最后有效播放锚点', () {
      final guard = PlayerEofAndProgressGuard();
      guard.recordPosition(
        const Duration(seconds: 742),
        isRecovering: false,
        isResolving: false,
        isResumePending: false,
      );
      // 模拟底层重试过程中瞬态上报 0 秒
      guard.recordPosition(
        Duration.zero,
        isRecovering: true,
        isResolving: false,
        isResumePending: false,
      );
      guard.recordPosition(
        const Duration(seconds: 1),
        isRecovering: false,
        isResolving: false,
        isResumePending: false,
      );

      final resume = guard.effectiveResumePosition(
        currentPosition: Duration.zero,
        pendingResumePosition: null,
      );
      expect(resume, const Duration(seconds: 742));
    });

    test('7. 广告/重载瞬态 2~4s 低位坐标不覆盖已推进进度锚点，短时长/未知时长 EOF 亦被拦截', () {
      final guard = PlayerEofAndProgressGuard();
      guard.recordPosition(
        const Duration(seconds: 742),
        isRecovering: false,
        isResolving: false,
        isResumePending: false,
      );
      guard.recordPosition(
        const Duration(seconds: 3),
        isRecovering: false,
        isResolving: false,
        isResumePending: false,
      );
      expect(guard.lastValidPosition, const Duration(seconds: 742));

      expect(
        PlayerEofAndProgressGuard.shouldInterceptPrematureEof(
          isStream: true,
          position: Duration.zero,
          duration: Duration.zero,
        ),
        isTrue,
      );
      expect(
        PlayerEofAndProgressGuard.shouldInterceptPrematureEof(
          isStream: true,
          position: const Duration(seconds: 12),
          duration: const Duration(seconds: 15),
          lastValidPosition: const Duration(seconds: 742),
        ),
        isTrue,
      );
    });
  });
}
