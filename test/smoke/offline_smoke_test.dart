import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/js_code_sanitizer.dart';
import 'package:deepcloud_mobile/core/player/hiker_web_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_cleaner_service.dart';

void main() {
  const fixturesDir = 'test/fixtures/synthetic';

  test('provenance declares synthetic offline examples and is excluded from pubspec', () {
    final prov = jsonDecode(File('$fixturesDir/provenance.json').readAsStringSync()) as Map<String, dynamic>;
    expect(prov['kind'].toString(), contains('synthetic offline examples'));
    expect(prov['domains'], equals(['rules', 'media', 'reader']));

    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('fixtures/synthetic')));
  });

  test('offline smoke: sanitizes synthetic rule script cleanly', () {
    final rules = jsonDecode(File('$fixturesDir/rules/home-rule.json').readAsStringSync()) as List;
    final findRule = rules.first['find_rule'].toString();
    final cleaned = JsCodeSanitizer.cleanJsCodePrefix(findRule);
    final sanitized = JsCodeSanitizer.sanitizeCodeBeforeEval(cleaned);
    expect(sanitized, contains('pdfa(getResCode()'));
  });

  test('offline smoke: cleans synthetic HLS manifest and strips fake PNG header to TS', () {
    final m3u8 = File('$fixturesDir/media/clip.m3u8').readAsStringSync();
    final cleaned = M3u8CleanerService.instance.fixM3u8('https://cdn.example.org/index.m3u8', m3u8);
    expect(cleaned, contains('https://cdn.example.org/main_0.ts'));
    expect(cleaned, isNot(contains('ad_0.ts')));

    final expectedTs = File('$fixturesDir/media/clip.ts').readAsBytesSync();
    final fakePng = File('$fixturesDir/media/fake_png_clip.png').readAsBytesSync();
    final stripped = HikerWebProxyService.stripFakeImageHeaderToTs(fakePng);
    expect(stripped.length, equals(expectedTs.length));
    expect(stripped[0], equals(0x47));
  });

  test('offline smoke: reads synthetic TXT and decodes EPUB archive', () {
    final txt = File('$fixturesDir/reader/sample.txt').readAsStringSync();
    expect(txt, contains('第一章 合成测试'));

    final epubBytes = File('$fixturesDir/reader/sample.epub').readAsBytesSync();
    final archive = ZipDecoder().decodeBytes(epubBytes);
    final names = archive.files.map((f) => f.name).toList();
    expect(names, contains('mimetype'));
    expect(names, contains('OEBPS/content.opf'));
    expect(names, contains('OEBPS/chapter1.xhtml'));
  });
}
