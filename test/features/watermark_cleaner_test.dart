import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/watermark_cleaner.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/txt_chapter_parser.dart';

void main() {
  group('WatermarkCleaner 小说阅读防盗水印与干扰文本清洗测试', () {
    test('1. 剔除零宽字符与隐形控制字符', () {
      const dirty = '第\u200B一\u200C章\u200D \uFEFF天地初开';
      final cleaned = WatermarkCleaner.clean(dirty);
      expect(cleaned, '第一章 天地初开');
    });

    test('2. 剥离残余 HTML 标签与 display:none 伪装节点', () {
      const htmlText = '''
<style>.hidden { display: none; }</style>
<p>夜色深沉，月光如水。<span style="display:none">请访问笔趣阁最新防盗</span></p>
<div>万籁俱寂，唯有风声。</div>
''';
      final cleaned = WatermarkCleaner.clean(htmlText);
      expect(cleaned.contains('display:none'), isFalse);
      expect(cleaned.contains('style>'), isFalse);
      expect(cleaned.contains('请访问笔趣阁最新防盗'), isFalse);
      expect(cleaned.contains('夜色深沉，月光如水。'), isTrue);
      expect(cleaned.contains('万籁俱寂，唯有风声。'), isTrue);
    });

    test('3. 过滤常见防盗牛皮癣行并压缩空行', () {
      const raw = '''
第一章 启程

最新网址：www.biquge.com 请大家收藏牢记！

少年背负长剑，踏出山门。

防盗章节请至正版网站观看

前路漫漫，风雪渐大。
''';
      final cleaned = WatermarkCleaner.clean(raw);
      expect(cleaned.contains('最新网址：www.biquge.com'), isFalse);
      expect(cleaned.contains('防盗章节请至正版网站观看'), isFalse);
      expect(cleaned.contains('少年背负长剑，踏出山门。'), isTrue);
      expect(cleaned.contains('前路漫漫，风雪渐大。'), isTrue);
    });

    test('4. TxtChapterParser 章节切分自动集成 WatermarkCleaner', () {
      const book = '''
最新网址：https://novel.example.com

第一章\u200B 风云变幻
天下大势，分久必合。
防盗提示：本章未完，请点击下一页

第二章 英雄并起
群雄逐鹿，谁主沉浮。
''';
      final chapters = TxtChapterParser.splitChapters(book);
      expect(chapters.length, 2);
      expect(chapters[0].title, '第一章 风云变幻');
      expect(chapters[0].content.contains('最新网址'), isFalse);
      expect(chapters[0].content.contains('防盗提示'), isFalse);
      expect(chapters[0].content.contains('天下大势，分久必合。'), isTrue);
      expect(chapters[1].title, '第二章 英雄并起');
    });
  });
}
