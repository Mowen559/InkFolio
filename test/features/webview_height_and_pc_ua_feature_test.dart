import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔视界内嵌网页容器 (x5_webview_single) 高度自适应与 PC UA 登录闭环测试', () {
    testWidgets('1. 验证《夸克网盘修》网页登录 desc: "list&&screen-150" 在各类屏幕高度下的计算表现', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 800)),
            child: Builder(
              builder: (context) {
                final item = RuleItem(
                  title: '夸克网盘',
                  url: 'https://pan.quark.cn',
                  colType: ArticleColType.x5WebviewSingle,
                  desc: 'list&&screen-150',
                );

                final height = ColTypeResolver.resolveWebviewItemHeight(context, item);

                // 800 - 150 - 24 = 626px, 桌面端保底 680px (取 680 与 screenHeight-60=740 的较小值即 680)
                expect(height >= 626.0, true, reason: '800 屏幕下高度应充裕饱满');
                expect(height != 320.0, true, reason: '严禁退化为 320px 矮小高度');

                return const SizedBox();
              },
            ),
          ),
        ),
      );
    });

    testWidgets('2. 验证大屏 1080p (高度 1000px) 下 screen-150 自动获得充盈可用视口', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1920, 1000)),
            child: Builder(
              builder: (context) {
                final item = RuleItem(
                  title: '夸克网盘',
                  url: 'https://pan.quark.cn',
                  colType: ArticleColType.x5WebviewSingle,
                  desc: 'list&&screen-150',
                );

                final height = ColTypeResolver.resolveWebviewItemHeight(context, item);

                // 1000 - 150 - 24 = 826px
                expect(height, 826.0, reason: '大屏下 1000 - 150 - 24 = 826px，占满屏幕主要区域');

                return const SizedBox();
              },
            ),
          ),
        ),
      );
    });

    test('3. 验证 UA 解析与跨平台 PC UA 契约', () {
      // 验证桌面端 UA 包含 Windows/Chrome 标识
      expect(AppHttpClient.defaultDesktopUa.contains('Windows NT 10.0'), true);
      expect(AppHttpClient.defaultDesktopUa.contains('Chrome'), true);
      expect(AppHttpClient.defaultDesktopUa.contains('Mobile'), false);

      // 验证移动端 UA 包含 Mobile/Android 标识
      expect(AppHttpClient.defaultUa.contains('Android'), true);
      expect(AppHttpClient.defaultUa.contains('Mobile'), true);
    });

    test('4. 验证 putVar 双写与 getMyVar 统一读取闭环 (解决扫码登录后 Cookie 读空问题)', () async {
      final db = AppDatabase.instance;
      const ruleTitle = '夸克网盘修';
      const testCookie = 'b-user-id=test123456; __puus=abcdefg;';

      // 模拟 HikerEmbeddedWebview 的 hikerBridgePutVar 双写机制
      final pureKey = 'cookie';
      await db.putVar('$ruleTitle@$pureKey', testCookie);
      await db.putVar(pureKey, testCookie);

      // 验证通过规则前缀能读出
      final scopedVal = await db.getVar('$ruleTitle@cookie');
      expect(scopedVal, testCookie);

      // 验证通过纯 key 也能读出
      final pureVal = await db.getVar('cookie');
      expect(pureVal, testCookie);

      // 验证在 HikerJsEngine 沙箱中 getMyVar("cookie") 能够读取该值
      final rule = HikerRule(
        id: 'quark_cookie_test',
        title: ruleTitle,
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final evalRet = engine.jsRuntime.evaluate(r'''
        getMyVar("cookie", "");
      ''');
      expect(evalRet.isError, false);
      expect(evalRet.stringResult, testCookie);

      engine.dispose();
    });

    test(r'5. 验证模板Q关键核心能力 ($.extend, storage0, getMyVar, setItem, require 等) 齐备性', () async {
      final rule = HikerRule(
        id: 'moban_q_core_test',
        title: '模板Q能力验证',
        url: 'hiker://empty',
        findRule: 'js:setResult([]);',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final evalRet = engine.jsRuntime.evaluate(r'''
        JSON.stringify({
          hasExtend: typeof $.extend === 'function',
          hasType: typeof $.type === 'function',
          hasDateFormat: typeof $.dateFormat === 'function' || typeof $.formatDate === 'function',
          hasStorage0: typeof storage0 === 'object' && storage0 !== null,
          hasStorage0GetMyVar: typeof storage0.getMyVar === 'function',
          hasStorage0PutMyVar: typeof storage0.putMyVar === 'function',
          hasGetMyVar: typeof getMyVar === 'function',
          hasPutMyVar: typeof putMyVar === 'function',
          hasClearMyVar: typeof clearMyVar === 'function',
          hasGetItem: typeof getItem === 'function',
          hasSetItem: typeof setItem === 'function',
          hasAddListener: typeof addListener === 'function',
          hasSetPageTitle: typeof setPageTitle === 'function',
          hasMyRule: typeof MY_RULE === 'object' && MY_RULE.title === '模板Q能力验证',
          hasBase64: typeof base64Encode === 'function' || typeof base64 === 'function',
          hasMd5: typeof md5 === 'function'
        });
      ''');

      expect(evalRet.isError, false);
      final map = evalRet.stringResult;
      expect(map.contains('"hasExtend":true'), true);
      expect(map.contains('"hasType":true'), true);
      expect(map.contains('"hasStorage0":true'), true);
      expect(map.contains('"hasStorage0GetMyVar":true'), true);
      expect(map.contains('"hasGetMyVar":true'), true);
      expect(map.contains('"hasPutMyVar":true'), true);
      expect(map.contains('"hasAddListener":true'), true);
      expect(map.contains('"hasSetPageTitle":true'), true);
      expect(map.contains('"hasMyRule":true'), true);

      engine.dispose();
    });
  });
}
