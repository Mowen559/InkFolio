import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('测试全看网所有 9 条线路的第1集能否成功解析出 m3u8 直链', () async {
    final file = File('test/quankan_rule.json');
    final rawJson = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final rule = HikerRule.fromJson(rawJson);

    final lineNames = [
      '樱樱秒播源 (0)',
      '全看秒播源 (1)',
      '球超清源 (2)',
      'JP超清源 (3)',
      'KK超清源 (4)',
      'QKW高清源 (5)',
      'YZ超清源 (6)',
      'BF高清源 (7)',
      'LZ超清源 (8)',
    ];

    const targetUrl = 'https://www.qkw1.com/qkwtv/568269.html';

    for (int i = 0; i < lineNames.length; i++) {
      final lineIdx = '$i';
      final lineName = lineNames[i];
      print('\n==========================================');
      print('>>> 正在测试线路 $lineIdx: $lineName ...');

      final engine = HikerJsEngine(rule: rule);
      try {
        await engine.initSandbox(
          currentUrl: targetUrl,
          page: 1,
          input: targetUrl,
        );

        await engine.executeCode('js:putMyVar("qkw_line", "$lineIdx");');
        final items = await engine.executeCode('js:\$.require("erji")');
        final epItems = items.where((it) => it.colType == ArticleColType.text4 || it.colType == ArticleColType.text3 || it.colType == ArticleColType.text2).toList();
        print('  选集数量: ${epItems.length}');
        if (epItems.isEmpty) {
          print('  [FAIL] 选集列表为空');
          continue;
        }

        final ep1 = epItems.first;
        final rawEpUrl = ep1.url ?? '';
        final scriptAction = HikerActionParser.parseScriptAction(rawEpUrl);
        if (scriptAction == null) {
          print('  非脚本直链: $rawEpUrl');
          continue;
        }

        final epEngine = HikerJsEngine(rule: rule);
        try {
          await epEngine.initSandbox(
            currentUrl: targetUrl,
            page: 1,
            input: scriptAction.baseUrl,
          );
          final playRet = await epEngine.executeCode('js:${scriptAction.code}');
          if (playRet.isNotEmpty) {
            final resUrl = playRet.first.url ?? '';
            final isRealStream = resUrl.contains('.m3u8') || resUrl.contains('.mp4') || resUrl.contains('/hls/');
            print('  --> 解析结果: $resUrl (是否真实视频直链: $isRealStream)');
          } else {
            print('  --> 解析结果为空');
          }
        } finally {
          epEngine.dispose();
        }
      } catch (e) {
        print('  [ERROR]: $e');
      } finally {
        engine.dispose();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
