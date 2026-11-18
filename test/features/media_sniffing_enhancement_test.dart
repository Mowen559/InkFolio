import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Media Sniffing Enhancement Mobile Tests', () {
    test('1. 能够从包含嵌套 URL 的参数中提取真实直链', () {
      String? extractNested(String raw) {
        String cur = raw.trim();
        for (int d = 0; d < 3; d++) {
          final m = RegExp(r'[?&](?:url|play|playurl|video|media|file|src|target)=((?:https?%3A%2F%2F|https?:\/\/)[^&]+)', caseSensitive: false).firstMatch(cur);
          if (m == null || m.group(1) == null) break;
          try {
            final dec = Uri.decodeComponent(m.group(1)!).trim();
            if (RegExp(r'\.(?:m3u8|mp4|flv|ts|mov|mkv|webm)(?:[?#;@]|$)', caseSensitive: false).hasMatch(dec) ||
                dec.contains('/m3u8/') || dec.contains('getm3u8')) {
              cur = dec;
              continue;
            }
          } catch (_) {}
          break;
        }
        return cur != raw ? cur : null;
      }

      final wrapper = 'https://jx.player.com/?target=${Uri.encodeComponent('https://video.host.net/hls/manifest.m3u8')}';
      expect(extractNested(wrapper), 'https://video.host.net/hls/manifest.m3u8');
    });

    test('2. 测速探针与假流过滤逻辑验证', () {
      final probeReg = RegExp(r'(?:speed_?test|probe|stat_|beacon|ping|test_speed|check_stream|blank\.mp4)', caseSensitive: false);
      expect(probeReg.hasMatch('https://source.com/probe.mp4'), isTrue);
      expect(probeReg.hasMatch('https://source.com/beacon?v=1'), isTrue);
      expect(probeReg.hasMatch('https://source.com/movie_ep01.mp4'), isFalse);
      expect(probeReg.hasMatch('https://source.com/live/index.m3u8'), isFalse);
    });

    test('3. 非标准协议拦截门禁判断', () {
      bool isAllowedScheme(String scheme) {
        final s = scheme.toLowerCase();
        return s == 'http' || s == 'https' || s == 'about' || s == 'data';
      }

      expect(isAllowedScheme('http'), isTrue);
      expect(isAllowedScheme('https'), isTrue);
      expect(isAllowedScheme('intent'), isFalse);
      expect(isAllowedScheme('market'), isFalse);
      expect(isAllowedScheme('weixin'), isFalse);
      expect(isAllowedScheme('alipay'), isFalse);
    });

    test('4. 静态资源过滤正则验证', () {
      final staticFilter = RegExp(r'.*\.(?:png|jpe?g|gif|webp|ico|svg|ttf|woff2?)(?:\?.*)?$', caseSensitive: false);
      expect(staticFilter.hasMatch('https://domain.com/banner.png'), isTrue);
      expect(staticFilter.hasMatch('https://domain.com/icon.svg?v=2'), isTrue);
      expect(staticFilter.hasMatch('https://domain.com/font.woff2'), isTrue);
      expect(staticFilter.hasMatch('https://domain.com/stream.m3u8'), isFalse);
      expect(staticFilter.hasMatch('https://domain.com/video.mp4'), isFalse);
    });
  });
}
