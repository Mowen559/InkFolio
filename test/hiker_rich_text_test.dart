import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rich_text.dart';

void main() {
  group('HikerRichText 富文本与高亮标记解析测试', () {
    test('正确剥离海阔三引号/四引号并解析 font 颜色与加粗', () {
      const raw = '“””<b><font color=#9F5F9F>分类</font></b>';
      const baseStyle = TextStyle(fontSize: 14, color: Colors.black);

      expect(HikerRichText.isHighlighted(raw), true);
      expect(HikerRichText.getPlainText(raw), '分类');

      final span = HikerRichText.parseSpans(raw, baseStyle) as TextSpan;
      expect(span.children?.isNotEmpty, true);
      final firstChild = span.children!.first as TextSpan;
      expect(firstChild.text, '分类');
      expect(firstChild.style?.fontWeight, FontWeight.bold);
      expect(firstChild.style?.color, const Color(0xFF9F5F9F));
    });

    test('正确剥离四重直双引号与空格 """" <b><font color=#9F5F9F>分类</font></b>', () {
      const raw = '"""" <b><font color=#9F5F9F>分类</font></b>';
      const baseStyle = TextStyle(fontSize: 14, color: Colors.black);

      expect(HikerRichText.isHighlighted(raw), true);
      expect(HikerRichText.getPlainText(raw), '分类');

      final span = HikerRichText.parseSpans(raw, baseStyle) as TextSpan;
      expect(span.children?.isNotEmpty, true);
      final firstChild = span.children!.first as TextSpan;
      expect(firstChild.text, '分类');
      expect(firstChild.style?.fontWeight, FontWeight.bold);
      expect(firstChild.style?.color, const Color(0xFF9F5F9F));
    });

    test('纯文本不含标签时不创建多余子 Span', () {
      const raw = '排行榜';
      const baseStyle = TextStyle(fontSize: 14, color: Colors.black);

      expect(HikerRichText.isHighlighted(raw), false);
      expect(HikerRichText.getPlainText(raw), '排行榜');

      final span = HikerRichText.parseSpans(raw, baseStyle) as TextSpan;
      expect(span.text, '排行榜');
      expect(span.children, null);
    });

    test('复合标签混合渲染 (小字与颜色)', () {
      const raw = '<b>总榜</b><small><font color=red>Hot</font></small>';
      const baseStyle = TextStyle(fontSize: 14, color: Colors.black);

      expect(HikerRichText.getPlainText(raw), '总榜Hot');
      final span = HikerRichText.parseSpans(raw, baseStyle) as TextSpan;
      expect(span.children?.length, 2);
    });
  });
}
