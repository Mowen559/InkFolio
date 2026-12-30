import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';

import 'package:deepcloud_mobile/core/engine/sandbox/hiker_crypto_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_micro_kernel_script.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AlgorithmParameters(EC) 垫片兼容 MINO ECDH 握手链路', () {
    final jsRuntime = getJavascriptRuntime();
    addTearDown(jsRuntime.dispose);
    jsRuntime.evaluate('var global = globalThis; var window = globalThis;');
    jsRuntime.evaluate(HikerMicroKernelScript.build());
    // QuickJS 原始 sendMessage 通道要求 JSON 字符串参数；对齐沙箱 safeSendMessage 包装
    jsRuntime.evaluate(r'''
      (function() {
        var raw = globalThis.sendMessage;
        globalThis.sendMessage = function(channel, payload) {
          var s = '';
          if (typeof payload === 'string') {
            var t = payload.trim();
            s = (t.length > 0 && ((t.charAt(0) === '{' && t.charAt(t.length - 1) === '}') ||
                (t.charAt(0) === '[' && t.charAt(t.length - 1) === ']') ||
                (t.charAt(0) === '"' && t.charAt(t.length - 1) === '"'))) ? payload : JSON.stringify(payload);
          } else {
            s = JSON.stringify(payload !== undefined ? payload : '');
          }
          return raw(channel, s);
        };
      })();
    ''');
    for (final path in [
      'assets/shims/crypto-js.js',
      '../deepcloud-client/assets/shims/crypto-js.js',
    ]) {
      final f = File(path);
      if (f.existsSync()) {
        jsRuntime.evaluate(f.readAsStringSync());
        break;
      }
    }
    HikerCryptoBridge.registerChannels(jsRuntime);
    jsRuntime.evaluate(HikerCryptoBridge.getJsCryptoShim());

    const jsCode = r'''
      (function() {
        var _stage = 'start';
        try {
        function norm32(a) {
          var out = new Int8Array(32);
          if (a.length >= 32) {
            for (var i = 0; i < 32; i++) out[i] = a[a.length - 32 + i];
          } else {
            for (var i = 0; i < a.length; i++) out[32 - a.length + i] = a[i];
          }
          return out;
        }
        _stage = 'kpg_get';
        var kpg = java.security.KeyPairGenerator.getInstance('EC');
        _stage = 'kpg_init';
        kpg.initialize(new java.security.spec.ECGenParameterSpec('secp256r1'));
        _stage = 'kpg_gen';
        var kp = kpg.generateKeyPair();
        _stage = 'ap';
        var ap = java.security.AlgorithmParameters.getInstance('EC');
        ap.init(new java.security.spec.ECGenParameterSpec('secp256r1'));
        var ecSpec = ap.getParameterSpec(java.security.spec.ECParameterSpec);
        _stage = 'coords';
        var w = kp.getPublic().getW();
        var x = norm32(w.getAffineX().toByteArray());
        var y = norm32(w.getAffineY().toByteArray());
        var BI = java.math.BigInteger;
        _stage = 'bigint';
        var pt = new java.security.spec.ECPoint(new BI(1, x), new BI(1, y));
        _stage = 'keyfactory';
        var pub = java.security.KeyFactory.getInstance('EC')
          .generatePublic(new java.security.spec.ECPublicKeySpec(pt, ecSpec));
        _stage = 'keyagreement';
        var ka = javax.crypto.KeyAgreement.getInstance('ECDH');
        ka.init(kp.getPrivate());
        ka.doPhase(pub, true);
        _stage = 'secret';
        var secret = ka.generateSecret();
        return JSON.stringify({
          ok: true,
          curve: ecSpec && ecSpec.curve,
          secretLen: secret.length,
          privLen: String(kp.getPrivate().privateKeyHex || '').length
        });
        } catch (e) {
          return JSON.stringify({ ok: false, stage: _stage, err: String(e && e.message || e) });
        }
      })()
    ''';

    final res = jsRuntime.evaluate(jsCode);
    expect(res.isError, isFalse, reason: res.stringResult);
    final data = jsonDecode(res.stringResult) as Map<String, dynamic>;
    expect(data['ok'], isTrue, reason: data.toString());
    expect(data['curve'], 'secp256r1');
    expect(data['secretLen'], 32);
    expect(data['privLen'], greaterThan(0));
  });
}
