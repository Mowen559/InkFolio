import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/market/rule_clipboard_detector.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RuleImportService & Clipboard Recognition (Hiker Official Spec)', () {
    final importService = RuleImportService.instance;

    test('1. 云6oooole (PasteMe) 识别与标题提取', () {
      const text = '云6oooole/xxxxxx/fewbvr2d6gbuocxg\n小程序：毒舌电影';
      expect(importService.isRuleCommand(text), isTrue);
      expect(importService.extractRuleTitlePreview(text), '毒舌电影');
      expect(importService.getRuleKindBadge(text), '云剪切板 6');
    });

    test('2. 云5oooole (cmd.im) 识别与标题提取', () {
      const text = '云5oooole/xxxxxx/k9Lm2\n小程序：枫叶影院';
      expect(importService.isRuleCommand(text), isTrue);
      expect(importService.extractRuleTitlePreview(text), '枫叶影院');
      expect(importService.getRuleKindBadge(text), '云剪切板 5');
    });

    test('3. 云2oooole (NetCut / TextDB) 识别', () {
      const text = '云2oooole/xxxxxx/78901';
      expect(importService.isRuleCommand(text), isTrue);
      expect(importService.getRuleKindBadge(text), '云剪切板 2');
    });

    test('4. 海阔官方标准口令 ￥home_rule_v2￥ 识别与标题提取', () {
      const text = '海阔视界规则分享，当前分享的是：小程序【毒舌电影】￥home_rule_v2￥base64://@毒舌电影@eyJ0aXRsZSI6InhpYW8ifQ==';
      expect(importService.isRuleCommand(text), isTrue);
      expect(importService.extractRuleTitlePreview(text), '毒舌电影');
      expect(importService.getRuleKindBadge(text), '标准小程序 V2');
    });

    test('5. 规则接口扩展口令 @import= 识别', () {
      const text = r'聚阅接口@import=js:$.require("jy")';
      expect(importService.isRuleCommand(text), isTrue);
      expect(importService.getRuleKindBadge(text), '扩展接口口令');
    });

    test('6. 原生 JSON 规则识别', () {
      const jsonText = '{"title": "全看网", "author": "AI", "find_rule": "js: setResult([])"}';
      expect(importService.isRuleCommand(jsonText), isTrue);
      expect(importService.extractRuleTitlePreview(jsonText), '全看网');
      expect(importService.getRuleKindBadge(jsonText), 'JSON 规则');
    });

    test('7. 普通无关文本与普通网址必须静默忽略 (零误报)', () {
      expect(importService.isRuleCommand(''), isFalse);
      expect(importService.isRuleCommand('这是一条普通的微信聊天记录'), isFalse);
      expect(importService.isRuleCommand('https://www.baidu.com'), isFalse);
      expect(importService.isRuleCommand('hello world 12345'), isFalse);
    });
  });

  group('RuleClipboardDetector Deduplication & Anti-spam Guards', () {
    setUp(() {
      RuleClipboardDetector.instance.resetHistory();
    });

    test('导出防自激守卫：自己复制的口令被 markAsExported 后，自动检测必须静默跳过', () async {
      const exportedCmd = '云6oooole/xxxxxx/fewbvr2d6gbuocxg\n小程序：毒舌电影';
      
      // 模拟剪贴板写入该口令
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': exportedCmd};
        }
        return null;
      });

      // 1. 模拟未标记前检测，能够成功嗅探
      final before = await RuleClipboardDetector.instance.detect();
      expect(before, isNotNull);
      expect(before!.title, '毒舌电影');

      // 2. 模拟导出动作标记
      RuleClipboardDetector.instance.markAsExported(exportedCmd);

      // 3. 再次检测时由于在 exported 列表中，必须返回 null (零骚扰)
      final after = await RuleClipboardDetector.instance.detect();
      expect(after, isNull, reason: '刚导出的口令不能自我重复弹窗');
    });

    test('开关控制：当用户在设置中关闭 autoDetectClipboard 时，必须直接跳过', () async {
      const cmd = '云6oooole/xxxxxx/fewbvr2d6gbuocxg\n小程序：毒舌电影';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': cmd};
        }
        return null;
      });

      // 临时关掉设置
      await AppSettings.instance.setAutoDetectClipboard(false);
      final res = await RuleClipboardDetector.instance.detect();
      expect(res, isNull);

      // 重新打开设置
      await AppSettings.instance.setAutoDetectClipboard(true);
      final resOpen = await RuleClipboardDetector.instance.detect();
      expect(resOpen, isNotNull);
      expect(resOpen!.title, '毒舌电影');
    });
  });
}
