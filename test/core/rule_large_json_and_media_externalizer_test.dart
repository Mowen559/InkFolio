import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/import/rule_large_json_isolate_helper.dart';
import 'package:deepcloud_mobile/core/market/import/rule_media_externalizer.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('RuleLargeJsonIsolateHelper 在后台 Isolate 正确解析超过 256KB 的 JSON 规则数组', () async {
    final padding = 'a' * (300 * 1024);
    final jsonStr = jsonEncode([
      {
        'title': '大规则测试',
        'url': 'https://example.com',
        'find_rule': 'js:// $padding',
      }
    ]);
    expect(RuleLargeJsonIsolateHelper.isCandidateLargeJson(jsonStr), isTrue);
    final rules = await RuleLargeJsonIsolateHelper.tryParseInBackground(jsonStr);
    expect(rules, isNotNull);
    expect(rules!.length, 1);
    expect(rules.first.title, '大规则测试');
  });

  test('RuleMediaExternalizer 自动将超过 64KB 的 Base64 图标外置落盘，并裁剪超大非 DeepApp sourceJson', () async {
    final tmpDir = await Directory.systemTemp.createTemp('dc_icon_ext_');
    try {
      final rawBytes = List<int>.filled(70 * 1024, 0x42);
      final dataUri = 'data:image/png;base64,${base64Encode(rawBytes)}';
      final hugeSource = 'x' * (600 * 1024);
      final rule = HikerRule(
        id: 'ext_rule_1',
        title: '外置图标规则',
        author: 'DeepCloud',
        version: '1',
        url: 'https://example.com',
        colType: 'movie_1',
        icon: dataUri,
        sourceJson: hugeSource,
      );

      final result = await RuleMediaExternalizer.externalizeIfNeeded(rule, iconsDirOverride: tmpDir);
      expect(result.icon, startsWith('hiker://files/icons/'));
      expect(result.icon, endsWith('.png'));
      expect(result.sourceJson, isNull);

      final fileName = result.icon!.replaceFirst('hiker://files/icons/', '');
      final writtenFile = File('${tmpDir.path}${Platform.pathSeparator}$fileName');
      expect(await writtenFile.exists(), isTrue);
      expect(await writtenFile.length(), rawBytes.length);
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });
}
