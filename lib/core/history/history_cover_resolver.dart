import 'dart:convert';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';

/// 播放足迹与详情页封面 URL 归一化、兜底提取工具
class HistoryCoverResolver {
  HistoryCoverResolver._();

  static const List<String> _coverExtraKeys = [
    '__coverUrl',
    'coverUrl',
    'cover_url',
    'cover',
    'picUrl',
    'pic_url',
    'pic',
    'img',
    'image',
    'poster',
    'thumb',
    'thumbnail',
  ];

  static const Set<ArticleColType> _preferredPosterColTypes = {
    ArticleColType.movie1VerticalPic,
    ArticleColType.movie1VerticalPicBlur,
    ArticleColType.movie1LeftPic,
    ArticleColType.movie1,
    ArticleColType.pic1Full,
    ArticleColType.pic1,
    ArticleColType.pic1Card,
    ArticleColType.cardPic1,
    ArticleColType.pic1Center,
  };

  static const Set<ArticleColType> _ignoredCoverColTypes = {
    ArticleColType.avatar,
    ArticleColType.icon1Search,
    ArticleColType.icon1LeftPic,
    ArticleColType.icon2,
    ArticleColType.icon2Round,
    ArticleColType.icon3RoundFill,
    ArticleColType.icon3Fill,
    ArticleColType.icon3Small,
    ArticleColType.icon4,
    ArticleColType.icon4Card,
    ArticleColType.icon4Small,
    ArticleColType.icon4Round,
    ArticleColType.icon4RoundSmall,
    ArticleColType.icon5,
    ArticleColType.icon5NoCrop,
    ArticleColType.textIcon,
    ArticleColType.scrollButton,
    ArticleColType.flexButton,
    ArticleColType.input,
    ArticleColType.line,
    ArticleColType.lineBlank,
    ArticleColType.blankBlock,
    ArticleColType.bigBlankBlock,
    ArticleColType.bigBigBlankBlock,
    ArticleColType.header,
    ArticleColType.footer,
    ArticleColType.richText,
    ArticleColType.longText,
  };

  static String? normalizeCandidate(dynamic raw) {
    final value = raw?.toString().trim() ?? '';
    if (value.isEmpty) return null;
    final lower = value.toLowerCase();
    if (lower == 'null' ||
        lower == 'undefined' ||
        lower.startsWith('hiker://empty') ||
        lower.startsWith('hiker://images/null')) {
      return null;
    }
    return value;
  }

  static bool _isUsablePosterUrl(String url, {bool strictRemoteOnly = false}) {
    final lower = url.toLowerCase();
    final isRemote = lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('//');
    if (isRemote) {
      if (strictRemoteOnly &&
          (lower.contains('favicon') ||
              lower.contains('/logo.') ||
              lower.contains('/icon.'))) {
        return false;
      }
      return true;
    }
    if (strictRemoteOnly) return false;
    return lower.startsWith('file://') ||
        lower.startsWith('hiker://files/') ||
        lower.startsWith('data:image/');
  }

  static String? _extractFromMap(Map raw) {
    for (final key in _coverExtraKeys) {
      final hit = normalizeCandidate(raw[key]);
      if (hit != null) return hit;
    }
    return null;
  }

  /// 从行字段与 `extra`（`detailExtra` / `pageParams` / 顶层）提取有效封面 URL
  static String? extractPersistedCoverUrl(
    Map<String, dynamic> extra, {
    String? rowPicUrl,
  }) {
    final direct = normalizeCandidate(rowPicUrl);
    if (direct != null) return direct;
    final rawDetail = extra['detailExtra'];
    if (rawDetail is Map) {
      final hit = _extractFromMap(rawDetail);
      if (hit != null) return hit;
    }
    final rawParams = extra['pageParams'];
    if (rawParams is Map) {
      final hit = _extractFromMap(rawParams);
      if (hit != null) return hit;
    }
    return _extractFromMap(extra);
  }

  /// 安全解析 `extra_json` 字符串中的封面 URL
  static String? extractCoverFromExtraJson(String? extraJson) {
    final raw = extraJson?.trim() ?? '';
    if (raw.isEmpty || !raw.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return extractPersistedCoverUrl(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  /// 解析详情页有效封面：优先 `rootItem.img` 与 `rootItem.extra`，缺失时回退至详情页海报条目
  static String? resolveDetailCoverUrl(
    RuleItem rootItem,
    List<RuleItem> detailItems,
  ) {
    final direct = normalizeCandidate(rootItem.img);
    if (direct != null) return direct;
    final fromExtra = extractPersistedCoverUrl(rootItem.extra);
    if (fromExtra != null) return fromExtra;
    for (final item in detailItems) {
      if (!_preferredPosterColTypes.contains(item.colType)) continue;
      final candidate = normalizeCandidate(item.img);
      if (candidate != null && _isUsablePosterUrl(candidate)) return candidate;
    }
    for (final item in detailItems) {
      if (_ignoredCoverColTypes.contains(item.colType)) continue;
      final candidate = normalizeCandidate(item.img);
      if (candidate != null &&
          _isUsablePosterUrl(candidate, strictRemoteOnly: true)) {
        return candidate;
      }
    }
    return null;
  }

  static RuleItem withResolvedCover(
    RuleItem rootItem,
    List<RuleItem> detailItems,
  ) {
    if (normalizeCandidate(rootItem.img) != null) return rootItem;
    final resolved = resolveDetailCoverUrl(rootItem, detailItems);
    return resolved != null ? rootItem.copyWith(img: resolved) : rootItem;
  }
}
