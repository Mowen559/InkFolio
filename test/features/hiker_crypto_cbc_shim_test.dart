import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';

import 'package:deepcloud_mobile/core/engine/sandbox/hiker_crypto_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Cipher 垫片：AES/CBC/PKCS5Padding 与 crypto-java.js 真封面用例一致', () {
    final jsRuntime = getJavascriptRuntime();
    HikerCryptoBridge.registerChannels(jsRuntime);
    jsRuntime.evaluate(HikerCryptoBridge.getJsCryptoShim());

    const jsCode = '''
      (function() {
        var jx = globalThis.javax;
        function hex2bytes(h) { var a = []; for (var i = 0; i < h.length; i += 2) a.push(parseInt(h.substr(i, 2), 16)); return a; }
        function bytes2hex(a) { var s = ''; for (var i = 0; i < a.length; i++) s += ('0' + ((a[i] & 0xff)).toString(16)).slice(-2); return s; }
        function bytes2str(a) { var s = ''; for (var i = 0; i < a.length; i++) s += String.fromCharCode(a[i] & 0xff); return s; }
        var key = new jx.crypto.spec.SecretKeySpec(hex2bytes('f5d965df75336270'), 'AES');
        var iv = new jx.crypto.spec.IvParameterSpec(hex2bytes('97b60394abc2fbe1'));
        var d = jx.crypto.Cipher.getInstance('AES/CBC/PKCS5Padding');
        d.init(jx.crypto.Cipher.DECRYPT_MODE, key, iv);
        var pt = d.doFinal(hex2bytes('60e36fcba39e60e7b11dcb48cfc0ce4d'));
        var e = jx.crypto.Cipher.getInstance('AES/CBC/PKCS5Padding');
        e.init(jx.crypto.Cipher.ENCRYPT_MODE, key, iv);
        var ptArr = [];
        var s = 'JPEGOK-2468';
        for (var i = 0; i < s.length; i++) ptArr.push(s.charCodeAt(i));
        var enc = e.doFinal(ptArr);
        return JSON.stringify({ pt: bytes2str(pt), encHex: bytes2hex(enc), ptLen: pt.length, encLen: enc.length });
      })()
    ''';

    final res = jsRuntime.evaluate(jsCode);
    expect(res.isError, isFalse, reason: res.stringResult);
    final data = jsonDecode(res.stringResult) as Map<String, dynamic>;
    final expectedHex = base64Decode('YONvy6OeYOexHctIz8DOTQ==').map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(data['pt'], equals('JPEGOK-2468'));
    expect(data['ptLen'], equals(11));
    expect(data['encHex'], equals(expectedHex));
    expect(data['encLen'], equals(16));
  });
}
