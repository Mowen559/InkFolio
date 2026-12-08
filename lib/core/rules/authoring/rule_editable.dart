import 'dart:convert';
import '../../../domain/models/rule.dart';
import '../hiker_rule_normalizer.dart';
import 'rule_content.dart';

class RuleEditable {
  static Map<String, dynamic> project(HikerRule rule) {
    if (rule.isDeepApp) return {...?RuleContent.decode(rule.sourceJson), 'group': rule.group ?? '默认'};
    return {
      ...HikerRuleNormalizer.extractSourceExtras(rule.sourceJson),
      ...HikerRuleNormalizer.toEditableJsonMap(rule, includeId: true)
    };
  }

  static HikerRule normalize(Map<String, dynamic> raw, {String? targetId}) {
    final n = HikerRuleNormalizer.normalizeFromMap(raw, existingId: targetId);
    const aliases = {
      'source_json',
      'rule_id',
      'ruleId',
      'rule_name',
      'name',
      'ruleName',
      'author_name',
      'rule_url',
      'ruleUrl',
      'home_url',
      'homeUrl',
      'colType',
      'rule_group',
      'group_lpcolumn',
      'findRule',
      'findrule',
      'home_rule',
      'homeRule',
      'searchUrl',
      'searchurl',
      'search_find',
      'searchfind',
      'searchRule',
      'search_rule',
      'detailFindRule',
      'detail_find',
      'detailFind',
      'sdetailFindRule',
      'sdetail_find',
      'prerule',
      'pre_rule',
      'preprocess',
      'page',
      'pageList'
    };
    final extras = HikerRuleNormalizer.extractSourceExtras(n.rule.sourceJson);
    for (final e in raw.entries) {
      if (!n.normalizedMap.containsKey(e.key) && !aliases.contains(e.key)) extras[e.key] = e.value;
    }
    return n.rule.copyWith(sourceJson: jsonEncode(extras));
  }

  static List<String> changes(Map<String, dynamic> input, Map<String, dynamic> output) => {
        ...input.keys,
        ...output.keys,
      }
          .where((k) =>
              RuleContent.canonical(input[k]) != RuleContent.canonical(output[k]) ||
              input.containsKey(k) != output.containsKey(k))
          .map((k) => '/${k.replaceAll('~', '~0').replaceAll('/', '~1')}')
          .toList()
        ..sort();
}
