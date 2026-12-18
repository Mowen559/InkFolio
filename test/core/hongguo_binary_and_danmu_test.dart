import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/network/http_body_coercer.dart';
import 'package:deepcloud_mobile/core/player/danmaku_plugin_provider.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppDatabase.instance.setDatabaseForTesting(null);
  });

  group('二进制 Base64 传输与 AES-CTR/弹幕兼容性', () {
    test('HttpBodyCoercer.bytesToBase64 与 java.net.URL HttpURLConnection Base64 二进制流全字节无损还原', () async {
      final raw = Uint8List.fromList(List<int>.generate(1027, (i) => (i * 37 + 13) & 0xff));
      final b64 = HttpBodyCoercer.bytesToBase64(raw);
      expect(b64, base64Encode(raw));

      Map<String, dynamic>? capturedReq;
      final root = Directory.systemTemp.createTempSync('hg-b64-net-');
      final engine = HikerJsEngine(
        rule: HikerRule(id: 'b64_net', title: '二进制Base64测试', url: 'hiker://empty'),
        ruleFilesDirectory: root.path,
        httpFetchSync: (spec) {
          capturedReq = Map<String, dynamic>.from(spec);
          return jsonEncode({
            'statusCode': 200,
            'headers': {'content-type': 'video/mp4'},
            'body': b64,
            'bodyEncoding': 'base64',
            'url': spec['url'],
          });
        },
      );
      addTearDown(() async {
        await engine.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});

      final result = engine.jsRuntime.evaluate('''
        (function() {
          var cn = new Packages.java.net.URL('https://cdn.example/test.mp4').openConnection();
          var isx = cn.getInputStream();
          var bo = new Packages.java.io.ByteArrayOutputStream();
          var buf = Packages.java.lang.reflect.Array.newInstance(Packages.java.lang.Byte.TYPE, 256);
          var r = 0;
          while ((r = isx.read(buf, 0, 256)) > 0) bo.write(buf, 0, r);
          isx.close();
          var out = bo.toByteArray();
          var hex = '';
          for (var i = 0; i < out.length; i++) {
            var v = out[i] & 0xff;
            hex += (v < 16 ? '0' : '') + v.toString(16);
          }
          return JSON.stringify({ len: out.length, hex: hex });
        })()
      ''').stringResult;

      expect(capturedReq, isNotNull);
      expect(capturedReq!['toBase64'], isTrue);
      final parsed = jsonDecode(result) as Map<String, dynamic>;
      expect(parsed['len'], raw.length);
      expect(parsed['hex'], HttpBodyCoercer.bytesToHex(raw));
    });

    test('Cipher AES/CTR 重复 init 复用密钥表且大块就地解密零失真', () async {
      final key = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
      final iv1 = Uint8List.fromList([0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80, 0, 0, 0, 0, 0, 0, 0, 0]);
      final iv2 = Uint8List.fromList([0x11, 0x21, 0x31, 0x41, 0x51, 0x61, 0x71, 0x81, 0, 0, 0, 0, 0, 0, 0, 0]);
      final plain1 = Uint8List.fromList(List<int>.generate(4099, (i) => (i * 19 + 5) & 0xff));
      final plain2 = Uint8List.fromList(List<int>.generate(2051, (i) => (i * 23 + 7) & 0xff));

      Uint8List encCtr(Uint8List data, Uint8List iv) {
        final out = Uint8List(data.length);
        CTRStreamCipher(AESEngine())
          ..init(true, ParametersWithIV(KeyParameter(key), iv))
          ..processBytes(data, 0, data.length, out, 0);
        return out;
      }

      final cipher1 = encCtr(plain1, iv1);
      final cipher2 = encCtr(plain2, iv2);
      final combined = Uint8List.fromList([...cipher1, ...cipher2]);

      final root = Directory.systemTemp.createTempSync('hg-ctr-cache-');
      final engine = HikerJsEngine(
        rule: HikerRule(id: 'ctr_cache', title: 'CTR缓存测试', url: 'hiker://empty'),
        ruleFilesDirectory: root.path,
      );
      addTearDown(() async {
        await engine.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      await engine.initSandbox(currentUrl: 'hiker://empty', initialVariables: const {});

      final result = engine.jsRuntime.evaluate('''
        (function() {
          var dec = Packages.java.util.Base64.getDecoder();
          var raw = dec.decode(${jsonEncode(base64Encode(combined))});
          var a = new Packages.java.io.ByteArrayInputStream(raw).readAllBytes();
          var key = dec.decode(${jsonEncode(base64Encode(key))});
          var iv1 = dec.decode(${jsonEncode(base64Encode(iv1))});
          var iv2 = dec.decode(${jsonEncode(base64Encode(iv2))});
          var sk = new Packages.javax.crypto.spec.SecretKeySpec(key, 'AES');
          var cip = Packages.javax.crypto.Cipher.getInstance('AES/CTR/NoPadding');
          var IVP = Packages.javax.crypto.spec.IvParameterSpec;
          cip.init(2, sk, new IVP(iv1));
          cip.update(a, 0, ${cipher1.length}, a, 0);
          var cachedAfter1 = Boolean(sk._cachedRk128W || sk._nativeAesKeyId);
          cip.init(2, sk, new IVP(iv2));
          cip.update(a, ${cipher1.length}, ${cipher2.length}, a, ${cipher1.length});
          var h = '';
          for (var i = 0; i < a.length; i++) {
            var v = a[i] & 0xff;
            h += (v < 16 ? '0' : '') + v.toString(16);
          }
          return JSON.stringify({ cachedAfter1: cachedAfter1, hex: h });
        })()
      ''').stringResult;

      final decoded = jsonDecode(result) as Map<String, dynamic>;
      expect(decoded['cachedAfter1'], isTrue);
      expect(decoded['hex'], HttpBodyCoercer.bytesToHex(Uint8List.fromList([...plain1, ...plain2])));
    });

    test('DanmakuPluginProvider 可从 JSON 载荷 {"urls","danmu"} 自动提取并加载本地弹幕文件', () async {
      final tmpDir = await Directory.systemTemp.createTemp('dc_danmu_json_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final dmFile = File(p.join(tmpDir.path, 'test_hg_dm.xml'));
      await dmFile.writeAsString('<i><d p="1.5,1,25,16777215,0,0,0,0">高能弹幕</d></i>');

      final payload = jsonEncode({
        'urls': ['file:///D:/temp/demo.mp4'],
        'danmu': Uri.file(dmFile.path).toString(),
      });
      final res = await DanmakuPluginProvider.instance.loadDanmaku(
        videoUrl: payload,
        seriesTitle: '测试短剧',
        episodeTitle: '第 1 集',
      );
      expect(res, isNotNull);
      expect(res!.items.length, 1);
      expect(res.items.first.text, '高能弹幕');
    });
  });
}
