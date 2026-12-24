import 'dart:convert';
import 'package:deepcloud_mobile/core/import/unified_import_models.dart';
import 'package:deepcloud_mobile/core/import/unified_url_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UnifiedUrlProbe.classifyResponseBody', () {
    test('identifies plain TVBox JSON subscription', () {
      const body = '{"spider":"./a.jar","sites":[{"key":"k1","name":"测试站"}]}';
      final plan = UnifiedUrlProbe.classifyResponseBody(
        'https://example.com/sub',
        body,
      );
      expect(plan, isNotNull);
      expect(plan!.kind, UnifiedImportKind.tvboxConfig);
      expect(plan.confidence, ImportConfidence.high);
      expect(plan.summary, contains('1 个站点'));
    });

    test('identifies **Base64 encrypted TVBox subscription', () {
      const inner = '{"sites":[{"key":"a","name":"加密站"},{"key":"b","name":"备用"}]}';
      final b64 = base64.encode(utf8.encode(inner));
      final body = 'FAKEPNG**$b64';
      final plan = UnifiedUrlProbe.classifyResponseBody(
        'https://cdn.example.org/pic.png',
        body,
        rawBytes: utf8.encode(body),
      );
      expect(plan, isNotNull);
      expect(plan!.kind, UnifiedImportKind.tvboxConfig);
      expect(plan.summary, contains('2 个站点'));
      expect(plan.summary, contains('已自动解密识别'));
    });

    test('identifies image-tail steganographic **Base64 with non-UTF8 prefix bytes', () {
      const inner = '{"spider":"./s.jar","sites":[{"key":"x","name":"隐写"}]}';
      final b64 = base64.encode(utf8.encode(inner));
      final rawBytes = <int>[0x89, 0x50, 0x4E, 0x47, 0xFF, 0xFE, 0x2A, 0x2A, ...utf8.encode(b64)];
      final plan = UnifiedUrlProbe.classifyResponseBody(
        'https://img.example.net/cover.png',
        'binary-garbage',
        rawBytes: rawBytes,
      );
      expect(plan, isNotNull);
      expect(plan!.kind, UnifiedImportKind.tvboxConfig);
      expect(plan.summary, contains('已自动解密识别'));
    });

    test('identifies live IPTV M3U playlist', () {
      const body = '#EXTM3U\n#EXTINF:-1 group-title="央视",CCTV-1\nhttp://live.example.com/1.m3u8';
      final plan = UnifiedUrlProbe.classifyResponseBody(
        'https://iptv.example.com/list',
        body,
      );
      expect(plan, isNotNull);
      expect(plan!.kind, UnifiedImportKind.livePlaylist);
      expect(plan.confidence, ImportConfidence.high);
    });

    test('identifies LogVar / DDP danmaku API response', () {
      const body = '{"errorCode":0,"success":true,"animes":[{"animeId":1}]}';
      final plan = UnifiedUrlProbe.classifyResponseBody(
        'https://dm.example.com/api/v2/search/anime',
        body,
      );
      expect(plan, isNotNull);
      expect(plan!.kind, UnifiedImportKind.danmakuApi);
      expect(plan.confidence, ImportConfidence.high);
    });

    test('identifies DSL DeepApp JSON', () {
      const body = '{"kind":"DeepApp","app":{"name":"极简书架"}}';
      final plan = UnifiedUrlProbe.classifyResponseBody(
        'https://app.example.com/shelf',
        body,
      );
      expect(plan, isNotNull);
      expect(plan!.kind, UnifiedImportKind.dslApp);
      expect(plan.title, '极简书架');
    });

    test('returns null for unrecognized text body', () {
      final plan = UnifiedUrlProbe.classifyResponseBody(
        'https://example.com/hello',
        '<html><body>hello world</body></html>',
      );
      expect(plan, isNull);
    });
  });
}
