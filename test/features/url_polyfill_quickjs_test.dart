import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_shim_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/sandbox_runtime_shims.dart';

String _resolveAsset(String rel) {
  for (final p in [rel, '../deepcloud-client/$rel']) {
    final f = File(p);
    if (f.existsSync()) return f.readAsStringSync();
  }
  throw StateError('Missing test asset: $rel');
}

void main() {
  group('QuickJS standard URL & URLSearchParams shim contract', () {
    late JavascriptRuntime jsRuntime;

    setUp(() async {
      jsRuntime = getJavascriptRuntime(xhr: false);
      jsRuntime.evaluate('var global = globalThis; var window = globalThis;');
      jsRuntime.onMessage('__native_log', (_) => '');
      jsRuntime.onMessage('__native_toast', (_) => '');
      jsRuntime.onMessage('__native_showLoading', (_) => '');
      jsRuntime.onMessage('__native_hideLoading', (_) => '');

      final runtimeShimRet = jsRuntime.evaluate('(function(global){\n${SandboxRuntimeShims.build()}\n})(globalThis);');
      expect(runtimeShimRet.isError, isFalse, reason: runtimeShimRet.stringResult);

      final shimsBundle = _resolveAsset('assets/shims/hiker-core-shim.bundle.js');
      await HikerShimBridge.injectUniversalShims(
        jsRuntime,
        assets: (crypto: '', shims: shimsBundle, template: '', cryptoJava: ''),
      );
    });

    tearDown(() {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });

    test('evaluates new URL(rel, base) and URLSearchParams without ReferenceError', () {
      final res = jsRuntime.evaluate('''
        (function() {
          var u = new URL('/v2/list?a=1', 'https://api.example.test:8443/sub/');
          u.searchParams.set('b', '2');
          var canFail = URL.canParse('/rel-only');
          var threw = false;
          try { new URL('/rel-only'); } catch (e) { threw = (e instanceof TypeError); }
          return JSON.stringify({
            href: u.href,
            origin: u.origin,
            host: u.host,
            a: u.searchParams.get('a'),
            canFail: canFail,
            threw: threw
          });
        })()
      ''');
      expect(res.isError, isFalse, reason: res.stringResult);
      final data = jsonDecode(res.stringResult) as Map<String, dynamic>;
      expect(data['href'], 'https://api.example.test:8443/v2/list?a=1&b=2');
      expect(data['origin'], 'https://api.example.test:8443');
      expect(data['host'], 'api.example.test:8443');
      expect(data['a'], '1');
      expect(data['canFail'], isFalse);
      expect(data['threw'], isTrue);
    });
  });
}
