import 'dart:convert';

/// TVBox / Drpy 标准 Spider 契约适配与响应归一化工具类
///
/// 严格遵循 TVBox 官方 `BaseSpider` 契约协议，负责将 Python 引擎返回的
/// 原始异构数据清洗规范化为端侧渲染引擎可直接消费的强类型数据结构。
class TvBoxSpiderAdapter {
  TvBoxSpiderAdapter._();

  static const String methodInit = 'init';
  static const String methodHomeContent = 'homeContent';
  static const String methodCategoryContent = 'categoryContent';
  static const String methodDetailContent = 'detailContent';
  static const String methodSearchContent = 'searchContent';
  static const String methodPlayerContent = 'playerContent';
  static const String methodGetDependence = 'getDependence';

  /// 归一化解析任意输入为 Map
  static Map<String, dynamic> safeMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return {};
  }

  /// 归一化首页分类与推荐列表数据 (homeContent)
  static Map<String, dynamic> normalizeHomeContent(dynamic raw) {
    final map = safeMap(raw);
    final classes = (map['class'] as List?)?.map((e) => safeMap(e)).toList() ?? [];
    final list = (map['list'] as List?)?.map((e) => safeMap(e)).toList() ?? [];
    final filters = map['filters'] is Map ? safeMap(map['filters']) : <String, dynamic>{};

    return {
      'class': classes,
      'list': list,
      'filters': filters,
    };
  }

  /// 归一化分类列表数据 (categoryContent)
  static Map<String, dynamic> normalizeCategoryContent(dynamic raw) {
    final map = safeMap(raw);
    final list = (map['list'] as List?)?.map((e) => safeMap(e)).toList() ?? [];
    return {
      'page': map['page'] ?? 1,
      'pagecount': map['pagecount'] ?? 1,
      'limit': map['limit'] ?? 20,
      'total': map['total'] ?? list.length,
      'list': list,
    };
  }

  /// 归一化详情页数据 (detailContent)
  static Map<String, dynamic> normalizeDetailContent(dynamic raw) {
    final map = safeMap(raw);
    final list = (map['list'] as List?)?.map((e) => safeMap(e)).toList() ?? [];
    return {
      'list': list,
    };
  }

  /// 归一化搜索结果列表数据 (searchContent)
  static Map<String, dynamic> normalizeSearchContent(dynamic raw) {
    final map = safeMap(raw);
    final list = (map['list'] as List?)?.map((e) => safeMap(e)).toList() ?? [];
    return {
      'list': list,
    };
  }

  /// 归一化播放地址与解析配置 (playerContent)
  static Map<String, dynamic> normalizePlayerContent(dynamic raw) {
    final map = safeMap(raw);
    final rawHeader = map['header'];
    var headerStr = '';
    if (rawHeader is Map) {
      final clean = <String, String>{};
      rawHeader.forEach((k, v) {
        final ks = '$k'.trim();
        final vs = v == null ? '' : '$v'.trim();
        if (ks.isNotEmpty && vs.isNotEmpty) clean[ks] = vs;
      });
      if (clean.isNotEmpty) headerStr = jsonEncode(clean);
    } else if (rawHeader != null) {
      headerStr = rawHeader.toString().trim();
    }
    return {
      'parse': map['parse'] ?? 0,
      'playUrl': map['playUrl']?.toString() ?? '',
      'url': map['url']?.toString() ?? '',
      'header': headerStr,
    };
  }

  /// 生成执行失败时的兜底通知条目（保留 `__err` 完整原文，避免兼容层吞错或错误缓存中毒）
  static Map<String, dynamic> createErrorFallback({
    required String method,
    required String errorMessage,
  }) {
    final remarks = errorMessage.length > 160
        ? '${errorMessage.substring(0, 160)}...'
        : errorMessage;
    if (method == methodHomeContent) {
      return {
        '__err': errorMessage,
        'class': [{'type_id': 'error', 'type_name': '运行异常'}],
        'list': [
          {
            'vod_id': 'err_notice',
            'vod_name': 'Python 爬虫执行失败',
            'vod_remarks': remarks,
          }
        ],
      };
    }
    return {'__err': errorMessage, 'list': []};
  }
}
