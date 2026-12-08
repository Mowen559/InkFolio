import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/models/lyric_line.dart';
import 'package:deepcloud_mobile/core/player/models/lrc_parser.dart';

void main() {
  group('LrcParser Tests', () {
    test('Parse multi-timestamp single line correctly', () {
      const lrc = '[01:10.50][02:20.80]同一个旋律响起';
      final list = LrcParser.parse(lrc);

      expect(list.length, equals(2));
      expect(list[0].timeMs, equals(70500));
      expect(list[0].text, equals('同一个旋律响起'));
      expect(list[1].timeMs, equals(140800));
      expect(list[1].text, equals('同一个旋律响起'));
    });

    test('Filter meta lyrics when requested', () {
      const lrc = '''
[00:00.00]作词: 佚名
[00:01.00]作曲: 佚名
[00:05.50]正式唱词第一句
''';
      final full = LrcParser.parse(lrc, filterMeta: false);
      expect(full.length, equals(3));

      final filtered = LrcParser.parse(lrc, filterMeta: true);
      expect(filtered.length, equals(1));
      expect(filtered.first.text, equals('正式唱词第一句'));
    });

    test('Binary search finds current lyric index accurately', () {
      const lrc = '''
[00:01.00]第一句
[00:05.00]第二句
[00:10.00]第三句
''';
      final list = LrcParser.parse(lrc);

      // 0.5s: 还没到第一句
      expect(LrcParser.findIndexAt(list, const Duration(milliseconds: 500)), equals(-1));
      // 1.5s: 第一句
      expect(LrcParser.findIndexAt(list, const Duration(milliseconds: 1500)), equals(0));
      // 5.0s: 第二句
      expect(LrcParser.findIndexAt(list, const Duration(milliseconds: 5000)), equals(1));
      // 8.0s: 依然是第二句
      expect(LrcParser.findIndexAt(list, const Duration(milliseconds: 8000)), equals(1));
      // 12.0s: 第三句
      expect(LrcParser.findIndexAt(list, const Duration(milliseconds: 12000)), equals(2));

      // 带 offset 测试: 0.8s + 300ms 偏移 = 1.1s -> 命中第一句
      expect(LrcParser.findIndexAt(list, const Duration(milliseconds: 800), offsetMs: 300), equals(0));
    });

    test('Parse word-by-word tokens, [offset:] and extended translation lines', () {
      const lrc = '[offset:200]\n[00:01.00]<0,300>你<300,400>好';
      const tlrc = '[00:01.00]Hello';
      final list = LrcParser.parse(lrc, extendedLyrics: const [tlrc]);

      expect(list.length, equals(1));
      expect(list.first.timeMs, equals(1200));
      expect(list.first.text, equals('你好'));
      expect(list.first.words.length, equals(2));
      expect(list.first.words[0].text, equals('你'));
      expect(list.first.words[1].durationMs, equals(400));
      expect(list.first.extendedLyrics, equals(['Hello']));
    });
  });
}
