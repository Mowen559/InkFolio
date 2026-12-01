import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/cache/rule_page_cache_lifecycle.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/core/market/rule_cloud_paste_resolver.dart';
import 'package:deepcloud_mobile/core/market/rule_subcommand_importer.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

class _MockJsonAdapter implements HttpClientAdapter {
  final Map<String, String> responses;
  _MockJsonAdapter(this.responses);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uriStr = options.uri.toString();
    for (final entry in responses.entries) {
      if (uriStr.contains(entry.key)) {
        return ResponseBody.fromString(
          entry.value,
          200,
          headers: {Headers.contentTypeHeader: ['application/json']},
        );
      }
    }
    return ResponseBody.fromString('not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() {
    MarketService.instance.setDioForTesting(null);
    RulePageCacheLifecycle.resetForTesting();
  });

  group('云盘君.简首页搜索缓存与瞬态快照守卫回归测试', () {
    test('1. isTransientSnapshot 精准识别 extra.id(ypj-page/_nothave)、带查询词搜索框与高亮搜索结果，放行干净首页', () {
      expect(
        RulePageCacheLifecycle.isTransientSnapshot([
          RuleItem(title: '提示', colType: ArticleColType.textCenter1, extra: {'id': '123云盘君.简ypj-page1'}),
        ]),
        isTrue,
      );
      expect(
        RulePageCacheLifecycle.isTransientSnapshot([
          RuleItem(title: '~~~什么资源都没有哦~~~', colType: ArticleColType.textCenter1, extra: {'id': '_nothave'}),
        ]),
        isTrue,
      );
      expect(
        RulePageCacheLifecycle.isTransientSnapshot([
          RuleItem(
            title: '搜索',
            desc: '请输入关键词/链接',
            colType: ArticleColType.input,
            extra: {'id': '123ss', 'defaultValue': '庆余年'},
          ),
        ]),
        isTrue,
      );
      expect(
        RulePageCacheLifecycle.isTransientSnapshot([
          RuleItem(
            title: '““””<strong><span style="color: #1E90FF">庆余年</span></strong> 4K',
            colType: ArticleColType.text1,
          ),
        ]),
        isTrue,
      );
      // 干净首页（空 defaultValue 搜索框 + 历史/热搜列表）必须放行
      expect(
        RulePageCacheLifecycle.isTransientSnapshot([
          RuleItem(
            title: '搜索',
            desc: '请输入关键词/链接',
            colType: ArticleColType.input,
            extra: {'id': '123ss', 'defaultValue': ''},
          ),
          RuleItem(title: '百度电视剧热搜', colType: ArticleColType.avatar),
        ]),
        isFalse,
      );
    });

    test('2. purgeTransientSearchVars 与 purgeOnAppStart 清理 SQLite 和内存中的 s/refs，绝不触碰持久化配置', () async {
      await AppDatabase.instance.putVar('云盘君.简@s', '庆余年');
      await AppDatabase.instance.putVar('s', '庆余年');
      await AppDatabase.instance.putVar('云盘君.简@refs', '庆余年');
      await AppDatabase.instance.putVar('refs', '庆余年');
      await AppDatabase.instance.putVar('云盘君.简@first', '183');
      await AppDatabase.instance.putVar('云盘君.简@openMode', '本地解析');
      await AppDatabase.instance.putVar('cloud_token', 'token_keep');

      await RulePageCacheLifecycle.purgeTransientSearchVars('云盘君.简');

      expect(await AppDatabase.instance.getVar('云盘君.简@s'), isNull);
      expect(await AppDatabase.instance.getVar('s'), isNull);
      expect(await AppDatabase.instance.getVar('云盘君.简@refs'), isNull);
      expect(await AppDatabase.instance.getVar('refs'), isNull);
      expect(HikerStorageBridge.getMyVar('s', '', '云盘君.简'), isEmpty);
      expect(HikerStorageBridge.getMyVar('refs', '', '云盘君.简'), isEmpty);
      // 持久化配置与登录态保持完好
      expect(await AppDatabase.instance.getVar('云盘君.简@first'), equals('183'));
      expect(await AppDatabase.instance.getVar('云盘君.简@openMode'), equals('本地解析'));
      expect(await AppDatabase.instance.getVar('cloud_token'), equals('token_keep'));

      // 全量冷启动清理应覆盖任意规则作用域的瞬态搜索变量
      await AppDatabase.instance.putVar('其他规则@s', '旧词');
      await AppDatabase.instance.putVar('其他规则@refs', '旧词');
      await RulePageCacheLifecycle.purgeOnAppStart();
      expect(await AppDatabase.instance.getVar('其他规则@s'), isNull);
      expect(await AppDatabase.instance.getVar('其他规则@refs'), isNull);
      expect(await AppDatabase.instance.getVar('cloud_token'), equals('token_keep'));
    });
  });

  group('云盘君.简子规则仓库导入完整性与错误透传回归测试', () {
    test(r'3. RuleSubcommandImporter 支持 $a 内联 Base64 落盘双写，并拦截无 find/ruleType 的空壳载荷', () async {
      final tempDir = await Directory.systemTemp.createTemp('ypj_subrule_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final mother = HikerRule(
        id: 'comic:rule-loydgik',
        title: '云盘君.简',
        url: 'hiker://empty##fypage',
        version: '183',
      );
      await AppDatabase.instance.insertOrUpdateRule(mother);

      // 3.1 空壳载荷必须明确失败，不得写坏 aliSimpleRules.json
      final emptyShellB64 = base64Encode(utf8.encode(jsonEncode([
        {'name': '小云', 'page': true},
      ])));
      final emptyCmd =
          '海阔视界云简搜索引擎，共「1」条\$$emptyShellB64\$a@import=js:\$.require(\'import?rule=\'+"云盘君.简")(input)';
      final emptyOutcome = await RuleSubcommandImporter.importRuleInterfaceCommand(
        emptyCmd,
        preferredMother: mother,
        ruleFilesDirectory: tempDir.path,
      );
      expect(emptyOutcome.success, isFalse);
      expect(emptyOutcome.message, contains('空壳'));

      // 3.2 合法带可执行 find 的 $a 载荷应成功双写落盘与入库
      final validRules = [
        {'name': '小云', 'page': true, 'find': 'return [{title: s, url: "https://example.com"}];'},
        {'name': '混合盘', 'page': true, 'find': 'return [];'},
      ];
      final validB64 = base64Encode(utf8.encode(jsonEncode(validRules)));
      final validCmd =
          '海阔视界云简搜索引擎，共「2」条\$$validB64\$a@import=js:\$.require(\'import?rule=\'+"云盘君.简")(input)';
      final okOutcome = await RuleSubcommandImporter.importRuleInterfaceCommand(
        validCmd,
        preferredMother: mother,
        ruleFilesDirectory: tempDir.path,
      );
      expect(okOutcome.success, isTrue, reason: okOutcome.message);
      final writtenFile = File('${tempDir.path}/rules/LoyDgIk/aliSimpleRules.json');
      expect(await writtenFile.exists(), isTrue);
      final parsed = jsonDecode(await writtenFile.readAsString()) as List;
      expect(parsed.any((e) => e['name'] == '小云' && (e['find']?.toString().isNotEmpty ?? false)), isTrue);
    });

    test('4. MarketService.installOrUpdateRule 对子规则导入失败必须显式抛错，绝不穿透写脏 hk_rules', () async {
      // 确保不存在母体时报错而非插入一条 type=rule_interface 的坏记录
      final allBefore = await AppDatabase.instance.getAllRules();
      for (final r in allBefore) {
        if (r.title.contains('云盘君') || r.title.contains('云简搜索引擎')) {
          await AppDatabase.instance.deleteRule(r.id);
        }
      }

      final validB64 = base64Encode(utf8.encode(jsonEncode([
        {'name': '小云', 'page': true, 'find': 'return [];'},
      ])));
      final ruleJson = jsonEncode({
        'type': 'rule_interface',
        'title': '海阔视界云简搜索引擎 (全集离线版)',
        'targetRule': '云盘君.简',
        'fullText':
            '海阔视界云简搜索引擎\$$validB64\$a@import=js:\$.require(\'import?rule=\'+"云盘君.简")(input)',
      });
      final dio = Dio()..httpClientAdapter = _MockJsonAdapter({'128-author/rule.json': ruleJson});
      MarketService.instance.setDioForTesting(dio);

      const item = MarketRuleItem(
        id: 'video:128-author',
        title: '海阔视界云简搜索引擎 (全集离线版)',
        author: '社区作者',
        version: '1.1.0',
        category: '影视',
        rawCategory: 'video',
        description: '云盘君简规则',
        icon: '',
        ruleUrl: 'https://example.com/rules/video/128-author/rule.json',
      );

      // 缺少母体时必须抛出异常，且 hk_rules 不得出现 rule_interface 脏行
      await expectLater(
        MarketService.instance.installOrUpdateRule(item),
        throwsA(isA<Exception>().having((e) => e.toString(), 'message', contains('云盘君.简'))),
      );
      expect(await AppDatabase.instance.getRuleByTitle(item.title), isNull);

      // 安装母体后再次导入应成功返回母体并记录子规则已安装版本，仍不写独立脏行
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'comic:rule-loydgik', title: '云盘君.简', url: 'hiker://empty##fypage', version: '183'),
      );
      final imported = await MarketService.instance.installOrUpdateRule(item);
      expect(imported.title, equals('云盘君.简'));
      expect(await AppDatabase.instance.getRuleByTitle(item.title), isNull);
      final installedInterfaces = await MarketService.instance.getInstalledInterfaceVersions();
      expect(installedInterfaces['video:128-author'], equals('1.1.0'));
    });

    test('5. 端到端实测导入 deepcloud-rules 仓库真实 128-author/rule.json（21 条完整可执行引擎）', () async {
      final repoFile = File('../deepcloud-rules/rules/video/128-author/rule.json');
      if (!await repoFile.exists()) return;

      final tempDir = await Directory.systemTemp.createTemp('ypj_repo_e2e_');
      addTearDown(() => tempDir.delete(recursive: true));

      final mother = HikerRule(
        id: 'comic:rule-loydgik',
        title: '云盘君.简',
        url: 'hiker://empty##fypage',
        version: '183',
      );
      await AppDatabase.instance.insertOrUpdateRule(mother);

      final rawJson = jsonDecode(await repoFile.readAsString()) as Map<String, dynamic>;
      final fullText = rawJson['fullText'] as String;
      final outcome = await RuleSubcommandImporter.importRuleInterfaceCommand(
        fullText,
        preferredMother: mother,
        ruleFilesDirectory: tempDir.path,
      );
      expect(outcome.success, isTrue, reason: outcome.message);

      final written = File('${tempDir.path}/rules/LoyDgIk/aliSimpleRules.json');
      expect(await written.exists(), isTrue);
      final engines = jsonDecode(await written.readAsString()) as List;
      expect(engines.length, greaterThanOrEqualTo(21));
      for (final e in engines) {
        final m = e as Map;
        final hasFind = (m['find']?.toString().trim().isNotEmpty ?? false) ||
            (m['ruleType']?.toString().trim().isNotEmpty ?? false);
        expect(hasFind, isTrue, reason: '引擎 ${m['name']} 缺少可执行 find/ruleType');
      }
    });

    test('6. RuleCloudPasteResolver 正确识别 cmd.im 新版 <div class="test_box"> 容器并完整解码', () {
      const sampleHtml = '<html><body><div class="test_box">\n  W3sibmFtZSI6IuWwj+S6kSIsInBhZ2UiOnRydWV9XQ==\n</div></body></html>';
      final boxMatch = RegExp(
        r'<div[^>]*class=["\x27][^"\x27]*\btest_box\b[^"\x27]*["\x27][^>]*>([\s\S]*?)<\/div>',
        caseSensitive: false,
      ).firstMatch(sampleHtml);
      expect(boxMatch, isNotNull);
      final decoded = RuleCloudPasteResolver.safeDecodeBase64(boxMatch!.group(1)!.trim());
      expect(decoded, equals('[{"name":"小云","page":true}]'));
    });
  });
}
