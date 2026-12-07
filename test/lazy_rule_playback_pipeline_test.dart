import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('选集 @lazyRule 求值与带 Header 流媒体播放链路测试', () {
    test('1. HikerActionParser 正确保护 ;{Referer@...} 不被分号切分并识别为 video', () {
      const mediaUrl =
          'https://v8.qqqrst.com/yyv8/202312/15/H81k426pJ51/video/index.m3u8;{Referer@https://www.yuanys.com/&&Origin@https://www.yuanys.com}';

      final pipeline = HikerActionParser.splitActionPipeline(mediaUrl);
      expect(pipeline.length, equals(1));
      expect(pipeline.first, equals(mediaUrl));

      final nav = HikerActionParser.parseNavigation(mediaUrl);
      expect(nav.kind, equals(HikerNavKind.video));
      expect(nav.url, equals(mediaUrl));

      final extracted = HikerActionParser.extractUrlAndHeaders(mediaUrl);
      expect(
        extracted.url,
        equals('https://v8.qqqrst.com/yyv8/202312/15/H81k426pJ51/video/index.m3u8'),
      );
      expect(extracted.headers['Referer'], equals('https://www.yuanys.com/'));
      expect(extracted.headers['Origin'], equals('https://www.yuanys.com'));

      expect(M3u8QualityService.instance.isM3u8(mediaUrl), isTrue);
    });

    test('2. HikerJsEngine.executeCode 保留 IIFE 与箭头表达式的返回值 (不吞掉 return)', () async {
      final rule = HikerRule(id: '100', title: '测试规则', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'https://www.yuanys.com/html/464379.html', page: 1);

      // 模拟 $("").lazyRule(function(eu, pu){ return ...; }, e.url, u) 生成的 IIFE
      const iifeCode =
          'js:(function (eu, pu) { function inner() { return eu + ";{Referer@" + pu + "}"; } return inner(); })("https://v8.qqqrst.com/index.m3u8", "https://www.yuanys.com/")';
      final res1 = await engine.executeCode(iifeCode);
      expect(res1.length, equals(1));
      expect(
        res1.first.url,
        equals('https://v8.qqqrst.com/index.m3u8;{Referer@https://www.yuanys.com/}'),
      );

      // 模拟箭头函数 IIFE
      const arrowCode = 'js:((v) => { return "toast://ok-" + v; })("183")';
      final res2 = await engine.executeCode(arrowCode);
      expect(res2.length, equals(1));
      expect(res2.first.url, equals('toast://ok-183'));

      // 模拟顶层 return 语句（无外层函数包裹）
      const topReturnCode = 'js:var a = 42; return "video://https://example.com/" + a + ".mp4";';
      final res3 = await engine.executeCode(topReturnCode);
      expect(res3.length, equals(1));
      expect(res3.first.url, equals('video://https://example.com/42.mp4'));

      engine.dispose();
    });

    test('3. writeFile + getPath 真实落盘并返回合法 file:// URI，支持去广告重写 m3u8', () async {
      final rule = HikerRule(id: '101', title: '测试去广告规则', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'https://www.yuanys.com/', page: 1);

      const m3u8Content = '#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:10.0,\nhttps://cdn.example.com/001.ts\n#EXT-X-ENDLIST\n';
      final jsCode = '''
        js:(function() {
          var p = "hiker://files/cache/rgadfree_unit_test.m3u8";
          writeFile(p, ${jsonEncode(m3u8Content)});
          var lp = getPath(p);
          if (String(lp).indexOf("file://") !== 0) lp = "file://" + lp;
          return lp + ";{Referer@https://www.yuanys.com/}";
        })()
      ''';

      final res = await engine.executeCode(jsCode);
      expect(res.length, equals(1));
      final outUrl = res.first.url ?? '';
      expect(outUrl, startsWith('file://'));
      expect(outUrl, endsWith('rgadfree_unit_test.m3u8;{Referer@https://www.yuanys.com/}'));

      final extracted = HikerActionParser.extractUrlAndHeaders(outUrl);
      expect(extracted.headers['Referer'], equals('https://www.yuanys.com/'));
      final localFile = File.fromUri(Uri.parse(extracted.url));
      expect(localFile.existsSync(), isTrue);
      expect(localFile.readAsStringSync(), equals(m3u8Content));

      if (localFile.existsSync()) localFile.deleteSync();
      engine.dispose();
    });

    testWidgets('4. HikerActionDispatcher 点击选集 @lazyRule 后触发 onPlayVideo 而非 onRefresh', (tester) async {
      final rule = HikerRule(
        id: '102',
        title: '鱼安影视模拟',
        url: 'hiker://empty',
        detailFindRule: 'js:setResult([])',
      );
      final epItem = RuleItem(
        title: '高清',
        colType: ArticleColType.flexButton,
        url: '@lazyRule=.js:(function (eu, pu) { return "https://v8.qqqrst.com/yyv8/index.m3u8;{Referer@https://www.yuanys.com/}"; })("https://www.yuanys.com/play/464379-1-1.html", "https://www.yuanys.com/html/464379.html")',
      );

      String? playedUrl;
      String? playedTitle;
      bool refreshed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  await HikerActionDispatcher.dispatchClick(
                    context: ctx,
                    item: epItem,
                    rule: rule,
                    onVarChanged: (_, __) {},
                    onRefresh: () {
                      refreshed = true;
                    },
                    onPlayVideo: (url, title) {
                      playedUrl = url;
                      playedTitle = title;
                    },
                    currentUrl: 'https://www.yuanys.com/html/464379.html',
                  );
                },
                child: const Text('点播'),
              ),
            ),
          ),
        ),
      );

      await tester.runAsync(() async {
        await HikerActionDispatcher.dispatchClick(
          context: tester.element(find.text('点播')),
          item: epItem,
          rule: rule,
          onVarChanged: (_, __) {},
          onRefresh: () {
            refreshed = true;
          },
          onPlayVideo: (url, title) {
            playedUrl = url;
            playedTitle = title;
          },
          currentUrl: 'https://www.yuanys.com/html/464379.html',
        );
      });
      await tester.pump();

      expect(refreshed, isFalse);
      expect(
        playedUrl,
        equals('https://v8.qqqrst.com/yyv8/index.m3u8;{Referer@https://www.yuanys.com/}'),
      );
      expect(playedTitle, equals('高清'));
    });

    test('5. 真实鱼安影视规则端到端 @lazyRule 求值验证 (如本地库存在)', () async {
      final candidates = [
        r'D:\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
        r'd:\mowen\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db',
        'build/windows/x64/runner/Debug/.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
        '.dart_tool/sqflite_common_ffi/databases/deepcloud_mobile.db',
      ];
      String? foundDb;
      for (final p in candidates) {
        if (File(p).existsSync()) {
          foundDb = p;
          break;
        }
      }
      if (foundDb == null) return;

      List<Map<String, dynamic>> rows = [];
      try {
        final db = await databaseFactory.openDatabase(foundDb, options: OpenDatabaseOptions(readOnly: true));
        rows = await db.query('hk_rules', where: 'title = ?', whereArgs: ['鱼安影视']);
        await db.close();
      } catch (_) {
        return;
      }
      if (rows.isEmpty) return;

      final rule = HikerRule.fromMap(rows.first);
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'https://www.yuanys.com/html/464379.html', page: 1);

      const lazyUrl =
          '@lazyRule=.js:(function (eu, pu) { var E = \$.require("hiker://page/eng"), C = E.cfgNow(); return E.play(C, eu, pu); })("https://www.yuanys.com/play/464379-1-1.html", "https://www.yuanys.com/html/464379.html")';
      final action = HikerActionParser.parseScriptAction(lazyUrl);
      expect(action, isNotNull);

      final result = await engine.executeCode('js:${action!.code}');
      expect(result.isNotEmpty, isTrue);
      final resolvedUrl = result.first.url ?? '';
      expect(resolvedUrl.isNotEmpty, isTrue);
      expect(HikerActionDispatcher.isMediaUrl(resolvedUrl), isTrue);

      engine.dispose();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('5. query 参数后缀 .m3u8 且带 /m3u8/ 路径与内联请求头的播放链接识别为 video', () {
      const mediaUrl =
          'https://110.42.52.12/doapi/m3u8/U0NEMuLlKq-test?auth_key=1792733408151693775.m3u8;{Referer@https://110.42.52.12//&&Origin@https://110.42.52.12/}';
      final nav = HikerActionParser.parseNavigation(mediaUrl);
      expect(nav.kind, equals(HikerNavKind.video));
      expect(HikerActionDispatcher.isMediaUrl(mediaUrl), isTrue);
      final extracted = HikerActionParser.extractUrlAndHeaders(mediaUrl);
      expect(extracted.headers['Referer'], equals('https://110.42.52.12//'));
      expect(extracted.headers['Origin'], equals('https://110.42.52.12/'));
      expect(HikerActionDispatcher.isMediaUrl('https://cdn.invalid/play?file=v.m3u8&t=1'), isTrue);
      expect(HikerActionDispatcher.isMediaUrl('https://cdn.invalid/detail.html?next=v.m3u8'), isFalse);
      expect(HikerActionDispatcher.isMediaUrl('https://cdn.invalid/v.mp4#ignoreVideo=true#'), isFalse);
    });
  });
}
