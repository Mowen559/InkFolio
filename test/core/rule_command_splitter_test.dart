import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/import/rule_command_classifier.dart';
import 'package:deepcloud_mobile/core/market/rule_command_splitter.dart';

void main() {
  group('RuleCommandSplitter 多口令拆分回归测试', () {
    test('云口令与「小程序：名称」之间隔有空行时正确配对为 3 条，且不产生第 4 条幻影文本', () {
      const sample = '''
云6oooole/xxxxxx/fbeehiaxeh29bpcc

小程序：规则生成器Pro


云6oooole/xxxxxx/9dj0vxdobwhe4mjo

小程序：书签UI


云6oooole/xxxxxx/ajnbfkquytt3vjqt

小程序：嗅觉提取
''';
      final units = RuleCommandSplitter.splitCommandUnits(sample);
      expect(units.length, equals(3));

      final previews = RuleCommandClassifier.extractBatchTitlePreviews(sample);
      expect(previews, equals(['规则生成器Pro', '书签UI', '嗅觉提取']));
      expect(RuleCommandClassifier.getRuleKindBadge(sample), equals('批量口令 (3条)'));
    });

    test('末尾附带无载荷纯说明文字时不会误拆出多余口令单元', () {
      const sample = '''
云6oooole/xxxxxx/fbeehiaxeh29bpcc
云6oooole/xxxxxx/9dj0vxdobwhe4mjo

小程序：这是额外的纯文本备注没有口令
''';
      final units = RuleCommandSplitter.splitCommandUnits(sample);
      expect(units.length, equals(2));
    });
  });
}
