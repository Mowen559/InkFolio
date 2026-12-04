import 'dart:convert';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';

/// 通用漫画/图集详情页识别器 (支持单源规则、frameLoad 聚合子源与 pics:// 章节特征识别)
class ComicMediaDetector {
  ComicMediaDetector._();

  static bool isComicDetail({
    required HikerRule rule,
    required RuleItem rootItem,
    required String cleanTargetUrl,
    List<RuleItem> detailItems = const [],
    List<Map<String, String>> episodes = const [],
    Map<String, dynamic> pageParams = const {},
  }) {
    final col = rule.colType.toLowerCase();
    final ruleType = (rule.type ?? '').toLowerCase();
    final title = (rule.title + rootItem.title).toLowerCase();
    if (ruleType == 'cartoon' ||
        ruleType == 'comic' ||
        col.contains('comic') ||
        title.contains('漫画') ||
        title.contains('comic')) {
      return true;
    }

    if (cleanTargetUrl.toLowerCase().contains('#comic#')) return true;
    if (_hasComicProtocol(rootItem.url)) return true;

    final envelopeRule = _decodeRuleEnvelope(
      pageParams['RULE'] ?? rootItem.extra['RULE'],
    );
    if (envelopeRule != null) {
      final subType = (envelopeRule['type'] ?? '').toString().toLowerCase();
      final subCol =
          '${envelopeRule['col_type'] ?? ''} ${envelopeRule['detail_col_type'] ?? ''}'
              .toLowerCase();
      final subDetailFind = (envelopeRule['detail_find_rule'] ?? '').toString();
      if (subType == 'cartoon' ||
          subType == 'comic' ||
          subCol.contains('comic') ||
          subDetailFind.contains('pics://') ||
          subDetailFind.contains('comic://')) {
        return true;
      }
    }

    for (final ep in episodes.take(12)) {
      if (_hasComicProtocol(ep['url']) || _hasComicProtocol(ep['primaryUrl'])) {
        return true;
      }
    }
    for (final it in detailItems.take(16)) {
      if (_hasComicProtocol(it.url)) return true;
    }
    return false;
  }

  static bool _hasComicProtocol(String? url) {
    if (url == null || url.isEmpty) return false;
    final lower = url.toLowerCase();
    return lower.contains('pics://') ||
        lower.contains('comic://') ||
        lower.contains('hiker://comic');
  }

  static Map<String, dynamic>? _decodeRuleEnvelope(dynamic raw) {
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      if (trimmed.startsWith('{')) {
        final parsed = jsonDecode(trimmed);
        return parsed is Map ? Map<String, dynamic>.from(parsed) : null;
      }
      final normalized = base64.normalize(trimmed);
      final jsonStr = utf8.decode(base64Decode(normalized));
      final parsed = jsonDecode(jsonStr);
      return parsed is Map ? Map<String, dynamic>.from(parsed) : null;
    } catch (_) {
      return null;
    }
  }
}
