import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/service/headless_webview_eval_helper.dart';

void main() {
  test('buildCheckJsSource bridges _capturedUrls into performance.getEntriesByType', () {
    final js = HeadlessWebViewEvalHelper.buildCheckJsSource(
      'return performance.getEntriesByType("resource").map(e => e.name);',
      {'https://cdn.example.com/live/index.m3u8'},
    );
    expect(js, contains('https://cdn.example.com/live/index.m3u8'));
    expect(js, contains('performance.__dcPatched'));
    expect(js, contains("type !== 'resource'"));
  });

  test('resolveExtractedResult handles ready strings and empty results', () {
    expect(
      HeadlessWebViewEvalHelper.resolveExtractedResult('ok', isWebRule: false),
      equals(''),
    );
    expect(
      HeadlessWebViewEvalHelper.resolveExtractedResult('ok', isWebRule: true),
      equals('ok'),
    );
    expect(
      HeadlessWebViewEvalHelper.resolveExtractedResult(null, isWebRule: false),
      isNull,
    );
  });
}
