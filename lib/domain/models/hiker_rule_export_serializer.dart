import 'dart:convert';
import 'rule.dart';

/// 海阔规则标准导出序列化器 (HikerRuleExportSerializer)
///
/// 统一用于：
/// 1. 规则云/口令分享 (`RuleShareService.sanitizeRuleForExport`)；
/// 2. 虚拟协议反射 (`hiker://home`、`hiker://home@<title>`、`rule://<title>`)；
/// 3. JS 沙箱跨规则探针 (`__native_getRuleByTitle`)。
class HikerRuleExportSerializer {
  HikerRuleExportSerializer._();

  static const List<String> _internalFields = [
    'id',
    'rule_id',
    'source_hash',
    'source_kind',
    'imported_at',
    'is_deleted',
    'deleted_at',
    'create_time',
    'update_time',
    'ext',
    'dependent',
    'group_lpcolumn',
    '_ruleObj',
    'lastusetime',
  ];

  /// 清洗并归一化规则为标准海阔视界导入/分享 JSON 结构
  static Map<String, dynamic> sanitize(HikerRule rule) {
    final map = Map<String, dynamic>.from(rule.toMap());
    for (final f in _internalFields) {
      map.remove(f);
    }
    if (!rule.isDeepApp) {
      map.remove('source_json');
    }

    if (map['rule_group'] != null && map['group'] == null) {
      map['group'] = map['rule_group'];
    }
    map.remove('rule_group');

    if (map['prerule'] != null && map['preRule'] == null) {
      map['preRule'] = map['prerule'];
    }
    map.remove('prerule');
    map.remove('pre_rule');

    if (map['search_find'] != null && map['searchFind'] == null) {
      map['searchFind'] = map['search_find'];
    }
    map.remove('search_find');

    if (map['detail_find'] != null && map['detail_find_rule'] == null) {
      map['detail_find_rule'] = map['detail_find'];
    }
    map.remove('detail_find');

    if (map['sdetail_find'] != null && map['sdetail_find_rule'] == null) {
      map['sdetail_find_rule'] = map['sdetail_find'];
    }
    map.remove('sdetail_find');

    final rawVerStr = rule.version.trim().replaceFirst(RegExp(r'^[vV]'), '');
    map['version'] = int.tryParse(rawVerStr) ?? 0;

    if (map['pages'] != null && map['pages'] is! String) {
      try {
        map['pages'] = jsonEncode(map['pages']);
      } catch (_) {
        map['pages'] = '[]';
      }
    }

    return map;
  }

  /// 序列化为标准 JSON 字符串
  static String encode(HikerRule rule) => jsonEncode(sanitize(rule));
}
