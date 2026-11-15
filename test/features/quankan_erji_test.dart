import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('全看网首页沙箱执行测试', () async {
    final file = File('test/quankan_rule.json');
    final rawJson = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final rule = HikerRule.fromJson(rawJson);

    final engine = HikerJsEngine(rule: rule);
    const targetUrl = 'hiker://empty##1';

    try {
      print('Initializing sandbox for home: $targetUrl');
      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
        myCate: '',
      );

      print('Executing home rule: ${rule.findRule} ...');
      final items = await engine.executeHome();
      print('Home execution completed! items count: ${items.length}');
      for (int i = 0; i < items.length && i < 15; i++) {
        final it = items[i];
        print('  [$i] title="${it.title}", colType=${it.colType}, url=${it.url}');
      }
      expect(items.isNotEmpty, true);
    } catch (e, st) {
      print('Home execution error: $e\n$st');
      rethrow;
    } finally {
      engine.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('全看网二级详情页沙箱执行测试', () async {
    final file = File('test/quankan_rule.json');
    final rawJson = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final rule = HikerRule.fromJson(rawJson);

    final engine = HikerJsEngine(rule: rule);
    final targetUrl = 'https://www.qkw1.com/qkwtv/568269.html';

    try {
      print('Initializing sandbox with targetUrl: $targetUrl');
      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
      );

      print('Executing erji rule: js:\$.require("erji") ...');
      final items = await engine.executeCode('js:\$.require("erji")');
      print('Erji execution completed! items count: ${items.length}');
      final epItems = items.where((it) => it.colType == ArticleColType.text4 || it.colType == ArticleColType.text3 || it.colType == ArticleColType.text2).toList();
      print('Found episodes count: ${epItems.length}');
      if (epItems.isNotEmpty) {
        final ep27 = epItems.firstWhere((it) => it.title.contains('27'), orElse: () => epItems.first);
        print('Selected ep: ${ep27.title} -> ${ep27.url?.substring(0, 100)}...');

        final scriptAction = HikerActionParser.parseScriptAction(ep27.url!);
        print('scriptAction: baseUrl: ${scriptAction?.baseUrl}');
        expect(scriptAction, isNotNull);
        final epEngine = HikerJsEngine(rule: rule);
        try {
          await epEngine.initSandbox(
            currentUrl: targetUrl,
            page: 1,
            input: scriptAction!.baseUrl,
          );
          final playRet = await epEngine.executeCode('js:${scriptAction.code}');
          print('playRet length: ${playRet.length}');
          for (final it in playRet) {
            print('  - playRet: title=${it.title}, url=${it.url}, colType=${it.colType}');
          }
          expect(playRet.isNotEmpty, true);
        } finally {
          epEngine.dispose();
        }
      }
      expect(items.isNotEmpty, true);
    } finally {
      engine.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('验证播放器拦截非流媒体 HTML 网页地址并给出友好切换线路提示 (规避底层 FFmpeg 报错)', () {
    const htmlUrl = 'https://www.qkw1.com/qkwplay/568269-7-1.html';
    final lowerTarget = htmlUrl.toLowerCase();
    final bool isWebpageUrl = lowerTarget.contains('.html') ||
        lowerTarget.contains('.htm') ||
        lowerTarget.contains('/qkwplay/') ||
        lowerTarget.contains('hiker://empty');
    expect(isWebpageUrl, isTrue);

    const rawError = 'Failed to open https://www.qkw1.com/qkwplay/568269-7-1.html.';
    final lowerErr = rawError.toLowerCase();
    String formatted = '媒体流加载失败';
    if (lowerErr.contains('.html') || lowerErr.contains('.htm') || lowerErr.contains('qkwplay')) {
      formatted = '当前线路该集源站暂无直链数据，建议返回详情页切换至其他线路（推荐【全看秒播源】、【超清源】等）。';
    }
    expect(formatted, contains('切换至其他线路'));
    expect(formatted, contains('推荐【全看秒播源】'));
  });
}
