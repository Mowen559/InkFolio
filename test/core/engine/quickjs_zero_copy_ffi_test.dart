import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

Uint8List _dartAesCtrRef(Uint8List key, Uint8List iv, Uint8List data) {
  final out = Uint8List.fromList(data);
  final cipher = CTRStreamCipher(AESEngine())
    ..init(false, ParametersWithIV(KeyParameter(key), iv));
  cipher.processBytes(out, 0, out.length, out, 0);
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('QuickJS native ArrayBuffer HTTP fetch + AES-CTR offload + FileOutputStream binary write match PointyCastle', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final rawKey = Uint8List.fromList(List<int>.generate(16, (i) => (i * 19 + 3) & 0xff));
    final rawIv = Uint8List.fromList(List<int>.generate(16, (i) => (i * 7 + 11) & 0xff));
    final plain = Uint8List.fromList(List<int>.generate(4096, (i) => (i * 29 + 5) & 0xff));
    final encrypted = _dartAesCtrRef(rawKey, rawIv, plain);

    server.listen((req) async {
      req.response
        ..statusCode = 200
        ..headers.set('x-binary-mode', 'zero-copy')
        ..add(encrypted);
      await req.response.close();
    });

    final tempDir = await Directory.systemTemp.createTemp('qjs_zero_copy_');
    final bundlePath = '${Directory.current.path}/assets/shims/hiker-core-shim.bundle.js';
    final bundleCode = File(bundlePath).readAsStringSync();
    final engine = HikerJsEngine(
      rule: HikerRule(id: 'test-qjs', title: 'test-qjs', url: 'https://example.com', findRule: 'js:'),
      ruleFilesDirectory: tempDir.path,
      assets: (crypto: '', shims: bundleCode, template: '', cryptoJava: ''),
      httpFetchRawHandler: (spec) {
        // Test synchronous pass-through via HikerHttpExecutor.executeFetchRaw isn't sync in-thread;
        // fallback via simulated loopback sync fetch happens below through dart:io or httpFetchSync.
        return null;
      },
      httpFetchSync: (spec) {
        // Synchronously read from encrypted fixture for unit test when testing direct FFI binding
        return jsonEncode({
          'statusCode': 200,
          'code': 200,
          'headers': {'x-binary-mode': 'zero-copy'},
          'body': base64Encode(encrypted),
          'bodyEncoding': 'base64',
          'url': spec['url']?.toString() ?? '',
        });
      },
    );

    try {
      await engine.initSandbox(currentUrl: 'https://example.com', prefetchUrl: false);
      final url = 'http://127.0.0.1:${server.port}/cipher.bin';
      final keyB64 = base64Encode(rawKey);
      final ivB64 = base64Encode(rawIv);

      final script = '''
        (function() {
          var hasRawFetch = typeof __native_fetch_raw === 'function';
          var hasBinWrite = typeof __native_writeBinaryFile === 'function';
          var hasCtrFfi = typeof __native_aesCtrInitKey === 'function' && typeof __native_aesCtrCrypt === 'function';

          // 1) HttpURLConnection through __native_fetch_raw -> ArrayBuffer -> UniversalBuffer
          var conn = new java.net.URL("$url").openConnection();
          var code = conn.getResponseCode();
          var hdr = conn.getHeaderField('x-binary-mode');
          var inp = conn.getInputStream();
          var baos = new java.io.ByteArrayOutputStream();
          var tmp = new Int8Array(1024);
          var n;
          while ((n = inp.read(tmp, 0, tmp.length)) !== -1) {
            baos.write(tmp, 0, n);
          }
          inp.close();
          var buf = baos.toByteArray();

          // 2) AES-128-CTR in-place over sliced sub-region (>= 256 bytes, off=33, unaligned len=1500 + streaming continuation)
          var keyBytes = android.util.Base64.decode("$keyB64", 0);
          var ivBytes = android.util.Base64.decode("$ivB64", 0);
          var skey = new javax.crypto.spec.SecretKeySpec(keyBytes, "AES");
          var cipher = javax.crypto.Cipher.getInstance("AES/CTR/NoPadding");
          cipher.init(2, skey, new javax.crypto.spec.IvParameterSpec(ivBytes));

          var work = new Int8Array(buf.length + 33);
          for (var i = 0; i < buf.length; i++) work[33 + i] = buf[i];
          // First chunk: 1500 bytes (unaligned to 16 -> leaves _pendingPartial = 12)
          cipher.update(work, 33, 1500, work, 33);
          // Second chunk: 12 bytes (finishes partial block)
          cipher.update(work, 33 + 1500, 12, work, 33 + 1500);
          // Third chunk: remaining 2584 bytes (>= 256 -> re-enters native __native_aesCtrCrypt cleanly!)
          cipher.doFinal(work, 33 + 1512, 2584, work, 33 + 1512);

          // 3) FileOutputStream -> __native_writeBinaryFile
          var f = java.io.File.createTempFile("qjs_zc_", ".bin");
          var fos = new java.io.FileOutputStream(f);
          fos.write(work, 33, buf.length);
          fos.close();

          return JSON.stringify({
            hasRawFetch: hasRawFetch,
            hasBinWrite: hasBinWrite,
            hasCtrFfi: hasCtrFfi,
            code: code,
            hdr: hdr,
            len: buf.length,
            filePath: f.getAbsolutePath()
          });
        })();
      ''';

      final evalRes = engine.jsRuntime.evaluate(script);
      expect(evalRes.isError, isFalse, reason: evalRes.stringResult);
      final meta = jsonDecode(evalRes.stringResult) as Map<String, dynamic>;
      expect(meta['hasRawFetch'], isTrue);
      expect(meta['hasBinWrite'], isTrue);
      expect(meta['hasCtrFfi'], isTrue);
      expect(meta['code'], 200);
      expect(meta['hdr'], 'zero-copy');
      expect(meta['len'], 4096);

      final outFile = EngineFileSystemBridge.resolveHikerFile(
        meta['filePath'].toString(),
        ruleFilesDirectory: tempDir.path,
      )!;
      expect(outFile.existsSync(), isTrue);
      final actualPlain = outFile.readAsBytesSync();
      expect(actualPlain, orderedEquals(plain));
    } finally {
      await engine.close();
      await server.close(force: true);
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    }
  });
}
