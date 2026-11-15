import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';

void main() {
  group('枫叶影院海阔规则增强与新版模板兼容测试', () {
    const homeHtml = '''
    <div class="slide-time-list mySwiper2 hader1">
      <div class="swiper-wrapper">
        <div class="slide-time-bj swiper-slide">
          <a href="/detail/50767.html">
            <div class="slide-time-img3 mask-1" style="background-image: url(https://liangcang-material.alicdn.com/prod/upload/25e514af8b4b489886470fac8aae4614.webp);"></div>
            <div class="slide-desc-box">
              <div class="this-desc-title">藏海传</div>
              <div class="this-desc-item">原是大雍国钦天监监正蒯铎之子稚奴，一夜之间身负血海之仇。</div>
            </div>
          </a>
        </div>
      </div>
    </div>
    <div class="box-width tv4 wow fadeInUp">
      <div class="title top40 flex between"><h4 class="title-h cor4">腾讯vip热播</h4></div>
      <div class="flex wrap border-box hide-b-">
        <div class="public-list-box public-pic-b">
          <div class="public-list-div public-list-bj">
            <a class="public-list-exp" href="/detail/73032.html" title="伟大的长征">
              <img class="lazy lazy1 gen-movie-img mask-0" referrerpolicy="no-referrer" data-src="https://gimg0.baidu.com/gimg/app=2001&amp;n=0&amp;g=0n&amp;fmt=jpeg&amp;src=image.cadkssb.com/upload/vod/20261026-1/624929934.jpg" />
            </a>
          </div>
          <div class="public-list-button"><a class="time-title" href="/detail/73032.html" title="伟大的长征">伟大的长征</a></div>
        </div>
      </div>
    </div>
    ''';

    const detailHtml = '''
    <div class="ds-vod-detail rel ma-top-44">
      <div class="this-pic-bj" style="background-image: url('https://gimg0.baidu.com/gimg/app=2001&amp;n=0&amp;g=0n&amp;fmt=jpeg&amp;src=image.cadkssb.com/upload/vod/20250808-1/062347f9d47d7de6022c8996309878e9.jpg')"></div>
      <div class="slide-desc-box">
        <div class="this-desc-title">神墓年番</div>
        <div class="this-info"><strong class="r6">导演:</strong>刘阔</div>
        <div class="this-info"><strong class="r6">演员:</strong>卢力峰</div>
        <div class="this-desc"><div id="height_limit" class="text"><strong class="r6">简介:</strong>沉睡万年的辰南从神魔陵园醒来...</div></div>
      </div>
    </div>
    <div class="anthology-tab nav-swiper b-b br">
      <div class="swiper-wrapper">
        <a class="swiper-slide"><i class="fa ds-dianying"></i>&nbsp;蓝光2k<span class="badge">52</span></a>
        <a class="swiper-slide"><i class="fa ds-dianying"></i>&nbsp;至臻4k<span class="badge">52</span></a>
      </div>
    </div>
    <div class="anthology-list top20 select-a">
      <div class="anthology-list-box none">
        <ul class="anthology-list-play size">
          <li class="box border"><a class="hide" href="/play/64856-8-52.html">52</a></li>
          <li class="box border"><a class="hide" href="/play/64856-8-51.html">51</a></li>
        </ul>
      </div>
      <div class="anthology-list-box none">
        <ul class="anthology-list-play size">
          <li class="box border"><a class="hide" href="/play/64856-5-52.html">52</a></li>
          <li class="box border"><a class="hide" href="/play/64856-5-51.html">51</a></li>
        </ul>
      </div>
    </div>
    ''';

    String clean(dynamic s) {
      return (s == null ? '' : s.toString())
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    }

    String fixPic(String? u, [String? h]) {
      u = u ?? '';
      if (u.isEmpty) return '';
      if (u.contains('&amp;')) u = u.replaceAll('&amp;', '&');
      if (u.contains('baidu.com/gimg/') && u.contains('src=')) {
        final m = RegExp(r'[?&]src=([^&#]+)').firstMatch(u);
        if (m != null) {
          var real = Uri.decodeComponent(m.group(1)!);
          if (!real.startsWith('http')) real = 'https://$real';
          return real;
        }
      }
      if (u.startsWith('//')) return 'https:$u';
      if (u.startsWith('/')) return (h ?? 'https://www.cadkssb.com') + u;
      return u;
    }

    test('1. 验证首页 Hero Banner 提取', () {
      final banners = <Map<String, dynamic>>[];
      final regBanner = RegExp(r'<div class="slide-time-bj swiper-slide">([\s\S]*?)<\/div>\s*<\/div>');
      for (final bm in regBanner.allMatches(homeHtml)) {
        final seg = bm.group(1)!;
        final mId = RegExp(r'href="/detail/(\d+)\.html"').firstMatch(seg);
        if (mId == null) continue;
        final id = mId.group(1)!;

        final mTitle = RegExp(r'<div class="this-desc-title">([^<]+)</div>').firstMatch(seg);
        final title = mTitle != null ? clean(mTitle.group(1)) : '';

        final mPic = RegExp(r'class="slide-time-img3[^"]*"[^>]+style="background-image:\s*url\((?:\x27|\x22)?([^\x27\x22\)\s]+)(?:\x27|\x22)?\)').firstMatch(seg);
        final pic = mPic != null ? fixPic(mPic.group(1)) : '';

        final mDesc = RegExp(r'<div class="this-desc-item">([^<]+)</div>').firstMatch(seg);
        final desc = mDesc != null ? clean(mDesc.group(1)) : '';

        banners.add({
          'title': title,
          'desc': desc,
          'pic_url': pic,
          'url': 'hiker://page/detail?id=$id#immersiveTheme#',
          'col_type': 'card_pic_1',
        });
      }

      expect(banners.isNotEmpty, isTrue);
      expect(banners[0]['title'], equals('藏海传'));
      expect(banners[0]['pic_url'], startsWith('https://'));
      expect(banners[0]['col_type'], equals('card_pic_1'));
    });

    test('2. 验证多板块分类与图片提纯', () {
      List<Map<String, dynamic>> parseCards(String s) {
        final out = <Map<String, dynamic>>[];
        final seen = <String>{};
        final re = RegExp(r'<a[^>]+href="/detail/(\d+)\.html"[^>]*>');
        for (final m in re.allMatches(s)) {
          final id = m.group(1)!;
          if (seen.contains(id)) continue;
          seen.add(id);

          final at = m.start;
          final seg = s.substring(at, (at + 3000 < s.length) ? at + 3000 : s.length);

          var name = '';
          final tm = RegExp(r'\btitle="([^"]*)"').firstMatch(m.group(0)!);
          if (tm != null) name = clean(tm.group(1));

          var pic = '';
          final pMatch = RegExp(r'(?:data-src|data-original)="([^"]+)"').firstMatch(seg);
          if (pMatch != null) pic = pMatch.group(1)!;

          if (name.isNotEmpty) {
            out.add({
              'id': id,
              'name': name,
              'pic': fixPic(pic),
            });
          }
        }
        return out;
      }

      final cards = parseCards(homeHtml);
      expect(cards.length, equals(1));
      for (final c in cards) {
        expect(c['pic'], isNot(contains('baidu.com/gimg')));
        expect(c['pic'], startsWith('https://'));
      }
    });

    test('3. 验证新版详情页解析无异常提取片名、选集与超清图', () {
      final o = <String, dynamic>{
        'name': '',
        'pic': '',
        'lines': <Map<String, dynamic>>[],
      };

      // 片名
      var m = RegExp(r'<div class="this-desc-title">([\s\S]{1,120}?)</div>').firstMatch(detailHtml);
      if (m != null) o['name'] = clean(m.group(1));

      // 封面
      m = RegExp(r'class="this-pic-bj"[^>]+style="background-image:\s*url\((?:\x27|\x22)?([^\x27\x22\)\s]+)(?:\x27|\x22)?\)').firstMatch(detailHtml);
      if (m != null) o['pic'] = fixPic(m.group(1));

      // 线路
      final tabs = <String>[];
      final regTabA = RegExp(r'<a class="swiper-slide"[^>]*>([\s\S]*?)</a>');
      for (final match in regTabA.allMatches(detailHtml)) {
        var t = clean(match.group(1)).replaceAll(RegExp(r'\d+$'), '').trim();
        if (t.isNotEmpty) tabs.add(t);
      }

      // 选集
      final panels = <String>[];
      if (detailHtml.contains('class="anthology-list-box')) {
        final raw = detailHtml.split('<div class="anthology-list-box');
        for (var i = 1; i < raw.length; i++) {
          panels.add(raw[i]);
        }
      }

      final lines = <Map<String, dynamic>>[];
      for (var i = 0; i < panels.length && i < tabs.length; i++) {
        final eps = <Map<String, String>>[];
        final regEp = RegExp(r'<a[^>]+href="(/play/[^"]+?\.html)"[^>]*>([\s\S]{1,40}?)</a>');
        for (final mEp in regEp.allMatches(panels[i])) {
          final nm = clean(mEp.group(2));
          final url = mEp.group(1)!;
          if (nm.isNotEmpty) eps.add({'n': nm, 'u': url});
        }
        if (eps.isNotEmpty) {
          lines.add({'n': tabs[i], 'eps': eps});
        }
      }
      o['lines'] = lines;

      expect(o['name'], equals('神墓年番'));
      expect(o['pic'], equals('https://image.cadkssb.com/upload/vod/20250808-1/062347f9d47d7de6022c8996309878e9.jpg'));
      expect((o['lines'] as List).length, equals(2));
      expect((o['lines'][0]['eps'] as List).length, equals(2));
    });

    test('6. 枫叶影院公共库 hs 顶层孤立 return out 语法错误能够在 _initSubPages 中自动自愈剔除', () async {
      const brokenHsRule = '''
function parseBlocks(html) {
    var out = [];
    return out;
}
    for (var i = 0; i < marks.length && out.length < 8; i++) {
        var seg = s.substring(marks[i], (i + 1 < marks.length) ? marks[i + 1] : s.length);
        out.push({ t: '板块' + (out.length + 1) });
    }
    return out;
}

function parseDetail(html) {
    return { name: "测试影片", lines: [] };
}
''';

      final rule = HikerRule(
        id: 'test_fengye_heal',
        title: '枫叶影院自愈测试',
        url: 'hiker://empty',
        pages: jsonEncode([
          {
            'name': '通用函数库',
            'path': 'hs',
            'rule': brokenHsRule,
          }
        ]),
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty');

      // 执行 eval(JSON.parse(request("hiker://page/hs")).rule) 验证语法是否通过
      final items = await engine.executeCode('''
        js:
        eval(JSON.parse(request("hiker://page/hs")).rule);
        var res = parseDetail("<html></html>");
        setResult([{ title: res.name, col_type: "text_1", url: "hiker://empty" }]);
      ''');

      expect(items.length, equals(1));
      expect(items.first.title, equals('测试影片'));

      engine.dispose();
    });

    test('7. 验证 cleanJsCodePrefix 深度剥离 .js:、*js:、#js:、@lazyRule=.js: 等各类海阔前缀', () {
      expect(
        HikerJsEngine.cleanJsCodePrefix('.js:(function () { return 1; })()'),
        equals('(function () { return 1; })()'),
      );
      expect(
        HikerJsEngine.cleanJsCodePrefix('js:(function () { return 2; })()'),
        equals('(function () { return 2; })()'),
      );
      expect(
        HikerJsEngine.cleanJsCodePrefix('*js:console.log("test")'),
        equals('console.log("test")'),
      );
      expect(
        HikerJsEngine.cleanJsCodePrefix('#js:var a = 1;'),
        equals('var a = 1;'),
      );
      expect(
        HikerJsEngine.cleanJsCodePrefix('@lazyRule=.js:(function () { return 3; })()'),
        equals('(function () { return 3; })()'),
      );
      expect(
        HikerJsEngine.cleanJsCodePrefix('@rule=.js:(function () { return 4; })()'),
        equals('(function () { return 4; })()'),
      );
      expect(
        HikerJsEngine.cleanJsCodePrefix('\n  \r\n .js:(function () { return 5; })() \n '),
        equals('(function () { return 5; })()'),
      );
    });

    test('8. 真实模拟枫叶影院子页面 .js:(function () { ... })() 规则执行求值无报错并产出正确列表', () async {
      const subpageCode = '''.js:(function () {
        var dd = [];
        try {
          var h = getMyVar('fy_host', 'https://www.zzztool.com');
          var ua2 = 'Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36';
          dd.push({
            title: '枫叶影视列表',
            url: 'hiker://page/detail?id=123',
            col_type: 'movie_1'
          });
          setResult(dd);
        } catch (e) {
          setResult([{ title: '异常: ' + e.message, col_type: 'text_1' }]);
        }
      })()''';

      final rule = HikerRule(
        id: 'test_fengye_subpage',
        title: '枫叶影院',
        url: 'hiker://empty',
        pages: jsonEncode([
          {
            'name': '影视子页面',
            'path': 'sub_page_test',
            'rule': subpageCode,
          }
        ]),
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty');

      // 提取子页面规则代码并模拟 SubpagePage 执行
      final code = engine.getSubPageRule('sub_page_test') ?? subpageCode;
      final cleanCode = HikerJsEngine.cleanJsCodePrefix(code);
      final items = await engine.executeCode(cleanCode);

      expect(items.isNotEmpty, isTrue);
      expect(items.first.title, equals('枫叶影视列表'));
      expect(items.first.title, isNot(contains('unexpected token')));
      expect(items.first.colType.toString(), contains('movie1'));

      engine.dispose();
    });

    test('9. 验证未附带尾部执行调用的闭包函数表达式自愈求值', () async {
      const closureCode = '''.js:(function () {
        return [{ title: '闭包自愈电影', url: 'hiker://empty', col_type: 'text_1' }];
      })''';

      final rule = HikerRule(
        id: 'test_fengye_closure',
        title: '枫叶影院',
        url: 'hiker://empty',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty');

      final items = await engine.executeCode(closureCode);

      expect(items.isNotEmpty, isTrue);
      expect(items.first.title, equals('闭包自愈电影'));

      engine.dispose();
    });
  });
}
