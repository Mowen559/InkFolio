import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rich_text.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';

void main() {
  group('HikerRichText 富文本展开链接解析测试', () {
    test('应完整提取含空格、单引号及大于号的 double-quoted href', () {
      const expectedHref =
          "hiker://empty@lazyRule=.js:var show = getMyVar('desc', '0'); if (show > 0) { updateItem('desc', { title: '完整简介' }); }";
      const html =
          ':: <font color="#19B89D">剧情简介</font><br>时秦桧把持朝堂...<a href="$expectedHref">展开</a>';

      String? tappedHref;
      final rootSpan = HikerRichText.parseSpans(
        html,
        const TextStyle(fontSize: 14),
        onLinkTap: (url) => tappedHref = url,
      ) as TextSpan;

      TapGestureRecognizer? linkRecognizer;
      for (final child in rootSpan.children ?? <InlineSpan>[]) {
        if (child is TextSpan && child.text == '展开') {
          linkRecognizer = child.recognizer as TapGestureRecognizer?;
        }
      }

      expect(linkRecognizer, isNotNull);
      linkRecognizer!.onTap?.call();
      expect(tappedHref, equals(expectedHref));

      final scriptAction = HikerActionParser.parseScriptAction(tappedHref!);
      expect(scriptAction, isNotNull);
      expect(scriptAction!.marker, equals('lazyRule'));
      expect(scriptAction.code, contains("updateItem('desc'"));
    });

    test('应完整提取含双引号及空格的 single-quoted href 并解码实体', () {
      const html =
          '简介内容...<a href=\'hiker://empty@lazyRule=.js:updateItem("desc", {title: "全文"})&amp;refreshPage(false)\'>展开</a>';

      String? tappedHref;
      final rootSpan = HikerRichText.parseSpans(
        html,
        const TextStyle(fontSize: 14),
        onLinkTap: (url) => tappedHref = url,
      ) as TextSpan;

      TapGestureRecognizer? linkRecognizer;
      for (final child in rootSpan.children ?? <InlineSpan>[]) {
        if (child is TextSpan && child.text == '展开') {
          linkRecognizer = child.recognizer as TapGestureRecognizer?;
        }
      }

      expect(linkRecognizer, isNotNull);
      linkRecognizer!.onTap?.call();
      expect(
        tappedHref,
        equals('hiker://empty@lazyRule=.js:updateItem("desc", {title: "全文"})&refreshPage(false)'),
      );
    });

    test('星集 global_desc_fold：single-quoted href 内含单引号、箭头函数与嵌入 HTML 标签不泄漏正文', () {
      const fullDesc =
          "马小花的丈夫王志强失联后，她'循'手机记录来到东南亚边境<br>只有借用已故女子李丽珊的外貌和身份。该作品为AIGC电影。";
      const shortDesc = '    马小花的丈夫王志强失联后，她循手机记录来到东南亚边境，却落入以寻人为名设下的骗局。逃入雨林时，马...';
      const innerJs =
          '((a,b,id,cfg)=>{ var s = getMyVar(id, \'0\'); if (s > 0) { updateItem(id, { title: a }); } return "hiker://empty"; })("$fullDesc", "$shortDesc", "global_desc_fold", {"show":"black","hide":"grey"})';
      const html =
          "<a href='hiker://empty#noHistory#@rule=js:$innerJs'>展开:</a><br><font color='grey'>$shortDesc</font>";

      String? tappedHref;
      final rootSpan = HikerRichText.parseSpans(
        html,
        const TextStyle(fontSize: 14),
        onLinkTap: (url) => tappedHref = url,
      ) as TextSpan;

      final textSpans = (rootSpan.children ?? <InlineSpan>[]).whereType<TextSpan>().toList();
      final rendered = textSpans.map((s) => s.text ?? '').join('');
      expect(rendered, contains('展开:'));
      expect(rendered, isNot(contains('global_desc_fold')));
      expect(rendered, isNot(contains('AIGC电影')));
      expect(rendered, isNot(contains("')>")));

      final linkSpan = textSpans.firstWhere((s) => s.text == '展开:');
      expect(linkSpan.recognizer, isNotNull);
      (linkSpan.recognizer as TapGestureRecognizer).onTap?.call();
      expect(tappedHref, equals('hiker://empty#noHistory#@rule=js:$innerJs'));

      final plain = HikerRichText.getPlainText(html);
      expect(plain, contains('展开:'));
      expect(plain, isNot(contains('global_desc_fold')));
      expect(plain, isNot(contains('AIGC电影')));
    });

    test('single-quoted href 内含未转义双引号与内嵌 <b>展开:</b> 子标签时仍精准定位闭合点', () {
      const html =
          '''<a href='hiker://empty@lazyRule=.js:fn("她说了"你好"后<br>继续", "global_desc_fold")'><b>展开:</b></a>''';

      String? tappedHref;
      final rootSpan = HikerRichText.parseSpans(
        html,
        const TextStyle(fontSize: 14),
        onLinkTap: (url) => tappedHref = url,
      ) as TextSpan;

      final textSpans = (rootSpan.children ?? <InlineSpan>[]).whereType<TextSpan>().toList();
      expect(textSpans.map((s) => s.text ?? '').join(''), equals('展开:'));
      final linkSpan = textSpans.firstWhere((s) => s.text == '展开:');
      expect(linkSpan.style?.fontWeight, FontWeight.bold);
      (linkSpan.recognizer as TapGestureRecognizer).onTap?.call();
      expect(tappedHref, contains('global_desc_fold'));
    });
  });
}
