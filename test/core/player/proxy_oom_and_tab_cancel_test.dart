import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_redirect_helper.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_cache.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_extractor.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUp(MultiLineTabCache.clearForTesting);

  group('代理防 OOM、畸形 M3U8 容错与后台探测早退测试', () {
    test('readBoundedStream 超限立即拒绝防止 OOM 崩盘', () async {
      final small = Stream<List<int>>.fromIterable([
        [1, 2, 3],
        [4, 5],
      ]);
      final okBytes = await LocalMediaProxyRedirectHelper.readBoundedStream(small, maxBytes: 10);
      expect(okBytes, Uint8List.fromList([1, 2, 3, 4, 5]));

      final oversized = Stream<List<int>>.fromIterable([
        List<int>.filled(6, 0x41),
        List<int>.filled(6, 0x42),
      ]);
      expect(
        () => LocalMediaProxyRedirectHelper.readBoundedStream(oversized, maxBytes: 10),
        throwsStateError,
      );
    });

    test('LocalMediaProxyService 容忍非 UTF-8 字节与单行畸形分片 URI 而不报 500', () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await upstream.close(force: true);
        await LocalMediaProxyService.instance.stop();
      });
      upstream.listen((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        // 写入含非法 UTF-8 (0xFF)、含畸形方括号 URI 行与合法分片
        req.response.add([
          ...utf8.encode('#EXTM3U\n# 注释'),
          0xFF,
          ...utf8.encode('\n#EXTINF:5.0,\nhttp://[invalid host/bad.ts\n#EXTINF:5.0,\nseg0.ts\n#EXT-X-ENDLIST\n'),
        ]);
        await req.response.close();
      });

      final port = await LocalMediaProxyService.instance.start();
      final client = HttpClient();
      addTearDown(client.close);
      final target = Uri.encodeComponent('http://127.0.0.1:${upstream.port}/broken.m3u8');
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/proxy?url=$target'));
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();

      expect(res.statusCode, HttpStatus.ok);
      expect(body, contains('seg0.ts'));
      expect(body, isNot(contains('[invalid host')));
    });

    test('MultiLineTabExtractor 在 isCancelled 为 true 时立即终止后台探测', () async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setRuleAggregationOverride('DemoCancelProbe', true);
      addTearDown(() => AppSettings.instance.setRuleAggregationOverride('DemoCancelProbe', null));

      var probeCalled = false;
      final rule = HikerRule(id: 'demo_cancel', title: 'DemoCancelProbe', url: 'https://demo.invalid');
      final items = [
        RuleItem(title: '•线1', colType: ArticleColType.scrollButton, url: "hiker://empty@lazyRule=.js:putVar('t','0')"),
        RuleItem(title: '线2', colType: ArticleColType.scrollButton, url: "hiker://empty@lazyRule=.js:putVar('t','1')"),
        RuleItem(title: '第1集', colType: ArticleColType.text4, url: 'https://demo.invalid/1.m3u8'),
      ];

      final res = await MultiLineTabExtractor.extractIfNeeded(
        rule: rule,
        targetUrl: 'https://demo.invalid/detail/cancel',
        items: items,
        isCancelled: () => true,
        sandboxProbeOverride: ({
          required HikerRule rule,
          required String targetUrl,
          required List<RuleItem> items,
          required List<RuleItem> tabButtons,
          String? detailCode,
          Map<String, dynamic>? pageParams,
          String? preloadedHtml,
        }) async {
          probeCalled = true;
          return null;
        },
      );

      expect(res, isNull);
      expect(probeCalled, isFalse);
    });
  });
}
