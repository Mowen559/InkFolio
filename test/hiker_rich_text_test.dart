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

    test('支持 br 换行、big 放大与 a 标签超链接', () {
      const raw = '<big>使用前须知</big><br>1. 第一条<br>请<a href="hiker://page/Donate">支持一下</a>';
      const baseStyle = TextStyle(fontSize: 14, color: Colors.black);

      String? clickedUrl;
      final span = HikerRichText.parseSpans(
        raw,
        baseStyle,
        onLinkTap: (url) => clickedUrl = url,
      ) as TextSpan;

      expect(span.children != null, true);
      final textContent = span.children!.map((e) => (e as TextSpan).text).join('');
      expect(textContent, contains('使用前须知\n1. 第一条\n请支持一下'));

      // 验证链接 span
      final linkSpan = span.children!.firstWhere((e) => (e as TextSpan).text == '支持一下') as TextSpan;
      expect(linkSpan.recognizer != null, true);
      expect(linkSpan.style?.decoration, TextDecoration.underline);
    });

    test('完美剥离嵌套在 big 与 strong 内部的无语义空引号 ““””<strong>使用前须知</strong>', () {
      const raw = '<big>““””<strong>使用前须知</strong></big>';
      const baseStyle = TextStyle(fontSize: 14, color: Colors.black);

      expect(HikerRichText.getPlainText(raw), '使用前须知');

      final span = HikerRichText.parseSpans(raw, baseStyle) as TextSpan;
      final textContent = span.children!.map((e) => (e as TextSpan).text).join('');
      expect(textContent, '使用前须知');
      expect(textContent.contains('“'), false);
      expect(textContent.contains('”'), false);
    });

    test('完美剥离双引号高亮按钮 ““我同意以上要求””', () {
      const raw = '““我同意以上要求””';
      const baseStyle = TextStyle(fontSize: 14, color: Colors.black);

      expect(HikerRichText.isHighlighted(raw), true);
      expect(HikerRichText.getPlainText(raw), '我同意以上要求');

      final span = HikerRichText.parseSpans(raw, baseStyle) as TextSpan;
      expect(span.text, '我同意以上要求');
    });
  });
}
