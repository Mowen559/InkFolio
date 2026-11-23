import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../lib/core/engine/sandbox/hiker_crypto_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HikerCryptoBridge: AES-GCM ENCRYPT_MODE and DECRYPT_MODE round-trip', () {
    final jsRuntime = getJavascriptRuntime();
    HikerCryptoBridge.registerChannels(jsRuntime);
    jsRuntime.evaluate(HikerCryptoBridge.getJsCryptoShim());

    final jsCode = '''
      (function() {
        var jx = globalThis.javax;
        var keyHex = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
        var ivHex = '00112233445566778899aabb';
        
        function hex2bytes(h) {
          var arr = [];
          for (var i = 0; i < h.length; i += 2) arr.push(parseInt(h.substr(i, 2), 16));
          return arr;
        }

        var keyBytes = hex2bytes(keyHex);
        var ivBytes = hex2bytes(ivHex);

        var keySpec = new jx.crypto.spec.SecretKeySpec(keyBytes, 'AES');
        var gcmSpec = new jx.crypto.spec.GCMParameterSpec(128, ivBytes);

        // 1. Encrypt mode
        var encCipher = jx.crypto.Cipher.getInstance('AES/GCM/NoPadding');
        encCipher.init(jx.crypto.Cipher.ENCRYPT_MODE, keySpec, gcmSpec);
        var pt = [123, 125]; // '{}'
        var ctWithTag = encCipher.doFinal(pt);

        // 2. Decrypt mode
        var decCipher = jx.crypto.Cipher.getInstance('AES/GCM/NoPadding');
        decCipher.init(jx.crypto.Cipher.DECRYPT_MODE, keySpec, gcmSpec);
        var plain = decCipher.doFinal(ctWithTag);

        return JSON.stringify({
          ctLen: ctWithTag.length,
          plainStr: String.fromCharCode.apply(null, plain)
        });
      })()
    ''';

    final res = jsRuntime.evaluate(jsCode);
    expect(res.isError, isFalse);
    final data = jsonDecode(res.stringResult);
    expect(data['ctLen'], equals(2 + 16)); // 2 bytes plaintext + 16 bytes auth tag
    expect(data['plainStr'], equals('{}'));
  });
}
