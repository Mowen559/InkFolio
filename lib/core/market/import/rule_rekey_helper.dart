import 'dart:convert';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';

/// 规则导入/复制重命名与稳定唯一 ID 重签辅助器
class RuleRekeyHelper {
  RuleRekeyHelper._();

  static Future<String> suggestUniqueTitle(String rawTitle) async {
    final base = rawTitle.trim().isEmpty ? '未命名规则' : rawTitle.trim();
    for (var i = 1; i <= 200; i++) {
      final candidate = i == 1 ? base : '$base ($i)';
      if (await AppDatabase.instance.getRuleByTitle(candidate) == null) return candidate;
    }
    return '$base (${DateTime.now().millisecondsSinceEpoch})';
  }

  static Future<String?> validateNewRuleTitle(String title) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return '规则名称不能为空';
    if (cleanTitle == '未命名规则') return '请填写有效的规则名称';
    if (await AppDatabase.instance.getRuleByTitle(cleanTitle) != null) {
      return '规则名称「$cleanTitle」已存在，请修改名称';
    }
    return null;
  }

  static Future<String> resolveUniqueRuleId(String cleanTitle) async {
    final baseId = HikerRule.generateStableId(cleanTitle);
    if (await AppDatabase.instance.getRuleById(baseId) == null) return baseId;
    for (var i = 2; i <= 999; i++) {
      final candidate = '${baseId}_$i';
      if (await AppDatabase.instance.getRuleById(candidate) == null) return candidate;
    }
    return '${baseId}_${DateTime.now().microsecondsSinceEpoch}';
  }

  static Future<HikerRule> rekeyRuleForNewTitle(HikerRule rule, String rawTitle) async {
    final cleanTitle = rawTitle.trim();
    final newId = await resolveUniqueRuleId(cleanTitle);
    var sourceJson = rule.sourceJson;
    if (sourceJson != null && sourceJson.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(sourceJson);
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          var changed = false;
          for (final key in const ['title', 'rule_name', 'name', 'ruleName']) {
            if (map.containsKey(key)) { map[key] = cleanTitle; changed = true; }
          }
          for (final key in const ['id', 'rule_id', 'ruleId']) {
            if (map.containsKey(key)) { map[key] = newId; changed = true; }
          }
          if (map['app'] is Map) {
            final app = Map<String, dynamic>.from(map['app'] as Map);
            if (app.containsKey('name')) { app['name'] = cleanTitle; map['app'] = app; changed = true; }
          }
          if (changed) sourceJson = jsonEncode(map);
        }
      } catch (_) {}
    }
    return rule.copyWith(id: newId, title: cleanTitle, sourceJson: sourceJson);
  }
}
