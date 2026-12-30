import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/service/headless_webview_http_fallback.dart';
import 'package:deepcloud_mobile/core/engine/bridge/shield_webview_fallback.dart';
import 'package:deepcloud_mobile/core/engine/html_parser.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_micro_kernel_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/cookie_fetch_shim.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_io_file_shim_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_net_nio_shim_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/java_zip_and_nio_shim_script.dart';

void main() {
  test('HeadlessWebviewHttpFallback rejects loopback and private SSRF targets', () async {
    expect(HeadlessWebviewHttpFallback.isDisallowedPrivateOrLoopbackHost('localhost'), isTrue);
    expect(HeadlessWebviewHttpFallback.isDisallowedPrivateOrLoopbackHost('127.0.0.1'), isTrue);
    expect(HeadlessWebviewHttpFallback.isDisallowedPrivateOrLoopbackHost('10.0.0.5'), isTrue);
    expect(HeadlessWebviewHttpFallback.isDisallowedPrivateOrLoopbackHost('172.16.1.1'), isTrue);
    expect(HeadlessWebviewHttpFallback.isDisallowedPrivateOrLoopbackHost('192.168.1.10'), isTrue);
    expect(HeadlessWebviewHttpFallback.isDisallowedPrivateOrLoopbackHost('169.254.169.254'), isTrue);
    expect(HeadlessWebviewHttpFallback.isDisallowedPrivateOrLoopbackHost('::1'), isTrue);
    expect(HeadlessWebviewHttpFallback.isDisallowedPrivateOrLoopbackHost('cdn.example.com'), isFalse);

    final res = await HeadlessWebviewHttpFallback.fetch(
      'http://127.0.0.1:8080/secret',
      const {},
      fallbackUa: 'TestUA',
    );
    expect(res, isNull);
  });

  test('ShieldWebViewFallback catches HTTP 200 interactive Turnstile while ignoring bare script snippet', () {
    final normal200 = jsonEncode({
      'statusCode': 200,
      'body': '<html><body><script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script><h1>OK</h1></body></html>',
    });
    expect(ShieldWebViewFallback.isShieldOrStealthErrorPage(normal200), isFalse);

    final turnstile200 = jsonEncode({
      'statusCode': 200,
      'body': '<html><title>Just a moment...</title><body><div class="cf-turnstile"></div></body></html>',
    });
    expect(ShieldWebViewFallback.isShieldOrStealthErrorPage(turnstile200), isTrue);
  });

  test('HikerHtmlParser :has() supports compound selector, direct child >, and nested parens', () {
    const html = '''
      <div class="card">
        <span class="badge">NEW</span>
        <span class="title">Direct</span>
      </div>
      <div class="card">
        <div class="wrap"><span class="badge">DEEP</span></div>
        <span class="title">Nested</span>
      </div>
      <div class="card">
        <span class="ad">AD</span>
        <span class="title">NoBadge</span>
      </div>
    ''';
    final directTitles = HikerHtmlParser.pdfa(html, '.card:has(> .badge) > .title');
    expect(directTitles.length, 1);
    expect(HikerHtmlParser.pdfh(directTitles.first, 'span&&Text'), 'Direct');

    final nested = HikerHtmlParser.pdfa(html, '.card:has(:not(.ad)) > .title');
    expect(nested.length, greaterThanOrEqualTo(2));
  });

  test('getResCode preserves ;post options and bounds __lazyResCache to 32 entries', () {
    final js = getJavascriptRuntime(xhr: false);
    addTearDown(js.dispose);
    js.evaluate('var global = globalThis; var window = globalThis;');
    js.evaluate(HikerCookieFetchShim.build());

    final seen = <String>[];
    js.onMessage('__native_fetch_sync', (dynamic args) {
      final map = (args is String ? jsonDecode(args) : args) as Map;
      final hdrs = map['headers'] is Map ? map['headers'] as Map : const {};
      seen.add('${map['method']}|${map['url']}|${map['body'] ?? ''}|${hdrs['User-Agent'] ?? ''}');
      return 'ok:${seen.length}';
    });

    js.evaluate('''
      global.MY_URL = 'https://example.com/search;post;UTF-8;{User-Agent@TestUA&&body=q=1}#fypage#';
      global.getResCode();
      for (var i = 0; i < 40; i++) {
        global.MY_URL = 'https://example.com/p/' + i;
        global.getResCode();
      }
    ''');
    final keysLen = int.parse(js.evaluate('global.__lazyResCacheKeys.length').stringResult);
    expect(seen.first, 'POST|https://example.com/search|q=1|TestUA');
    expect(keysLen, lessThanOrEqualTo(32));
  });

  test('JavaString decodes raw ArrayBuffer and GZIPOutputStream clears _parts after finish', () {
    final js = getJavascriptRuntime(xhr: false);
    addTearDown(js.dispose);
    js.evaluate(HikerMicroKernelScript.build());
    js.evaluate(HikerJavaIoFileShimScript.build());
    js.evaluate(JavaNetNioShimScript.build());
    js.evaluate(HikerJavaZipAndNioShimScript.build());

    final strRes = js.evaluate('''
      (function() {
        var bytes = new Uint8Array([0xE4, 0xB8, 0xAD, 0xE6, 0x96, 0x87]);
        return new java.lang.String(bytes.buffer, 'UTF-8').toString();
      })()
    ''');
    expect(strRes.stringResult, '中文');

    js.onMessage('__native_zlibDeflate', (_) => '');
    final partsLeft = js.evaluate('''
      (function() {
        var out = new java.util.zip.GZIPOutputStream({ write: function() {} });
        out.write([1, 2, 3]);
        out.finish();
        return out._parts.length;
      })()
    ''');
    expect(partsLeft.stringResult, '0');
  });
}
