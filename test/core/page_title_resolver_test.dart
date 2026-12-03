import 'dart:convert';

import 'package:deepcloud_mobile/core/router/action/page_title_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PageTitleResolver', () {
    test('blocks opaque protocol URLs, scripts and base64 tokens', () {
      expect(
        PageTitleResolver.sanitize('hiker://page/p?u=aHR0cHM6Ly9xdWFuYmVuNS5jb20v'),
        isNull,
      );
      expect(PageTitleResolver.sanitize('https://quanben5.com/book/1.html'), isNull);
      expect(PageTitleResolver.sanitize('js:setResult([])'), isNull);
      expect(PageTitleResolver.sanitize('aHR0cHM6Ly9xdWFuYmVuNS5jb20vdGVzdA=='), isNull);
      expect(PageTitleResolver.sanitize('immersiveTheme'), isNull);
    });

    test('strips rich text tags and trailing page flags', () {
      expect(
        PageTitleResolver.sanitize('<font color="#ff0000"><b>斗破苍穹</b></font>#noHistory#'),
        '斗破苍穹',
      );
    });

    test('follows priority: extra.pageTitle -> url pageTitle -> item.title -> rule.pages -> rule.title', () {
      final rule = HikerRule(
        id: 'r1',
        title: '全本小说',
        url: 'https://example.com',
        pages: jsonEncode([
          {'name': '正文详情', 'path': 'p'},
        ]),
      );

      // 1. extra['pageTitle'] wins
      expect(
        PageTitleResolver.resolve(
          item: RuleItem(title: '条目标题', extra: {'pageTitle': '自定义标题'}),
          targetUrl: 'hiker://page/p?pageTitle=参数标题',
          rule: rule,
          subpagePath: 'p',
          fallback: 'hiker://page/p?u=aHR0cHM6Ly9xdWFuYmVuNS5jb20v',
        ),
        '自定义标题',
      );

      // 2. URL ?pageTitle= wins when extra.pageTitle missing
      expect(
        PageTitleResolver.resolve(
          item: RuleItem(title: '条目标题'),
          targetUrl: 'hiker://page/p？？pageTitle=%E7%AB%A0%E8%8A%82%E7%9B%AE%E5%BD%95',
          rule: rule,
          subpagePath: 'p',
          fallback: 'p',
        ),
        '章节目录',
      );

      // 3. item.title wins when no pageTitle
      expect(
        PageTitleResolver.resolve(
          item: RuleItem(title: '<font color="red">凡人修仙传</font>'),
          targetUrl: 'hiker://page/p?u=aHR0cHM6Ly9xdWFuYmVuNS5jb20v',
          rule: rule,
          subpagePath: 'p',
          fallback: 'p',
        ),
        '凡人修仙传',
      );

      // 4. rule.pages name wins when item.title is empty or opaque
      expect(
        PageTitleResolver.resolve(
          item: RuleItem(title: ''),
          targetUrl: 'hiker://page/p?u=aHR0cHM6Ly9xdWFuYmVuNS5jb20v',
          rule: rule,
          subpagePath: 'p',
          fallback: 'hiker://page/p?u=aHR0cHM6Ly9xdWFuYmVuNS5jb20v',
        ),
        '正文详情',
      );

      // 5. rule.title wins over bare short code fallback 'p'
      final ruleWithoutPages = HikerRule(
        id: 'r2',
        title: '全本小说',
        url: 'https://example.com',
      );
      expect(
        PageTitleResolver.resolve(
          item: RuleItem(title: ''),
          targetUrl: 'hiker://page/p?u=aHR0cHM6Ly9xdWFuYmVuNS5jb20v',
          rule: ruleWithoutPages,
          subpagePath: 'p',
          fallback: 'p',
        ),
        '全本小说',
      );
    });

    test('formatDesktopBreadcrumb builds clean breadcrumb and blocks protocol leak', () {
      expect(
        PageTitleResolver.formatDesktopBreadcrumb(
          pageTitle: '正文详情',
          ruleTitle: '全本小说',
        ),
        '全本小说 / 正文详情',
      );
      expect(
        PageTitleResolver.formatDesktopBreadcrumb(
          pageTitle: '全本小说',
          ruleTitle: '全本小说',
        ),
        '全本小说',
      );
      expect(
        PageTitleResolver.formatDesktopBreadcrumb(
          pageTitle: 'hiker://page/p?u=aHR0cHM6Ly9xdWFuYmVuNS5jb20v',
          ruleTitle: '全本小说',
        ),
        '全本小说',
      );
    });
  });
}
