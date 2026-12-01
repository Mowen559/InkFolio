import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/service/headless_webview_fetcher.dart';
import 'package:deepcloud_mobile/core/router/action/action_rule_nav_helper.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_config.dart';

void main() {
  test('ContentBlocker helpers do not crash on Windows/desktop when blocking rules or static assets are enabled', () {
    final sniffBlockers = HeadlessWebViewFetcher.buildContentBlockers({
      'blockStaticAssets': true,
      'blockAdTrackers': true,
      'blockRules': ['doubleclick.net'],
    });
    expect(sniffBlockers, isEmpty);

    final cfg = EmbeddedWebviewConfig.fromRaw(
      rawUrl: 'https://example.com',
      extra: {
        'blockStaticAssets': true,
        'blockRules': ['ads.example.com'],
      },
    );
    expect(cfg.buildContentBlockers(), isEmpty);
  });

  test('ActionRuleNavHelper skips headless sniffing for extensionless direct video CDNs like douyinvod', () {
    expect(
      ActionRuleNavHelper.needsHeadlessSniffing(
        'https://v3-colds.douyinvod.com/e3b9e10ae3433d20a969c0125d3f4bd3/6b0811be/video/tos/cn/tos-cn-v-ecaa22/oIDPP4jTEQC8mi8B8Ixo0AziORaqIyEyqgvZt/#isVideo=true#',
      ),
      isFalse,
    );
    expect(
      ActionRuleNavHelper.needsHeadlessSniffing(
        'https://v9-show.douyinvod.com/7ad3d08a567acf124ca92210f7cfe103/6b0815d1/video/tos/cn/tos-cn-v-ecaa22/o88fVBEmIZDGAVFiEK6tC4TjEEFiDReEFZEdfi/#isVideo=true#',
      ),
      isFalse,
    );
    expect(
      ActionRuleNavHelper.needsHeadlessSniffing('https://example.com/player/123'),
      isTrue,
    );
  });

  test('HeadlessWebViewFetcher aligns data URI decoding, timeout (30s), and checkTime (100ms) with Electron', () {
    expect(HeadlessWebViewFetcher.ruleWebViewTimeout({}), const Duration(milliseconds: 30000));
    expect(HeadlessWebViewFetcher.ruleWebViewCheckInterval({}), const Duration(milliseconds: 100));

    final encoded = Uri.encodeComponent('<!DOCTYPE html><html><body>WVWAIT<script>var a={中文:1};</script></body></html>');
    expect(
      HeadlessWebViewFetcher.tryDecodeDataHtml('data:text/html;charset=utf-8,$encoded#r123456'),
      '<!DOCTYPE html><html><body>WVWAIT<script>var a={中文:1};</script></body></html>',
    );
    expect(
      HeadlessWebViewFetcher.tryDecodeDataHtml('data:text/html,<html><body>{unencoded space}</body></html>#r1'),
      '<html><body>{unencoded space}</body></html>',
    );
    expect(
      HeadlessWebViewFetcher.tryDecodeDataHtml('data:text/html;charset=utf-8;base64,PGh0bWw+V1ZXQUlUPC9odG1sPg=='),
      '<html>WVWAIT</html>',
    );
  });

  test('Shared hiker-core-shim.bundle.js provides Java Integer hex/byteValue and ByteArrayOutputStream shims', () {
    final bundle = File('assets/shims/hiker-core-shim.bundle.js').readAsStringSync();
    expect(bundle, contains('toHexString'));
    expect(bundle, contains('byteValue'));
    expect(bundle, contains('ByteArrayOutputStream'));
  });
}
