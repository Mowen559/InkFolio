import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/util/hiker_url_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔复合选择器规则 (Selector Rule) 核心引擎与《蜻蜓FM》专线测试', () {
    test('1. AppHttpClient.parseHikerUrl 正确解析海阔增强链接参数与请求头', () {
      const hikerUrl =
          'https://www.qingting.fm/radiopage/99/1;get;utf-8;{User-Agent@Mozilla 5.0&&Cookie@session=qtfm123}';

      final res = AppHttpClient.parseHikerUrl(hikerUrl);

      expect(res.url, equals('https://www.qingting.fm/radiopage/99/1'));
      expect(res.method, equals('GET'));
      expect(res.headers['User-Agent'], equals('Mozilla 5.0'));
      expect(res.headers['Cookie'], equals('session=qtfm123'));
    });

    test('2. executeCode 精准识别《蜻蜓FM》复合选择器规则，同时杜绝误判无 js: 前缀的 JS 脚本', () async {
      final rule = HikerRule(
        id: 'test_selector_rule',
        title: '选择器测试',
        url: 'https://www.qingting.fm',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(
        currentUrl: 'https://www.qingting.fm',
        initialHtml: '<html><body></body></html>',
      );

      // 蜻蜓FM 真实规则（包含特殊字符/排除符/行内 JS 代码）
      const qingtingRule =
          ".contentSec&&.radio;span&&Text;img&&src;.descRadio&&Text!正在直播：;a&&href.js:input.replace('/radios/','http://lhttp.qingting.fm/live/')+'/64k.mp3'";

      // 下厨房 真实规则
      const xiachufangRule =
          ".pure-u-3-4&&li;img&&alt;img&&data-src;.stats||.stat||.time&&Text;a&&href.js: (input.indexOf('recipe_list') > -1 ? (input + '?page=fypage') : input) + '#noHistory#'";

      // 换行复合选择器规则
      const multilineRule = '''.index&&li;
li&&Text;
img&&data-original;
*;
a&&href''';

      // 纯 JS 脚本（无 js: 前缀，包含声明与赋值）
      const rawJs = '''
        var dd = [];
        dd.push({
          title: "测试标题",
          col_type: "text_1",
          url: "hiker://empty"
        });
        setResult(dd);
      ''';

      // 验证选择器规则能被安全分流进选择器引擎（空 HTML 返回空列表，不会报 JS 语法错误）
      final qingtingItems = await engine.executeCode(qingtingRule);
      expect(qingtingItems, isEmpty);

      final xiachufangItems = await engine.executeCode(xiachufangRule);
      expect(xiachufangItems, isEmpty);

      final multilineItems = await engine.executeCode(multilineRule);
      expect(multilineItems, isEmpty);

      // 验证纯 JS 脚本仍然能作为 JS 正常执行，不被误判为选择器规则
      final jsItems = await engine.executeCode(rawJs);
      expect(jsItems.length, equals(1));
      expect(jsItems[0].title, equals('测试标题'));

      engine.dispose();
    });

    test('3. 端到端模拟《蜻蜓FM》真实 HTML 解析：验证 DOM 抽取、!排除词、协议相对 URL 补全与 .js: 直链转换', () async {
      // 模拟真实蜻蜓FM响应页面 HTML 片段
      const mockQingtingHtml = '''
        <!DOCTYPE html>
        <html>
        <body>
          <div class="contentSec">
            <div class="content-item-root c-itemS radio">
              <a class="coverImg" href="/radios/4522">
                <img src="//pic.qtfm.cn/2020/0405/20200405120311.jpeg" alt="FM93浙江交通之声"/>
              </a>
              <a class="link" href="/radios/4522">
                <div class="itemTitleRadio" title="FM93浙江交通之声">
                  <span>FM93浙江交通之声</span>
                </div>
              </a>
              <div class="descRadio line-clamp line-clamp-1" title="正在直播： 氧气音乐">
                正在直播： 氧气音乐
              </div>
              <div class="info">
                <div class="playCount">
                  <span class="span-clout">10482</span>
                </div>
              </div>
            </div>

            <div class="content-item-root c-itemS radio">
              <a class="coverImg" href="/radios/1133">
                <img src="//pic.qtfm.cn/2019/1220/20191220092145.jpg" alt="FM105.4西湖之声"/>
              </a>
              <a class="link" href="/radios/1133">
                <div class="itemTitleRadio" title="FM105.4西湖之声">
                  <span>FM105.4西湖之声</span>
                </div>
              </a>
              <div class="descRadio line-clamp line-clamp-1" title="正在直播： 汽车风云">
                正在直播： 汽车风云
              </div>
              <div class="info">
                <div class="playCount">
                  <span class="span-clout">8520</span>
                </div>
              </div>
            </div>
          </div>
        </body>
        </html>
      ''';

      final rule = HikerRule(
        id: '669',
        title: '蜻蜓FM',
        url: 'https://www.qingting.fm/radiopage/99/1;get;utf-8;{User-Agent@Mozilla 5.0}',
        group: '听书',
        findRule:
            ".contentSec&&.radio;span&&Text;img&&src;.descRadio&&Text!正在直播：;a&&href.js:input.replace('/radios/','http://lhttp.qingting.fm/live/')+'/64k.mp3'",
      );

      final engine = HikerJsEngine(rule: rule);
      // 传入预抓取的 mock 页面
      await engine.initSandbox(
        currentUrl: 'https://www.qingting.fm/radiopage/99/1',
        initialHtml: mockQingtingHtml,
      );

      // 执行主页规则
      final items = await engine.executeHome();

      // 验证结果条目数
      expect(items.length, equals(2));

      // 验证第 1 项 (FM93浙江交通之声)
      final item1 = items[0];
      expect(item1.title, equals('FM93浙江交通之声'));
      // 验证图片协议相对路径自动补全
      expect(item1.img, equals('https://pic.qtfm.cn/2020/0405/20200405120311.jpeg'));
      // 验证 !正在直播： 过滤排除词成功剔除
      expect(item1.desc, equals('氧气音乐'));
      // 验证 a&&href.js: 行内 JS 转换成功生成真实音频直播直链
      expect(item1.url, equals('http://lhttp.qingting.fm/live/4522/64k.mp3'));

      // 验证第 2 项 (FM105.4西湖之声)
      final item2 = items[1];
      expect(item2.title, equals('FM105.4西湖之声'));
      expect(item2.img, equals('https://pic.qtfm.cn/2019/1220/20191220092145.jpg'));
      expect(item2.desc, equals('汽车风云'));
      expect(item2.url, equals('http://lhttp.qingting.fm/live/1133/64k.mp3'));

      engine.dispose();
    });

    test('4. 模拟分类缺失场景 (activeCate="")：验证默认分类自动回退与零条目自愈能力', () async {
      // 模拟首页通用页面 (无分类参数时蜻蜓FM通用页面无 .contentSec&&.radio 结构)
      const mockGeneralHtml = '''
        <!DOCTYPE html>
        <html>
        <body>
          <div class="banner">精选电台</div>
          <div class="recommend">暂无电台</div>
        </body>
        </html>
      ''';

      final rule = HikerRule(
        id: '669',
        title: '蜻蜓FM',
        url: 'https://www.qingting.fm/radiopage/fyAll/fypage;get;utf-8;{User-Agent@Mozilla 5.0}',
        className: '浙江&北京&天津',
        classUrl: '99&3&5',
        group: '听书',
        findRule:
            ".contentSec&&.radio;span&&Text;img&&src;.descRadio&&Text!正在直播：;a&&href.js:input.replace('/radios/','http://lhttp.qingting.fm/live/')+'/64k.mp3'",
      );

      // 验证 HikerUrlResolver 当 category 为空时自动使用 defaultCategory 且防呆去除双斜杠
      final resolvedUrl = HikerUrlResolver.resolveHikerUrl(
        rule.url,
        page: 1,
        category: '',
        defaultCategory: '99',
      );
      expect(resolvedUrl.contains('//1'), isFalse);
      expect(resolvedUrl.contains('/99/1'), isTrue);

      // 验证沙箱初始化即使 category 为空，也能自动绑定默认分类 99
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(
        currentUrl: resolvedUrl,
        page: 1,
        initialHtml: mockGeneralHtml,
        myCate: '',
      );

      expect(engine.preloadedUrl.contains('/99/1'), isTrue);
      engine.dispose();
    });
  });
}
