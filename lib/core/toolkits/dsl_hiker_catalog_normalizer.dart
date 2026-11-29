import '../../domain/models/col_type.dart';
import '../../domain/models/deepcloud_spec.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';

/// 海阔规则与四段式目录结果标准化工具
class DslHikerCatalogNormalizer {
  DslHikerCatalogNormalizer._();

  static String extractDefaultHikerCategory(HikerRule rule) {
    final raw = (rule.classUrl ?? '').trim();
    if (raw.isEmpty) return '';
    final primary = raw.split('@@').first.split(RegExp(r'[&\n]'));
    for (final part in primary) {
      final clean = part.trim();
      if (clean.isNotEmpty) return clean;
    }
    return '';
  }

  static String cleanCoverUrl(String? raw) {
    final val = (raw ?? '').trim();
    if (val.isEmpty) return '';
    final atIdx = val.indexOf('@');
    if (atIdx > 0 && (val.startsWith('http://') || val.startsWith('https://'))) {
      return val.substring(0, atIdx).trim();
    }
    return val;
  }

  static List<Map<String, dynamic>> normalizeHikerItems(List<RuleItem> raw, String ruleId) {
    final out = <Map<String, dynamic>>[];
    for (final it in raw) {
      final rawTitle = it.title.trim();
      if (rawTitle.isEmpty) continue;
      if (const {
        ArticleColType.blankBlock,
        ArticleColType.bigBlankBlock,
        ArticleColType.line,
        ArticleColType.lineBlank,
        ArticleColType.scrollButton,
        ArticleColType.flexButton,
        ArticleColType.input,
      }.contains(it.colType)) {
        continue;
      }
      final rawUrl = (it.url ?? '').trim();
      if ((rawUrl.startsWith('toast://') || rawUrl == 'hiker://empty') &&
          !rawTitle.contains('失败') &&
          !rawTitle.contains('异常')) {
        continue;
      }
      final mapped = HikerToDeepAdapter.fromRuleItem(it);
      final cleanCover = cleanCoverUrl(mapped.cover);
      final hasImg = cleanCover.isNotEmpty;
      final hasUrl = rawUrl.isNotEmpty && rawUrl != 'hiker://empty';
      if (!hasImg && !hasUrl) continue;
      out.add({
        'id': mapped.id,
        'title': mapped.title,
        'cover': cleanCover,
        'banner': cleanCover,
        'badge': mapped.badge ?? '',
        'subtitle': mapped.description ?? '',
        'description': mapped.description ?? '',
        'url': it.url ?? '',
        'sourceId': ruleId,
        'sourceType': 'hiker-rule',
      });
    }
    return out;
  }

  static List<Map<String, dynamic>> tagRecords(dynamic data, String sourceId, String sourceType) {
    if (data is! List) return const [];
    return data.whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      return {...m, 'sourceId': m['sourceId'] ?? sourceId, 'sourceType': m['sourceType'] ?? sourceType};
    }).toList();
  }
}
