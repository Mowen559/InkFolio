import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:deepcloud_mobile/core/engine/sandbox/crypto/hiker_crypto_algorithms.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/crypto/hiker_crypto_channels.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_shim_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/sandbox_runtime_shims.dart';

List<int> _encodeDerLen(int len) {
  if (len < 128) return [len];
  final bytes = <int>[];
  var v = len;
  while (v > 0) {
    bytes.insert(0, v & 0xff);
    v >>= 8;
  }
  return [0x80 | bytes.length, ...bytes];
}

List<int> _derInt(BigInt n) {
  var hex = n.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  final raw = <int>[for (int i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
  if (raw.first >= 0x80) raw.insert(0, 0);
  return [0x02, ..._encodeDerLen(raw.length), ...raw];
}

List<int> _derSeq(List<int> body) => [0x30, ..._encodeDerLen(body.length), ...body];

({String pubB64, String privB64}) _generateTestRsaKeypairBase64() {
  final keyGen = pc.RSAKeyGenerator()
    ..init(
      pc.ParametersWithRandom(
        pc.RSAKeyGeneratorParameters(BigInt.from(65537), 1024, 12),
        pc.FortunaRandom()..seed(pc.KeyParameter(Uint8List.fromList(List.generate(32, (i) => i + 1)))),
      ),
    );
  final pair = keyGen.generateKeyPair();
  final pub = pair.publicKey as pc.RSAPublicKey;
  final priv = pair.privateKey as pc.RSAPrivateKey;

  final rsaPubSeq = _derSeq([..._derInt(pub.modulus!), ..._derInt(pub.exponent!)]);
  final bitString = [0x03, ..._encodeDerLen(rsaPubSeq.length + 1), 0x00, ...rsaPubSeq];
  const rsaAlgId = [0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00];
  final spki = _derSeq([...rsaAlgId, ...bitString]);

  final rsaPrivSeq = _derSeq([
    ..._derInt(BigInt.zero),
    ..._derInt(priv.modulus!),
    ..._derInt(priv.publicExponent!),
    ..._derInt(priv.privateExponent!),
    ..._derInt(priv.p!),
    ..._derInt(priv.q!),
    ..._derInt(priv.privateExponent! % (priv.p! - BigInt.one)),
    ..._derInt(priv.privateExponent! % (priv.q! - BigInt.one)),
    ..._derInt(priv.q!.modInverse(priv.p!)),
  ]);
  final pkcs8 = _derSeq([
    ..._derInt(BigInt.zero),
    ...rsaAlgId,
    0x04,
    ..._encodeDerLen(rsaPrivSeq.length),
    ...rsaPrivSeq,
  ]);
  return (pubB64: base64Encode(spki), privB64: base64Encode(pkcs8));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('QuickJS java.net.URL.openConnection 与 X509EncodedKeySpec / RSA Cipher 全链路可用', () async {
    final rt = getJavascriptRuntime(xhr: false);
    addTearDown(() => rt.dispose());
    rt.evaluate('var global = globalThis; var window = globalThis;');
    rt.onMessage('__native_log', (_) => '');
    rt.onMessage('__native_toast', (_) => '');
    rt.onMessage('__native_showLoading', (_) => '');
    rt.onMessage('__native_hideLoading', (_) => '');
    HikerCryptoChannels.register(rt);

    Map<String, dynamic>? capturedFetch;
    rt.onMessage('__native_fetch_sync', (dynamic args) {
      capturedFetch = args is Map ? Map<String, dynamic>.from(args) : jsonDecode(args.toString());
      // hex for "ok-proto"
      return jsonEncode({
        'statusCode': 200,
        'headers': {'Content-Type': 'application/x-protobuf'},
        'body': '6f6b2d70726f746f',
      });
    });

    rt.evaluate('(function(global){\n${SandboxRuntimeShims.build()}\n})(globalThis);');
    String resolveAsset(String rel) {
      for (final p in [rel, '../deepcloud-client/$rel']) {
        final f = File(p);
        if (f.existsSync()) return f.readAsStringSync();
      }
      throw StateError('Missing asset: $rel');
    }

    await HikerShimBridge.injectUniversalShims(
      rt,
      assets: (
        crypto: resolveAsset('assets/shims/crypto-js.js'),
        shims: resolveAsset('assets/shims/hiker-core-shim.bundle.js'),
        template: '',
      ),
    );

    final keys = _generateTestRsaKeypairBase64();
    final pubB64 = keys.pubB64;
    final res = rt.evaluate('''
      (function() {
        var pubBytes = java.util.Base64.getDecoder().decode('$pubB64');
        var kf = java.security.KeyFactory.getInstance('RSA');
        var key = kf.generatePublic(new java.security.spec.X509EncodedKeySpec(pubBytes));
        var c = javax.crypto.Cipher.getInstance('RSA/ECB/PKCS1Padding');
        c.init(javax.crypto.Cipher.ENCRYPT_MODE, key);
        var enc = c.doFinal(new java.lang.String('hetun-sign').getBytes('UTF-8'));

        var conn = new java.net.URL('https://api.example.com/v5/find/app/zone').openConnection();
        conn.setRequestMethod('POST');
        conn.setRequestProperty('Content-Type', 'application/x-protobuf');
        conn.setDoOutput(true);
        var os = conn.getOutputStream();
        os.write([1, 2, 3, 255]);
        os.flush();
        os.close();

        var code = conn.getResponseCode();
        var is = conn.getInputStream();
        var out = new java.io.ByteArrayOutputStream();
        var buf = java.lang.reflect.Array.newInstance(java.lang.Byte.TYPE, 64);
        var n;
        while ((n = is.read(buf)) !== -1) out.write(buf, 0, n);
        is.close();

        function jbytes(arr) {
          var jb = java.lang.reflect.Array.newInstance(java.lang.Byte.TYPE, arr.length);
          for (var i = 0; i < arr.length; i++) { var b = arr[i] & 0xff; jb[i] = b >= 128 ? b - 256 : b; }
          return jb;
        }
        function pbytes(jb) {
          var n2 = jb.length, o = new Array(n2);
          for (var i = 0; i < n2; i++) { var b = jb[i]; o[i] = b < 0 ? b + 256 : b; }
          return o;
        }
        function s2b(s) { return pbytes(new java.lang.String(String(s)).getBytes('UTF-8')); }
        function hex(arr) {
          var h = '0123456789abcdef', s = '';
          for (var i = 0; i < arr.length; i++) { var b = arr[i] & 0xff; s += h.charAt(b >> 4) + h.charAt(b & 15); }
          return s;
        }
        var kb = jbytes(s2b('ed5fdsgucxumegqa'));
        var cbc = javax.crypto.Cipher.getInstance('AES/CBC/PKCS5Padding');
        cbc.init(javax.crypto.Cipher.ENCRYPT_MODE, new javax.crypto.spec.SecretKeySpec(kb, 'AES'), new javax.crypto.spec.IvParameterSpec(kb));
        var cbcHex = hex(pbytes(cbc.doFinal(jbytes(s2b('hello-hetun')))));

        var ecb = javax.crypto.Cipher.getInstance('AES/ECB/PKCS5Padding');
        ecb.init(javax.crypto.Cipher.ENCRYPT_MODE, new javax.crypto.spec.SecretKeySpec(jbytes(s2b('OC1A06E197EF10CF3F6058CA7A803B5E')), 'AES'));
        var ecbRaw = ecb.doFinal(jbytes(s2b('1234567890abc')));
        var ecbB64 = String(java.util.Base64.getEncoder().encodeToString(jbytes(pbytes(ecbRaw))));
        // 核心 bundle 的 android.util.Base64 对 Int8Array/加密输出会退化成 String(bytes) 再 Base64；
        // 4K河豚/4K影视的 _htAesEcbEncText 走的正是 android.util.Base64.encodeToString。
        var ecbB64Android = String(android.util.Base64.encodeToString(ecbRaw, 2));

        // ECB 解密回归：CryptoJS 缺 mode:ECB 时会走 CBC 无 IV，xorBlock 抛 undefined[0]。
        var ecbDec = javax.crypto.Cipher.getInstance('AES/ECB/PKCS5Padding');
        ecbDec.init(javax.crypto.Cipher.DECRYPT_MODE, new javax.crypto.spec.SecretKeySpec(jbytes(s2b('OC1A06E197EF10CF3F6058CA7A803B5E')), 'AES'));
        var ecbCipherBytes = pbytes(android.util.Base64.decode('O7JSnbzXRe6WDVP6tmrnFw==', 0));
        var ecbPlain = String(new java.lang.String(jbytes(pbytes(ecbDec.doFinal(jbytes(ecbCipherBytes)))), 'UTF-8'));

        var rsaB64 = String(java.util.Base64.getEncoder().encodeToString(jbytes(pbytes(enc))));

        return JSON.stringify({
          encLen: enc.length,
          rsaB64: rsaB64,
          code: code,
          text: String(new java.lang.String(out.toByteArray(), 'UTF-8')),
          cbcHex: cbcHex,
          ecbB64: ecbB64,
          ecbB64Android: ecbB64Android,
          ecbPlain: ecbPlain
        });
      })();
    ''');

    expect(res.isError, isFalse, reason: res.stringResult);
    final decoded = jsonDecode(res.stringResult) as Map<String, dynamic>;
    expect(decoded['encLen'], greaterThan(0));
    expect(HikerCryptoAlgorithms.hikerRsaDecrypt(decoded['rsaB64'] as String, keys.privB64), 'hetun-sign');
    expect(decoded['code'], 200);
    expect(decoded['text'], 'ok-proto');
    expect(decoded['cbcHex'], '070f13b19482fa0e377d0978a72a234d');
    expect(decoded['ecbB64'], 'O7JSnbzXRe6WDVP6tmrnFw==');
    expect(decoded['ecbB64Android'], 'O7JSnbzXRe6WDVP6tmrnFw==');
    expect(decoded['ecbPlain'], '1234567890abc');
    expect(capturedFetch?['method'], 'POST');
    expect(capturedFetch?['bodyBase64'], base64Encode([1, 2, 3, 255]));
  });
}
