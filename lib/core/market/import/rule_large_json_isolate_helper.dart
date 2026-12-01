import 'dart:convert';
import 'dart:isolate';
import '../../../domain/models/rule.dart';

/// 大体积 JSON 规则文件后台 Isolate 解析助手
///
/// 当纯 JSON 文本超过 256KB 时，在独立后台 Isolate 中完成 `jsonDecode` 与规则模型转换，
/// 避免在 UI 主线程执行大对象树分配与反序列化导致界面掉帧或假死。
class RuleLargeJsonIsolateHelper {
  RuleLargeJsonIsolateHelper._();

  static const int isolateThresholdBytes = 256 * 1024;

  static bool isCandidateLargeJson(String rawText) {
    if (rawText.length < isolateThresholdBytes) return false;
    final trimmed = rawText.trimLeft();
    return trimmed.startsWith('{') || trimmed.startsWith('[');
  }

  /// 在后台 Isolate 解析单条或数组 JSON 规则；若非标准规则 JSON 结构返回 null 交由常规管线处理
  static Future<List<HikerRule>?> tryParseInBackground(String rawText) async {
    if (!isCandidateLargeJson(rawText)) return null;
    try {
      return await Isolate.run(() => _parseJsonSync(rawText));
    } catch (_) {
      return null;
    }
  }

  static bool _looksLikeHikerRuleMap(Map<String, dynamic> map) {
    final title = (map['title'] ?? map['name'] ?? '').toString().trim();
    if (title.isEmpty) return false;
    return map.containsKey('find_rule') ||
        map.containsKey('url') ||
        map.containsKey('pages') ||
        map.containsKey('search_url') ||
        map.containsKey('searchFind') ||
        map.containsKey('detail_find_rule') ||
        map.containsKey('preRule');
  }

  static List<HikerRule>? _parseJsonSync(String rawText) {
    final trimmed = rawText.trim();
    final decoded = jsonDecode(trimmed);
    if (decoded is List) {
      final list = <HikerRule>[];
      for (final item in decoded) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          if (_looksLikeHikerRuleMap(map)) {
            list.add(HikerRule.fromJson(map));
          }
        }
      }
      return list.isNotEmpty ? list : null;
    }
    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      if (_looksLikeHikerRuleMap(map)) {
        return [HikerRule.fromJson(map)];
      }
      final rulesArr = map['rules'];
      if (rulesArr is List) {
        final list = <HikerRule>[];
        for (final item in rulesArr) {
          if (item is Map) {
            final itemMap = Map<String, dynamic>.from(item);
            if (_looksLikeHikerRuleMap(itemMap)) {
              list.add(HikerRule.fromJson(itemMap));
            }
          }
        }
        return list.isNotEmpty ? list : null;
      }
    }
    return null;
  }
}
