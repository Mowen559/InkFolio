import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/market/rule_clipboard_detector.dart';
import 'package:deepcloud_mobile/core/market/rule_repo_auto_registrar.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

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
      const text =
          '海阔视界规则分享，当前分享的是：小程序【毒舌电影】￥home_rule_v2￥base64://@毒舌电影@eyJ0aXRsZSI6InhpYW8ifQ==';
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
      const jsonText =
          '{"title": "全看网", "author": "AI", "find_rule": "js: setResult([])"}';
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

    test('8. 货币价格清单、开发日志堆栈、普通代码/JSON、普通CDN/文档URL 与 apidb 路径绝不误判', () {
      // 跨行价格清单 / 货币符号
      expect(
          importService.isRuleCommand('¥100\n¥200\n¥300\n¥400\n¥500'), isFalse);
      expect(importService.isRuleCommand('￥50 ￥100 ￥150 ￥200 ￥250'), isFalse);
      expect(importService.isRuleCommand('合计：¥99，优惠：¥20'), isFalse);

      // 开发日志与异常堆栈
      expect(
          importService
              .isRuleCommand('[HK Trace] url=hiker://empty @import=js:test()'),
          isFalse);
      expect(
          importService.isRuleCommand(
              '#0      RuleClipboardDetector.detect (package:deepcloud_mobile/core/market/rule_clipboard_detector.dart:71:12)'),
          isFalse);
      expect(
          importService.isRuleCommand(
              'TypeError: Cannot read properties of undefined\n    at Object.<anonymous> (index.js:12:5)'),
          isFalse);
      expect(
          importService.isRuleCommand(
              'flutter test test/features/clipboard_detection_test.dart'),
          isFalse);

      // 代码/文档中的 @import= 与普通 JSON / 多对象代码块
      expect(
          importService
              .isRuleCommand('window.open("@import=js:doSomething();");'),
          isFalse);
      expect(
          importService.isRuleCommand(
              '// 注释说明 @import=js:foo()\n/* @import=js:bar() */'),
          isFalse);
      expect(
          importService.isRuleCommand(
              '{"title": "项目说明", "name": "deepcloud", "url": "https://example.com"}'),
          isFalse);
      expect(
        importService.isRuleCommand(
          '{\n'
          '  "title": "列表",\n'
          '  "items": [\n'
          '    {"name": "a", "url": "https://a.com"},\n'
          '    {"name": "b", "url": "https://b.com"},\n'
          '    {"name": "c", "url": "https://c.com"},\n'
          '    {"name": "d", "url": "https://d.com"}\n'
          '  ]\n'
          '}',
        ),
        isFalse,
      );

      // 普通 GitHub/CDN/JSON/规则文档 URL 与本地路径
      expect(
          importService.isRuleCommand(
              'https://raw.githubusercontent.com/org/repo/main/README.md'),
          isFalse);
      expect(
          importService.isRuleCommand(
              'https://cdn.jsdelivr.net/npm/vue@3/dist/vue.global.js'),
          isFalse);
      expect(importService.isRuleCommand('https://example.com/package.json'),
          isFalse);
      expect(
          importService.isRuleCommand(
              'https://eslint.org/docs/latest/rules/no-unused-vars'),
          isFalse);
      expect(
          importService.isRuleCommand(
              'src/apidb/schema.sql\ndocs/apidb/v1\nlib/apidb/a\ntest/apidb/b'),
          isFalse);
      expect(importService.isRuleCommand('https://cmd.im/ 说明文档'), isFalse);
    });

    test('9. RuleClipboardDetector 对伪造或损坏的纯本地口令做解码预校验且不弹窗', () async {
      for (final badClip in [
        '¥100\n¥200\n¥300\n¥400',
        'rule://not_valid_base64_payload',
        '￥home_rule_v2￥base64://@坏口令@!!!BROKEN!!!',
        '{"title":"普通文章","author":"Alice"}',
      ]) {
        RuleClipboardDetector.instance.resetHistory();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform,
                (MethodCall call) async {
          if (call.method == 'Clipboard.getData') {
            return {'text': badClip};
          }
          return null;
        });
        await AppSettings.instance.setAutoDetectClipboard(true);
        final detected = await RuleClipboardDetector.instance.detect();
        expect(detected, isNull, reason: '不应误弹窗: $badClip');
      }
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
          .setMockMethodCallHandler(SystemChannels.platform,
              (MethodCall call) async {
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
          .setMockMethodCallHandler(SystemChannels.platform,
              (MethodCall call) async {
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

    test('全局剪贴板检测识别房间口令并尊重 autoDetectClipboard 开关', () async {
      const inviteText = '一起听看房间口令：AB12CD';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform,
              (MethodCall call) async {
        if (call.method == 'Clipboard.getData') return {'text': inviteText};
        return null;
      });

      await AppSettings.instance.setAutoDetectClipboard(false);
      expect(await RuleClipboardDetector.instance.detect(), isNull);

      await AppSettings.instance.setAutoDetectClipboard(true);
      final detected = await RuleClipboardDetector.instance.detect();
      expect(detected?.togetherInvite?.inviteCode, 'AB12CD');
      expect(detected?.kindBadge, '一起听看口令');
    });

    testWidgets('剪贴板房间口令必须等用户确认后才加入', (tester) async {
      const inviteText = '一起听看房间口令：AB12CD';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform,
              (MethodCall call) async {
        if (call.method == 'Clipboard.getData') return {'text': inviteText};
        return null;
      });
      await AppSettings.instance.setAutoDetectClipboard(true);
      final detector = RuleClipboardDetector.instance;
      detector.resetHistory();
      String? joinedCode;
      detector.debugJoinTogetherInviteOverride = (code) async {
        joinedCode = code;
        return true;
      };
      addTearDown(() => detector.debugJoinTogetherInviteOverride = null);

      late BuildContext context;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (value) {
          context = value;
          return const Scaffold(body: SizedBox.shrink());
        }),
      ));
      final prompt = detector.checkAndPrompt(context);
      await tester.pumpAndSettle();

      expect(find.text('加入一起听看房间'), findsOneWidget);
      expect(joinedCode, isNull);
      await tester.tap(find.text('加入房间'));
      await tester.pumpAndSettle();
      await prompt;
      expect(joinedCode, 'AB12CD');
    });
  });

  group('规则仓库识别与自动入源测试', () {
    setUp(() {
      RuleClipboardDetector.instance.resetHistory();
      RuleRepoAutoRegistrar.testTextFetcher = null;
    });

    test(
        'RuleCommandClassifier 与 RuleRepoAutoRegistrar 准确识别 rules-index.json 与仓库 JSON 载荷',
        () {
      const repoUrl =
          'https://fastly.jsdelivr.net/gh/example/my-rules@main/rules-index.json';
      expect(RuleImportService.instance.isRuleCommand(repoUrl), isTrue);
      expect(RuleImportService.instance.getRuleKindBadge(repoUrl), '规则仓库');
      expect(RuleImportService.instance.extractRuleTitlePreview(repoUrl),
          'example/my-rules');

      final indexJson = jsonEncode({
        'name': '社区自建规则库',
        'rules': [
          {
            'id': 'app1',
            'title': '生活需要音乐',
            'ruleUrl': 'https://example.com/app1.json'
          },
        ],
      });
      final detected = RuleRepoAutoRegistrar.detectRepoMetadataFromJson(
        indexJson,
        sourceUrl: repoUrl,
      );
      expect(detected, isNotNull);
      expect(detected!.name, '社区自建规则库');
      expect(detected.ruleCount, 1);

      final singleRuleJson = jsonEncode({
        'title': '单条完整规则',
        'find_rule': 'js: setResult([])',
        'rules': [
          {'title': '子条目', 'url': 'https://example.com/list'},
        ],
      });
      expect(
        RuleRepoAutoRegistrar.detectRepoMetadataFromJson(
          singleRuleJson,
          sourceUrl: 'https://example.com/single.json',
        ),
        isNull,
      );
    });

    testWidgets('剪贴板检测到规则仓库后自动添加到规则仓库源，不再弹窗误导入为本地小程序', (tester) async {
      final db = await tester.runAsync(() async {
        final d = await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
            version: 9,
            onCreate: DatabaseSchemaMigrator.createDB,
            onOpen: DatabaseSchemaMigrator.onOpen,
          ),
        );
        AppDatabase.instance.setDatabaseForTesting(d);
        return d;
      });
      addTearDown(() async {
        RuleRepoAutoRegistrar.testTextFetcher = null;
        await tester.runAsync(() async {
          await MarketService.instance.setSubscriptionUrl(null);
          AppDatabase.instance.setDatabaseForTesting(null);
          await db!.close();
        });
      });

      const repoUrl =
          'https://fastly.jsdelivr.net/gh/example/my-rules@main/rules-index.json';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform,
              (MethodCall call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': repoUrl};
        }
        return null;
      });

      RuleRepoAutoRegistrar.testTextFetcher = (_) async => jsonEncode({
            'name': '示例测试仓库',
            'rules': [
              {
                'id': 'demo1',
                'title': '音乐应用',
                'ruleUrl': 'https://example.com/demo1.json'
              },
              {
                'id': 'demo2',
                'title': '资讯应用',
                'ruleUrl': 'https://example.com/demo2.json'
              },
            ],
          });

      late BuildContext hostContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                hostContext = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await AppSettings.instance.setAutoDetectClipboard(true);
        await RuleClipboardDetector.instance.checkAndPrompt(hostContext);
      });
      await tester.pumpAndSettle();

      // 绝不弹出普通小程序分组导入对话框
      expect(find.text('检测到规则口令'), findsNothing);
      // 底部弹出自动入源提示
      expect(find.textContaining('已识别规则仓库「示例测试仓库」（含 2 条规则）并自动添加到规则仓库源'),
          findsOneWidget);

      final sources =
          await tester.runAsync(() => AppDatabase.instance.getRuleSources());
      expect(sources!.length, 1);
      expect(sources.first.name, '示例测试仓库');
      expect(sources.first.url, repoUrl);
      expect(sources.first.isActive, isTrue);

      final localRules =
          await tester.runAsync(() => AppDatabase.instance.getAllRules());
      expect(localRules, isEmpty);

      // 测试 parseAndImport 对任意返回索引载荷的 URL 也自动入源
      final res =
          await tester.runAsync(() => RuleImportService.instance.parseAndImport(
                'https://custom-host.example/catalog.json',
              ));
      expect(res!.success, isTrue);
      expect(res.rules, isEmpty);
      final sourcesAfter =
          await tester.runAsync(() => AppDatabase.instance.getRuleSources());
      expect(sourcesAfter!.length, 2);
      expect(
          sourcesAfter
              .any((s) => s.url == 'https://custom-host.example/catalog.json'),
          isTrue);
    });
  });
}
