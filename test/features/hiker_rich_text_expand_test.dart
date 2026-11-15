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
  });
}
