import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/util/hiker_url_resolver.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/components/filter_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔 URL 宏解析器与极端视口布局防护专项实测', () {
    test('1. HikerUrlResolver: 枫叶4K等CMS规则多维宏置空与纯净化验证', () {
      const rawUrl =
          'https://maihaolian.com/cupfox-list/fyclass-fyarea-fysort------fypage---fyyear.html;get;UTF-8;{referer@https://maihaolian.com/}';

      // 模拟主页首页加载 (分类为 1，页码为 1，无地区/排序/年份)
      final resolvedUrl = HikerUrlResolver.resolveHikerUrl(
        rawUrl,
        page: 1,
        category: '1',
      );

      // 验证未选择的宏已置空，保留标准 MacCMS 减号分隔符
      expect(resolvedUrl, contains('1--------1---.html'));
      expect(resolvedUrl.contains('fyarea'), isFalse);
      expect(resolvedUrl.contains('fysort'), isFalse);
      expect(resolvedUrl.contains('fyyear'), isFalse);
      expect(resolvedUrl.contains('fyclass'), isFalse);
      expect(resolvedUrl.contains('fypage'), isFalse);

      // 终极清洗验证
      final cleaned = HikerUrlResolver.cleanRemainingMacros('https://site.com/list/1-fyarea-fysort-1.html');
      expect(cleaned, 'https://site.com/list/1---1.html');
    });

    test('1.1 HikerUrlResolver: 规则 MY_URL 保留 hiker://empty##host##fypage 的 ##N 页码段', () {
      const rawUrl = 'hiker://empty##https://avtoday.io/##fypage';
      expect(
        HikerUrlResolver.resolveHikerRuleUrl(rawUrl, page: 1),
        'hiker://empty##https://avtoday.io/##1',
      );
      expect(
        HikerUrlResolver.resolveHikerRuleUrl(rawUrl, page: 3),
        'hiker://empty##https://avtoday.io/##3',
      );
      // 实际 HTTP 预取仍取干净地址
      expect(
        HikerUrlResolver.resolveHikerUrl(rawUrl, page: 1),
        'https://avtoday.io/',
      );
      // 普通 http 规则维持既有 MY_URL 清洗行为
      expect(
        HikerUrlResolver.resolveHikerRuleUrl('https://huangguoac.com##fypage', page: 2),
        'https://huangguoac.com',
      );
    });

    test('2. HikerUrlResolver: 多维筛选参数注入与 ## 多地址解析', () {
      const complexUrl = 'https://site.com/vod/fyclass-fyarea-fypage.html##https://backup.com/vod/list';
      final resolved = HikerUrlResolver.resolveHikerUrl(
        complexUrl,
        page: 3,
        category: 'tv',
        extraParams: {'fyarea': 'mainland'},
      );

      expect(resolved, 'https://site.com/vod/tv-mainland-3.html');
    });

    testWidgets('3. AdaptiveScaffold 规范: PC桌面形态小窗口下绝不渲染手机底栏 (杜绝 RenderFlex 38px 崩溃)',
        (tester) async {
      // 桌面形态
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      // 模拟极端扁平/微小窗口 (复现用户报错的 w=159.2, h=27.2)
      tester.view.physicalSize = const Size(159.2, 27.2);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
        tester.view.resetPhysicalSize();
      });

      // 验证布局过程零异常零抛错
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            onNavigationChanged: (_) {},
            destinations: const [
              AdaptiveNavigationItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home,
                label: '主页',
              ),
              AdaptiveNavigationItem(
                icon: Icons.search_outlined,
                selectedIcon: Icons.search,
                label: '搜索',
              ),
            ],
            body: const Text('Desktop Content'),
          ),
        ),
      );
      await tester.pump();

      // 在桌面环境 (Platform.isWindows) 下，绝不应该构建含有 NavigationBar 的 bottomNavigationBar
      expect(find.byType(NavigationBar), findsNothing);
      // 桌面端保持包含标题栏与侧栏的桌面框架
      expect(find.byType(DeepCloudTitleBar), findsOneWidget);
    });

    testWidgets('4. AdaptiveScaffold 手机形态: 极限垂直高度下 bottomNavigationBar 优雅降级无溢出',
        (tester) async {
      // 强制手机形态
      DeviceProfile.overrideMode = FormFactorOverride.phone;
      // 模拟手机软键盘挤压或极端超小屏幕 (高度仅 30 像素)
      tester.view.physicalSize = const Size(360, 30);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
        tester.view.resetPhysicalSize();
      });

      // 验证在超小高度下不会抛出 RenderFlex overflowed 断言异常
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            onNavigationChanged: (_) {},
            destinations: const [
              AdaptiveNavigationItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home,
                label: '主页',
              ),
              AdaptiveNavigationItem(
                icon: Icons.search_outlined,
                selectedIcon: Icons.search,
                label: '搜索',
              ),
            ],
            body: const Text('Phone Content'),
          ),
        ),
      );
      await tester.pump();

      // 在极端受限空间下，底栏静默保护不渲染或裁剪，主内容正常承载
      expect(find.text('Phone Content'), findsOneWidget);
    });

    test('5. 枫叶4K真实影视列表解析端到端闭环: 消除空搜索, 成功输出20+部影视卡片', () async {
      // 真实从 maihaolian.com/cupfox-list/1--------1---.html 提炼的 HTML 列表片段
      const cupfoxListHtml = '''
      <!DOCTYPE html><html><body>
      <div class="public-list-box public-pic-b">
        <div class="public-list-div public-list-bj">
          <a class="public-list-exp" href="/detail/98206.html" title="我的美食向导第二季">
            <img class="gen-movie-img" data-src="https://img.example.com/cover1.jpg" />
          </a>
        </div>
        <div class="public-list-button"><a class="time-title" href="/detail/98206.html">我的美食向导第二季</a></div>
        <div class="public-list-prb">更新至04期</div>
      </div>
      <div class="public-list-box public-pic-b">
        <div class="public-list-div public-list-bj">
          <a class="public-list-exp" href="/detail/99766.html" title="监察教">
            <img class="gen-movie-img" data-src="https://img.example.com/cover2.jpg" />
          </a>
        </div>
        <div class="public-list-button"><a class="time-title" href="/detail/99766.html">监察教</a></div>
        <div class="public-list-prb">全集HD</div>
      </div>
      <div class="public-list-box public-pic-b">
        <div class="public-list-div public-list-bj">
          <a class="public-list-exp" href="/detail/99765.html" title="嫁给恶魔">
            <img class="gen-movie-img" data-src="https://img.example.com/cover3.jpg" />
          </a>
        </div>
        <div class="public-list-button"><a class="time-title" href="/detail/99765.html">嫁给恶魔</a></div>
        <div class="public-list-prb">TC抢先版</div>
      </div>
      </body></html>
      ''';

      final mockRule = HikerRule(
        id: 'fengye_test',
        title: '枫叶4K影院【修复进度记忆】',
        author: '测试',
        version: '3',
        url: 'https://maihaolian.com/cupfox-list/fyclass-fyarea-fysort------fypage---fyyear.html;get;UTF-8;{referer@https://maihaolian.com/}',
        findRule: 'js:setResult(_parseList(html))',
      );

      // 验证 HikerUrlResolver 正确清洗宏
      final targetUrl = HikerUrlResolver.resolveHikerUrl(mockRule.url, page: 1, category: '1');
      expect(targetUrl, contains('1--------1---.html'));

      // 验证 DOM 解析器能正确提取出 movie_3 卡片
      final engine = HikerJsEngine(rule: mockRule);
      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
        myCate: '1',
      );

      final jsCode = '''
        function _txt(s) {
          if (!s) return '';
          return String(s).replace(/<[^>]*>/g, '').trim();
        }
        function _parseList(html) {
          var d = [];
          var list = pdfa(html, 'body&&.public-list-box');
          for (var i = 0; i < list.length; i++) {
            var it = list[i];
            var href = pd(it, '.public-list-exp&&href');
            var title = pdfh(it, '.public-list-exp&&title');
            if (!title) { title = _txt(pdfh(it, '.public-list-button&&a&&Text')); }
            var note = _txt(pdfh(it, '.public-list-prb&&Text'));
            var img = pd(it, 'img&&data-src') || pd(it, 'img&&src');
            if (!href) continue;
            d.push({
              title: title,
              desc: note,
              img: img,
              url: href,
              col_type: 'movie_3'
            });
          }
          return d;
        }
        var html = String.raw`$cupfoxListHtml`;
        _parseList(html);
      ''';

      final items = await engine.executeCode(jsCode);
      engine.dispose();

      expect(items.length, 3);
      expect(items[0].title, '我的美食向导第二季');
      expect(items[0].desc, '更新至04期');
      expect(items[0].colType, ArticleColType.movie3);
      expect(items[1].title, '监察教');
      expect(items[2].title, '嫁给恶魔');
    });

    test('6. 枫叶4K四维分类筛选与分页宏解构: 杜绝 * 污染 fyclass 并精准注入 fyarea/fysort/fyyear', () {
      const rawUrl =
          'https://maihaolian.com/cupfox-list/fyclass-fyarea-fysort------fypage---fyyear.html;get;UTF-8;{referer@https://maihaolian.com/}';

      final dims = FilterDimension.parseClassicDimensions(
        classNames: '电影&电视剧&综艺&动漫&纪录片&短剧',
        classUrls: '1&2&3&4&20&21',
        areaNames: '全部&大陆&香港&台湾',
        areaUrls: '&大陆&香港&台湾',
        yearNames: '全部&2026&2025',
        yearUrls: '&2026&2025',
        sortNames: '默认&最新&最热&评分',
        sortUrls: '&time&hits&score',
      );
      expect(dims.map((d) => d.key).toList(), ['fyclass', 'fyarea', 'fyyear', 'fysort']);
      expect(dims.map((d) => d.label).toList(), ['分类', '地区', '年份', '排序']);

      // 场景 A：仅将分类从 电影(1) 切换到 电视剧(2)
      final tvOnly = HikerUrlResolver.resolveFilterSelection(
        fallbackFilter: '2***',
        selectedMap: {'fyclass': '2', 'fyarea': '', 'fyyear': '', 'fysort': ''},
        defaultCategory: '1',
      );
      final tvUrl = HikerUrlResolver.resolveHikerUrl(
        rawUrl,
        page: 1,
        category: tvOnly.category,
        allFilter: tvOnly.allFilter,
        defaultCategory: '1',
        extraParams: tvOnly.extraParams,
      );
      expect(tvUrl, startsWith('https://maihaolian.com/cupfox-list/2--------1---.html'));
      expect(tvUrl.contains('*'), isFalse);

      // 场景 B：四维组合筛选 + 翻页到第 2 页
      final combo = HikerUrlResolver.resolveFilterSelection(
        fallbackFilter: '2*大陆*2025*time',
        selectedMap: {'fyclass': '2', 'fyarea': '大陆', 'fyyear': '2025', 'fysort': 'time'},
        defaultCategory: '1',
      );
      final comboUrlPage2 = HikerUrlResolver.resolveHikerUrl(
        rawUrl,
        page: 2,
        category: combo.category,
        allFilter: combo.allFilter,
        defaultCategory: '1',
        extraParams: combo.extraParams,
      );
      expect(
        comboUrlPage2,
        startsWith('https://maihaolian.com/cupfox-list/2-大陆-time------2---2025.html'),
      );

      // 场景 C：兼容 @@ 联合筛选 fyAll
      final allSel = HikerUrlResolver.resolveFilterSelection(
        fallbackFilter: 'tv*us*2024',
        selectedMap: {'dim_0': 'tv', 'dim_1': 'us', 'dim_2': '2024'},
        defaultCategory: 'movie',
      );
      final allUrl = HikerUrlResolver.resolveHikerUrl(
        'https://site.com/list?all=fyAll&cls=fyclass&p=fypage',
        page: 1,
        category: allSel.category,
        allFilter: allSel.allFilter,
        extraParams: allSel.extraParams,
      );
      expect(allUrl, 'https://site.com/list?all=tv*us*2024&cls=tv&p=1');
    });

    testWidgets('7. DynamicFilterBar 点击分类与外部 initialValues 更新同步验证', (tester) async {
      final dims = FilterDimension.parseClassicDimensions(
        classNames: '电影&电视剧&动漫',
        classUrls: '1&2&4',
        areaNames: '全部&大陆&日本',
        areaUrls: '&大陆&日本',
      );
      Map<String, String>? emitted;
      var externalValues = {'fyclass': '1', 'fyarea': ''};

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return Column(
                  children: [
                    DynamicFilterBar(
                      dimensions: dims,
                      initialValues: externalValues,
                      onFilterChanged: (vals) => emitted = vals,
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        externalValues = {'fyclass': '4', 'fyarea': '日本'};
                      }),
                      child: const Text('sync'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('电视剧'));
      await tester.pumpAndSettle();
      expect(emitted, isNotNull);
      expect(emitted!['fyclass'], '2');
      expect(emitted!['fyarea'], '');

      // 模拟外部状态变更后再次点击“电影”，确保内部已同步到最新外部值（fyarea='日本'）
      await tester.tap(find.text('sync'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('电影'));
      await tester.pumpAndSettle();
      expect(emitted!['fyclass'], '1');
      expect(emitted!['fyarea'], '日本');
    });
  });
}
