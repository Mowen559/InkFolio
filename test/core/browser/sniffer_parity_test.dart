import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/browser/service/extensionless_media_prober.dart';
import 'package:deepcloud_mobile/core/browser/service/x5_rule_uri_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ExtensionlessMediaProber 无后缀媒体流探测', () {
    test('filterCandidates 排除静态资源、广告、页面自身并优先排列弱媒体特征', () {
      final result = ExtensionlessMediaProber.filterCandidates(
        const [
          'https://example.com/play.html',
          'https://example.com/static/app.js',
          'https://example.com/img/cover.png',
          'https://doubleclick.net/ad/track',
          'https://cdn.example.com/already.m3u8',
          'https://cdn.example.com/other/endpoint?x=1',
          'https://cdn.example.com/api/stream?token=abc',
        ],
        pageUrl: 'https://example.com/play.html',
      );
      expect(result, [
        'https://cdn.example.com/api/stream?token=abc',
        'https://cdn.example.com/other/endpoint?x=1',
      ]);
    });

    test('isMediaResponse 精确识别 MIME 与魔数并拦截非媒体响应', () {
      expect(
        ExtensionlessMediaProber.isMediaResponse(
          contentType: 'application/vnd.apple.mpegurl; charset=utf-8',
        ),
        isTrue,
      );
      expect(
        ExtensionlessMediaProber.isMediaResponse(contentType: 'video/mp4'),
        isTrue,
      );
      expect(
        ExtensionlessMediaProber.isMediaResponse(
          contentType: 'text/html; charset=utf-8',
          headBytes: utf8.encode('#EXTM3U'),
        ),
        isFalse,
      );
      expect(
        ExtensionlessMediaProber.isMediaResponse(
          contentType: 'application/octet-stream',
          headBytes: utf8.encode('#EXTM3U\n#EXT-X-VERSION:3\n'),
        ),
        isTrue,
      );
      // MP4 ftyp header
      expect(
        ExtensionlessMediaProber.isMediaResponse(
          headBytes: [0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D],
        ),
        isTrue,
      );
      // FLV\x01
      expect(
        ExtensionlessMediaProber.isMediaResponse(headBytes: [0x46, 0x4C, 0x56, 0x01]),
        isTrue,
      );
      // WebM / MKV EBML
      expect(
        ExtensionlessMediaProber.isMediaResponse(headBytes: [0x1A, 0x45, 0xDF, 0xA3]),
        isTrue,
      );
    });

    test('probeCandidates 在 HEAD 405 时自动回退 Range 探测并命中 #EXTM3U', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        if (req.uri.path == '/api/not-video') {
          req.response.headers.contentType = ContentType.html;
          req.response.write('<html><body>nope</body></html>');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/stream') {
          if (req.method == 'HEAD') {
            req.response.statusCode = HttpStatus.methodNotAllowed;
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('content-type', 'application/octet-stream');
          req.response.write('#EXTM3U\n#EXT-X-TARGETDURATION:6\n');
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final base = 'http://${server.address.address}:${server.port}';
      final found = await ExtensionlessMediaProber.probeCandidates(
        candidates: [
          '$base/api/not-video',
          '$base/api/stream?token=xyz',
        ],
        headers: const {'User-Agent': 'UnitTestAgent'},
      );
      expect(found, '$base/api/stream?token=xyz');
    });
  });

  group('X5RuleUriParser x5Rule://url@innerJs 解析', () {
    test('区分请求头块内的 @ 与末尾 @js: 脚本', () {
      const raw =
          "x5Rule://https://example.com/play;{User-Agent@Demo&&Referer@https://example.com/}@js:fba.finishParse('https://cdn.example.com/live.m3u8')";
      final parsed = X5RuleUriParser.parse(raw);
      expect(parsed.url, 'https://example.com/play');
      expect(parsed.headers['User-Agent'], 'Demo');
      expect(parsed.headers['Referer'], 'https://example.com/');
      expect(parsed.innerJs, "fba.finishParse('https://cdn.example.com/live.m3u8')");
    });

    test('保留 Cookie 中的分号且不误切含 /@user 的路径', () {
      const withCookie =
          'x5Rule://https://example.com/@creator/video;{User-Agent@Demo&&Cookie@a=1; b=2}';
      final parsed = X5RuleUriParser.parse(withCookie);
      expect(parsed.url, 'https://example.com/@creator/video');
      expect(parsed.headers['Cookie'], 'a=1; b=2');
      expect(parsed.innerJs, isEmpty);
    });

    test('buildFinishParseBridgeJs 注入 fy_bridge_app 与 fba 垫片', () {
      final js = X5RuleUriParser.buildFinishParseBridgeJs("document.querySelector('#start')?.click();");
      expect(js, contains('window.fy_bridge_app.finishParse'));
      expect(js, contains('window.fba.finishParse'));
      expect(js, contains('window.__dcParsedMediaUrl'));
      expect(js, contains("document.querySelector('#start')?.click();"));
    });
  });
}
