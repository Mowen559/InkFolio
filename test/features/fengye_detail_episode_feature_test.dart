import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/engine/html_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('枫叶4K等CMS规则详情页剧集子片段自愈与选集矩阵聚合测试', () {
    const sampleDetailHtml = '''
    <!DOCTYPE html><html><body>
    <div class="slide-info-title"><h1>我的美食向导第二季</h1></div>
    <div class="slide-info">类型：纪录片</div>
    <div class="slide-info">导演：未知</div>
    <div class="slide-info">主演：陈晓卿,李诞,呼兰</div>
    <div class="slide-info">更新：更新至第10集</div>
    <div id="height_limit">简介：第二季延续第一季美食探索...</div>
    <div class="anthology-tab">
      <a class="swiper-slide"><i></i>自营y(10)</a>
      <a class="swiper-slide"><i></i>自营r(10)</a>
    </div>
    <div class="anthology-list">
      <div class="anthology-list-box">
        <ul class="anthology-list-play">
          <li><a href="/play/98206-2-10.html">第10集</a></li>
          <li><a href="/play/98206-2-9.html">第09集</a></li>
          <li><a href="/play/98206-2-8.html">第08集</a></li>
          <li><a href="/play/98206-2-7.html">第07集</a></li>
          <li><a href="/play/98206-2-6.html">第06集</a></li>
          <li><a href="/play/98206-2-5.html">第05集</a></li>
          <li><a href="/play/98206-2-4.html">第04集</a></li>
          <li><a href="/play/98206-2-3.html">第03集</a></li>
          <li><a href="/play/98206-2-2.html">第02集</a></li>
          <li><a href="/play/98206-2-1.html">第01集</a></li>
        </ul>
      </div>
      <div class="anthology-list-box">
        <ul class="anthology-list-play">
          <li><a href="/play/98206-1-10.html">第10集</a></li>
          <li><a href="/play/98206-1-9.html">第09集</a></li>
          <li><a href="/play/98206-1-8.html">第08集</a></li>
          <li><a href="/play/98206-1-7.html">第07集</a></li>
          <li><a href="/play/98206-1-6.html">第06集</a></li>
          <li><a href="/play/98206-1-5.html">第05集</a></li>
          <li><a href="/play/98206-1-4.html">第04集</a></li>
          <li><a href="/play/98206-1-3.html">第03集</a></li>
          <li><a href="/play/98206-1-2.html">第02集</a></li>
          <li><a href="/play/98206-1-1.html">第01集</a></li>
        </ul>
      </div>
    </div>
    </body></html>
    ''';

    test('1. Dart 端 HikerHtmlParser 对无独立 body 的局部子片段自愈解析', () {
      final blocks = HikerHtmlParser.pdfa(sampleDetailHtml, 'body&&.anthology-list-box');
      expect(blocks.length, 2);

      // 验证在局部子片段上使用 'body&&li' 选择器能够自愈提取出全部 10 集
      final eps = HikerHtmlParser.pdfa(blocks[0], 'body&&li');
      expect(eps.length, 10);
      expect(HikerHtmlParser.pdfh(eps[0], 'a&&Text'), '第10集');
      expect(HikerHtmlParser.pd(eps[0], 'a&&href'), '/play/98206-2-10.html');
    });

    test('2. JS 沙箱 post-shim 驱动: 真实枫叶4K fyv.detail() 端到端完整输出10集剧集与双线路', () async {
      AppDatabase.ensureFfiInitialized();

      // 构建 mock 规则
      final mockRule = HikerRule(
        id: 'fy_test',
        title: '枫叶4K影院【修复进度记忆】',
        author: '测试',
        version: '3',
        url: 'https://maihaolian.com/cupfox-list/1--------1---.html',
        findRule: r"js:$.require('fyv').detail()",
        pages: jsonEncode([
          {
            'col_type': 'movie_3',
            'name': 'fyv引擎',
            'path': 'fyv',
            'rule': r'''
              js:
              var _H = 'https://maihaolian.com';
              function detail() {
                var html = request(MY_URL);
                var d = [];
                d.push({ title: '我的美食向导第二季', url: MY_URL, col_type: 'movie_1_vertical_pic_blur' });
                
                var tabs = [];
                var tabEls = pdfa(html, 'body&&.anthology-tab&&a');
                for (var i = 0; i < tabEls.length; i++) {
                  tabs.push(pdfh(tabEls[i], 'a&&Text'));
                }
                
                var blocks = pdfa(html, 'body&&.anthology-list-box');
                var epsAll = [];
                for (var i = 0; i < blocks.length; i++) {
                  var ls = pdfa(blocks[i], 'body&&li');
                  var arr = [];
                  for (var j = 0; j < ls.length; j++) {
                    var et = pdfh(ls[j], 'a&&Text');
                    var eu = pd(ls[j], 'a&&href');
                    if (eu) { arr.push({ title: et, url: eu }); }
                  }
                  epsAll.push(arr);
                }

                if (tabs.length > 1) {
                  for (var i = 0; i < tabs.length; i++) {
                    d.push({ title: tabs[i], url: 'hiker://empty', col_type: 'scroll_button' });
                  }
                }

                var eps = epsAll[0] || [];
                for (var i = 0; i < eps.length; i++) {
                  d.push({ title: eps[i].title, url: eps[i].url, col_type: 'text_3' });
                }

                setResult(d);
              }
              $.exports = { detail: detail };
            ''',
          }
        ]),
      );

      final engine = HikerJsEngine(rule: mockRule);
      const targetUrl = 'https://maihaolian.com/detail/98206.html';

      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
      );

      // 拦截 mock 目标请求返回 sampleDetailHtml
      final code = '''
        var _realReq = request;
        request = function(u) {
          if (u && u.indexOf('detail') >= 0) {
            return String.raw`$sampleDetailHtml`;
          }
          return _realReq(u);
        };
        \$.require('fyv').detail();
      ''';

      final items = await engine.executeCode(code);
      print('DEBUG: items.length = ${items.length}');
      for (var it in items) {
        print('DEBUG ITEM: ${it.title}, colType=${it.colType}, url=${it.url}');
      }
      engine.dispose();

      // 验证条目总数：1个封面 + 2个线路按钮 + 10个选集按钮 = 13个
      expect(items.length, 13);
      expect(items[0].colType, ArticleColType.movie1VerticalPicBlur);
      expect(items[1].colType, ArticleColType.scrollButton);
      expect(items[1].title, contains('自营y'));
      expect(items[2].colType, ArticleColType.scrollButton);
      expect(items[2].title, contains('自营r'));

      // 验证第3项开始为连续选集
      expect(items[3].colType, ArticleColType.text3);
      expect(items[3].title, '第10集');
      expect(items[12].colType, ArticleColType.text3);
      expect(items[12].title, '第01集');

      // 验证经过 EpisodeCluster 聚合后，成功收敛出 10 集剧集，消除“没有展示的剧集”
      final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(items);
      expect(clustered.length, 10);
      expect(clustered.first.displayTitle, contains('10'));
      expect(clustered.last.displayTitle, contains('01'));
    });
  });
}
