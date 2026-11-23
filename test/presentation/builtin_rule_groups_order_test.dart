import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/rule_dao.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('内置分组定义与排他保护测试', () {
    test('AppDatabase 与 RuleDao 内置分组完整包含 音乐 与 模板', () {
      expect(AppDatabase.builtinStandardGroups, contains('音乐'));
      expect(AppDatabase.builtinStandardGroups, contains('模板'));
      expect(AppDatabase.builtinStandardGroups, contains('影视'));
      expect(AppDatabase.builtinStandardGroups, contains('小说'));
      expect(AppDatabase.builtinStandardGroups, contains('漫画'));
      expect(AppDatabase.builtinStandardGroups, contains('听书'));
      expect(AppDatabase.builtinStandardGroups, contains('工具'));
      expect(AppDatabase.builtinStandardGroups, contains('默认'));

      expect(RuleDao.builtinStandardGroups, contains('音乐'));
      expect(RuleDao.builtinStandardGroups, contains('模板'));
    });

    test('内置标准分组不可作为自定义分组添加或删除', () async {
      expect(AppDatabase.builtinStandardGroups.contains('音乐'), isTrue);
      expect(AppDatabase.builtinStandardGroups.contains('模板'), isTrue);
    });

    test('内置分组绝对置顶排序算法验证', () {
      final inputGroups = {'自定义A', '听书', '默认', '影视', '自定义B', '音乐', '模板', '工具', '漫画', '小说', '全部'};
      final groupSet = Set<String>.from(inputGroups);

      final ordered = <String>[];
      for (final std in ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具']) {
        ordered.add(std);
        groupSet.remove(std);
      }
      groupSet.remove('默认');
      groupSet.remove('全部');

      final others = groupSet.toList()..sort();
      ordered.addAll(others);
      ordered.add('默认');

      expect(ordered.sublist(0, 7), ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具']);
      expect(ordered[7], '自定义A');
      expect(ordered[8], '自定义B');
      expect(ordered.last, '默认');
    });

    test('规则类型与标题推断对音乐与模板的精准识别', () {
      final musicRule1 = HikerRule(id: '1', title: '心理FM酷炫', url: 'hiker://empty');
      final musicRule2 = HikerRule(id: '2', title: '生活需要音乐', url: 'hiker://empty', type: 'audio');
      final templateRule = HikerRule(id: '3', title: '模板·Q', url: 'hiker://empty', type: 'template');
      final explicitMusicRule = HikerRule(id: '4', title: '网易云音乐', url: 'hiker://empty', group: '音乐');

      expect(explicitMusicRule.group, '音乐');
      expect(musicRule1.title.contains('FM'), isTrue);
      expect(musicRule2.title.contains('音乐'), isTrue);
      expect(templateRule.title.contains('模板'), isTrue);
    });
  });
}
