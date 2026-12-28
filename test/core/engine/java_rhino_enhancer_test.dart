import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_dsl_builder.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_env_dsl_script.dart';
import 'package:deepcloud_mobile/core/engine/shims/host_bridge_shim.dart';
import 'package:deepcloud_mobile/core/network/hiker_virtual_protocol_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('host_bridge_shim exposes __hostBridge.java.eval and global.javaEval', () {
    final shim = HikerHostBridgeShim.build();
    expect(shim, contains("op: 'rhino_eval'"));
    expect(shim, contains('global.javaEval = function(script, args)'));
  });

  test('QuickJS / PC shims expose crypto-java Data/Digest/AES/DES, param(), and parseLazyRule', () async {
    final cryptoQuickJs = await HikerVirtualProtocolResolver.resolveForFetch(
      'hiker://assets/crypto-java.js',
      forRhino: false,
    );
    expect(cryptoQuickJs, isNotNull);
    expect(cryptoQuickJs!, contains('Data.parseUTF8'));
    expect(cryptoQuickJs, contains('DESede'));
    expect(cryptoQuickJs, contains('javax.crypto.Cipher'));
    expect(cryptoQuickJs, contains('__attachCryptoJavaRhinoProxy'));

    final cryptoNative = await HikerVirtualProtocolResolver.resolveForFetch(
      'hiker://assets/crypto-java.js',
      forRhino: true,
    );
    expect(cryptoNative, isNotNull);
    expect(cryptoNative!, contains('javax.crypto.Cipher'));
    expect(cryptoNative, isNot(contains('__attachCryptoJavaRhinoProxy')));

    final dslJs = HikerDslBuilder.getJsDslShim();
    expect(dslJs, contains('param: function()'));
    expect(dslJs, contains('this.parameter || Array.prototype.slice.call(arguments, 1)'));

    final envJs = HikerEnvDslScript.build();
    expect(envJs, contains("var idx = raw.indexOf('@lazyRule=')"));
  });

  test('QuickJS Direct FFI digest/AES/base64 and transparent crypto-java Rhino proxy fallback work end-to-end', () async {
    final cryptoJsFile = File('assets/shims/crypto-js.js');
    final cryptoJsCode = cryptoJsFile.existsSync() ? cryptoJsFile.readAsStringSync() : '';
    final bundleFile = File('assets/shims/hiker-core-shim.bundle.js');
    final bundleCode = bundleFile.existsSync() ? bundleFile.readAsStringSync() : '';
    final rhinoCalls = <Map<String, dynamic>>[];
    final engine = HikerJsEngine(
      rule: HikerRule(id: 'ffi-rhino', title: 'ffi-rhino', url: 'hiker://empty', findRule: 'js:'),
      assets: (crypto: cryptoJsCode, shims: bundleCode, template: '', cryptoJava: ''),
      javaRpcHandler: (payload) {
        if (payload['op'] == 'capabilities') {
          return {
            'ok': true,
            'value': {
              'androidRuntime': true,
              'nativeJavaEnhancement': true,
              'rhinoEnhancement': true,
            },
          };
        }
        if (payload['op'] == 'rhino_eval') {
          rhinoCalls.add(Map<String, dynamic>.from(payload));
          final scr = '${payload['script']}';
          if (scr.contains('MessageDigest')) {
            return {'ok': true, 'value': '900150983cd24fb0d6963f7d28e17f72'};
          }
          // Simulate unsupported Cipher -> must fall back cleanly to local CryptoJS
          return {'ok': false, 'error': 'simulated-fallback'};
        }
        return {'ok': false, 'error': 'unexpected'};
      },
    );
    addTearDown(engine.close);

    await engine.initSandbox(currentUrl: 'hiker://empty', prefetchUrl: false);
    final cryptoScript = HikerVirtualProtocolResolver.resolveCryptoJavaSyncIfCachedOrDisk();
    expect(cryptoScript, isNotNull);
    final res = engine.jsRuntime.evaluate('''
      (function() {
        var mod = (typeof globalThis.CryptoUtil === 'object' && globalThis.CryptoUtil) ? globalThis.CryptoUtil : null;
        var hasFfi = typeof __native_ffi_digestHex === 'function' &&
                     typeof __native_ffi_aesEncode === 'function' &&
                     typeof __native_ffi_base64Encode === 'function';
        var ffiMd5 = md5('abc');
        var b64 = base64Encode('hello');
        var aesEnc = aesEncode('k1', 'hello');
        var aesDec = aesDecode('k1', aesEnc);
        var scriptHasHook = ${jsonEncode(cryptoScript!.contains('__attachCryptoJavaRhinoProxy'))};
        var fakeDollar = { exports: null };
        (function(\$) {
          $cryptoScript
        })(fakeDollar);
        var exported = fakeDollar.exports;
        var rhinoDigest = exported.Digest.digest(exported.Data.parseUTF8('abc'), 'MD5');
        var cipherFallback = exported.AES.encrypt('hello-world', exported.Data.parseUTF8('1234567890123456')).toBase64();
        return JSON.stringify({
          hasMod: !!mod,
          hasFfi: hasFfi,
          scriptHasHook: scriptHasHook,
          ffiMd5: ffiMd5,
          b64: b64,
          aesDec: aesDec,
          rhinoDigest: rhinoDigest,
          cipherFallbackOk: cipherFallback.length > 0
        });
      })();
    ''');
    expect(res.isError, false, reason: res.stringResult);
    final decoded = jsonDecode(res.stringResult) as Map<String, dynamic>;
    expect(decoded['hasFfi'], true);
    expect(decoded['scriptHasHook'], true);
    expect(decoded['ffiMd5'], '900150983cd24fb0d6963f7d28e17f72');
    expect(decoded['b64'], 'aGVsbG8=');
    expect(decoded['aesDec'], 'hello');
    expect(decoded['rhinoDigest'], '900150983cd24fb0d6963f7d28e17f72');
    expect(decoded['cipherFallbackOk'], true);
    expect(rhinoCalls.length, 2);
  });
}
