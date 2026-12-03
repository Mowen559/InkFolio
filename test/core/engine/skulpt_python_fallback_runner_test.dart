import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/python/skulpt_python_fallback_runner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    SkulptPythonFallbackRunner.debugAssetLoaderOverride = null;
    SkulptPythonFallbackRunner.debugHttpHandlerOverride = null;
  });

  group('SkulptPythonFallbackRunner', () {
    test('detects unsupported C extension imports', () {
      expect(SkulptPythonFallbackRunner.detectUnsupportedExtension('import lxml\n'), equals('lxml'));
      expect(
        SkulptPythonFallbackRunner.detectUnsupportedExtension('from Crypto.Cipher import AES\n'),
        equals('Crypto'),
      );
      expect(SkulptPythonFallbackRunner.detectUnsupportedExtension('import json, re\n'), isNull);
    });

    test('returns clear fallback message when script uses C extensions', () async {
      const py = '''
from lxml import etree
class DemoSpider:
    def homeContent(self, filter):
        return {"list": []}
''';
      final res = await SkulptPythonFallbackRunner.invoke(
        {'method': 'homeContent'},
        sourceOverride: py,
      );
      expect(res, isA<Map>());
      final map = res as Map;
      expect(map['__err'].toString(), contains('原生 C 扩展模块: lxml'));
    });

    test('executes pure-Python Spider and bridges requests through Skulpt', () async {
      SkulptPythonFallbackRunner.debugAssetLoaderOverride = (assetPath) async {
        final file = File(assetPath);
        return file.readAsString();
      };
      SkulptPythonFallbackRunner.debugHttpHandlerOverride = (req) async {
        return {
          'statusCode': 200,
          'body': '{"items":[{"id":"101","name":"测试片源"}]}',
          'headers': {'content-type': 'application/json'},
          'url': req['url'],
        };
      };

      const py = '''
from base.spider import Spider
import json

class SampleSpider(Spider):
    def homeContent(self, filter):
        res = self.fetch("https://example.org/api/list")
        data = res.json()
        videos = [{"vod_id": it["id"], "vod_name": it["name"]} for it in data["items"]]
        return {"class": [{"type_id": "1", "type_name": "电影"}], "list": videos}
''';

      final res = await SkulptPythonFallbackRunner.invoke(
        {'method': 'homeContent', 'params': [false]},
        sourceOverride: py,
      );
      expect(res, isA<Map>());
      final map = res as Map;
      expect(map['__err'], isNull, reason: 'err=${map['__err']}');
      expect(map['class'], hasLength(1));
      expect(map['list'], hasLength(1));
      expect(map['list'][0]['vod_name'], equals('测试片源'));
    });
  });
}
