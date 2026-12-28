import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/service/headless_webview_fetcher.dart';

void main() {
  group('fetchCodeByWebView 空页面识别', () {
    test('WebView 空壳 DOM 被识别为可回退', () {
      expect(
        HeadlessWebViewFetcher.isEffectivelyEmptyHtml(
            '<html><head></head><body></body></html>'),
        isTrue,
      );
      expect(HeadlessWebViewFetcher.isEffectivelyEmptyHtml(''), isTrue);
      expect(HeadlessWebViewFetcher.isEffectivelyEmptyHtml('  \n\t '), isTrue);
    });

    test('正常 HTML 不会被误判为空页面', () {
      expect(
        HeadlessWebViewFetcher.isEffectivelyEmptyHtml(
            '<html><body><div class="thumbnail">x</div></body></html>'),
        isFalse,
      );
      expect(
        HeadlessWebViewFetcher.isEffectivelyEmptyHtml(
            '<!doctype html><html><head><title>AVToday</title></head><body>ok</body></html>'),
        isFalse,
      );
    });
  });
}
