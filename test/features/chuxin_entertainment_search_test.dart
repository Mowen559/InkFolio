import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  group('初心娱乐与海阔多协议搜索契约测试 (OpenSpec 规范驱动验证)', () {
    test('1. 验证 search_url 为 hiker://page/music?ss=** 且 search_find 为空时，正确提取子页面脚本并执行', () async {
      // 模拟初心娱乐规则对象
      final mockRule = HikerRule(
        id: 'rule_chuxin_test',
        title: '初心娱乐',
        url: 'hiker://empty##fypage',
        searchUrl: 'hiker://page/music?ss=**',
        searchFind: null,
        findRule: 'js: eval(JSON.parse(request("hiker://page/home")).rule)',
        pages: jsonEncode([
          {
            'name': '首页',
            'path': 'home',
            'rule': 'var d = [{title: "首页条目", url: "hiker://empty"}]; setResult(d);'
          },
          {
            'name': '音乐',
            'path': 'music',
            'rule': r'''
js:
function param(k){
    var u=String(MY_URL||'');
    var m=u.match(new RegExp('[?&]'+k+'=([^&#]*)'));
    if(!m) return '';
    try{return decodeURIComponent(m[1]);}catch(e){return m[1];}
}
var ss = param('ss');
var d = [
  {title: '搜索歌曲: ' + ss, desc: '歌手: 测试', url: 'http://test.mp3#isMusic=true#', col_type: 'movie_1'}
];
setResult(d);
'''
          }
        ]),
      );

      // 验证子页面能够被提取
      final engine = HikerJsEngine(rule: mockRule);
      final subCode = engine.getSubPageRule('music');
      expect(subCode, isNotNull);
      expect(subCode, contains("param('ss')"));

      const keyword = '周杰伦';
      final searchUrl = mockRule.searchUrl!.replaceAll('**', Uri.encodeComponent(keyword));

      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        keyword: keyword,
        input: keyword,
        myType: 'search',
      );

      final items = await engine.executeCode(subCode!);
      expect(items.length, 1);
      expect(items.first.title, '搜索歌曲: 周杰伦');
      expect(items.first.colType, ArticleColType.movie1);
    });

    test('2. 验证沙箱环境中 KEY 与 MY_KEYWORD 正确绑定搜索词，而非搜索 URL', () async {
      final mockRule = HikerRule(
        id: 'rule_key_bind_test',
        title: '测试绑定',
        url: 'hiker://empty',
        searchUrl: 'https://example.com/search?q=**',
      );

      final engine = HikerJsEngine(rule: mockRule);
      const keyword = '庆余年';
      final searchUrl = mockRule.searchUrl!.replaceAll('**', Uri.encodeComponent(keyword));

      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        keyword: keyword,
        input: keyword,
        myType: 'search',
      );

      const testScript = r'''
var resKey = typeof KEY !== 'undefined' ? KEY : '';
var resMyKw = typeof MY_KEYWORD !== 'undefined' ? MY_KEYWORD : '';
var d = [{title: resKey, desc: resMyKw, url: 'hiker://empty'}];
setResult(d);
''';
      final items = await engine.executeCode(testScript);
      expect(items.length, 1);
      expect(items.first.title, '庆余年');
      expect(items.first.desc, '庆余年');
    });

    test('3. 验证 search_find 为空且非子页面时，优雅回退至 find_rule', () async {
      final mockRule = HikerRule(
        id: 'rule_fallback_find_rule',
        title: '回退测试',
        url: 'hiker://empty',
        searchUrl: 'https://example.com/search?q=**',
        searchFind: null,
        findRule: 'var d = [{title: "回退成功: " + KEY, url: "hiker://empty"}]; setResult(d);',
      );

      final engine = HikerJsEngine(rule: mockRule);
      const keyword = '雪中悍刀行';
      final searchUrl = mockRule.searchUrl!.replaceAll('**', Uri.encodeComponent(keyword));

      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        keyword: keyword,
        input: keyword,
        myType: 'search',
      );

      String searchCode = (mockRule.searchFind ?? '').trim();
      if (searchCode.isEmpty) {
        if (searchUrl.startsWith('hiker://page/')) {
          final subPath = searchUrl
              .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
              .split('?')[0]
              .split('#')[0]
              .trim();
          searchCode = (engine.getSubPageRule(subPath)) ?? '';
        }
        if (searchCode.isEmpty && (mockRule.findRule ?? '').trim().isNotEmpty) {
          searchCode = mockRule.findRule!.trim();
        }
      }

      expect(searchCode, mockRule.findRule);
      final items = await engine.executeCode(searchCode);
      expect(items.length, 1);
      expect(items.first.title, '回退成功: 雪中悍刀行');
    });

    test('4. 验证搜索 URL 占位符 ** (URI 编码) 与 fypage 并发替换', () {
      String resolveSearchUrl(String template, String keyword, int page) {
        String url = template;
        if (url.contains('**')) {
          url = url.replaceAll('**', Uri.encodeComponent(keyword));
        }
        if (url.contains('fypage')) {
          url = url.replaceAll('fypage', page.toString());
        }
        return url;
      }

      final res1 = resolveSearchUrl('https://api.com/s?wd=**&page=fypage', '周杰伦 晴天', 2);
      expect(res1, 'https://api.com/s?wd=%E5%91%A8%E6%9D%B0%E4%BC%A6%20%E6%99%B4%E5%A4%A9&page=2');

      final res2 = resolveSearchUrl('hiker://page/music?ss=**', '林俊杰', 1);
      expect(res2, 'hiker://page/music?ss=%E6%9E%97%E4%BF%8A%E6%9D%B0');
    });
  });
}
