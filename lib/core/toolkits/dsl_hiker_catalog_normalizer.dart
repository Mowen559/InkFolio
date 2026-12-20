import '../../domain/models/col_type.dart';
import '../../domain/models/deepcloud_spec.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/components/image/image_url_resolver.dart';

/// 海阔规则与四段式目录结果标准化工具
class DslHikerCatalogNormalizer {
  DslHikerCatalogNormalizer._();

  static final RegExp _trailingActionHashRegex = RegExp(
    r'(?:#(?:noHistory|isVideo|isMusic|fullTheme|immersiveTheme|lazyRule|noRecordHistory|noRefresh)(?:=[^#]*)?#)+\s*$',
    caseSensitive: false,
  );

  /// 从源站 URL 提取标准同源 Referer（如 `https://host/`）
  static String deriveSourceReferer(String? sourceUrl) {
    final raw = (sourceUrl ?? '').trim();
    if (raw.isEmpty) return '';
    final clean = HikerImageUrl.splitHeaderSuffix(raw)
        .url
        .split(';')
        .first
        .split('#')
        .first
        .trim();
    final uri = Uri.tryParse(clean);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return '';
    }
    return uri.hasPort &&
            ((uri.scheme == 'http' && uri.port != 80) ||
                (uri.scheme == 'https' && uri.port != 443))
        ? '${uri.scheme}://${uri.host}:${uri.port}/'
        : '${uri.scheme}://${uri.host}/';
  }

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

  /// 清洗并补全封面图 URL（完整保留 `@Referer=`、`@Headers=`、`;{...}` 防盗链参数，补全相对路径）
  static String cleanCoverUrl(String? raw, {String? baseUrl}) {
    var val = (raw ?? '').trim();
    if (val.isEmpty) return '';
    val = val.replaceFirst(_trailingActionHashRegex, '').trim();
    final split = HikerImageUrl.splitHeaderSuffix(val);
    var imgUrl = split.url;
    if (imgUrl.isEmpty) return '';
    if (imgUrl.startsWith('//')) {
      imgUrl = 'https:$imgUrl';
    } else if (!imgUrl.startsWith('http://') &&
        !imgUrl.startsWith('https://') &&
        !imgUrl.startsWith('hiker://') &&
        !imgUrl.startsWith('file://') &&
        !imgUrl.startsWith('data:image/')) {
      final base = HikerImageUrl.splitHeaderSuffix((baseUrl ?? '').trim())
          .url
          .split(';')
          .first
          .trim();
      final baseUri = Uri.tryParse(base);
      if (baseUri != null &&
          (baseUri.scheme == 'http' || baseUri.scheme == 'https') &&
          baseUri.host.isNotEmpty) {
        try {
          imgUrl = baseUri.resolve(imgUrl).toString();
        } catch (_) {}
      }
    }
    if (split.suffix.isEmpty ||
        RegExp(r'^(?:@Referer=\s*)+$', caseSensitive: false)
            .hasMatch(split.suffix)) {
      return imgUrl;
    }
    return '$imgUrl${split.suffix}';
  }

  static String _cleanText(String? raw) => (raw ?? '')
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static List<Map<String, dynamic>> normalizeHikerItems(
    List<RuleItem> raw,
    String ruleId, {
    String? sourceUrl,
    String categoryLabel = '',
  }) {
    final out = <Map<String, dynamic>>[];
    final fallbackReferer = deriveSourceReferer(sourceUrl);
    for (final it in raw) {
      final rawTitle = _cleanText(it.title);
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
      final detailUrl =
          '${it.extra['url'] ?? it.extra['detailUrl'] ?? rawUrl}'.trim();
      if ((rawUrl.startsWith('toast://') || rawUrl == 'hiker://empty') &&
          detailUrl == rawUrl &&
          !rawTitle.contains('失败') &&
          !rawTitle.contains('异常')) {
        continue;
      }
      final mapped = HikerToDeepAdapter.fromRuleItem(it);
      final cleanCover = cleanCoverUrl(mapped.cover, baseUrl: sourceUrl);
      final hasImg = cleanCover.isNotEmpty;
      final hasUrl = rawUrl.isNotEmpty && rawUrl != 'hiker://empty';
      if (!hasImg && !hasUrl && detailUrl.isEmpty) continue;
      out.add({
        'id': detailUrl.isNotEmpty ? detailUrl : mapped.id,
        'title': _cleanText(mapped.title),
        'cover': cleanCover,
        'banner': cleanCover,
        if (fallbackReferer.isNotEmpty) 'referer': fallbackReferer,
        'badge': _cleanText(mapped.badge),
        'subtitle': _cleanText(mapped.description),
        'description': _cleanText(mapped.description),
        'url': detailUrl,
        'detailUrl': detailUrl,
        'sourceUrl': rawUrl,
        if (categoryLabel.isNotEmpty) 'channel': categoryLabel,
        'sourceId': ruleId,
        'sourceType': 'hiker-rule',
      });
    }
    return out;
  }

  static List<Map<String, dynamic>> tagRecords(
      dynamic data, String sourceId, String sourceType) {
    if (data is! List) return const [];
    return data.whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      return {
        ...m,
        'sourceId': m['sourceId'] ?? sourceId,
        'sourceType': m['sourceType'] ?? sourceType
      };
    }).toList();
  }
}
