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
    var map = safeMap(raw);
    if (map['ok'] == true && map.containsKey('data')) {
      final inner = safeMap(map['data']);
      if (inner.isNotEmpty) map = inner;
    }
    final rawHeader = map['header'] ?? map['headers'];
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

    final rawUrlField = map['url'];
    final extractedUrls = <Map<String, dynamic>>[];
    var primaryUrl = '';
    var extractedErr = '${map['error'] ?? map['msg'] ?? map['message'] ?? ''}'.trim();

    if (rawUrlField is List) {
      final isPaired = rawUrlField.length >= 2 &&
          rawUrlField.length % 2 == 0 &&
          rawUrlField[0] is String &&
          rawUrlField[1] is String;
      if (isPaired) {
        for (var i = 0; i < rawUrlField.length; i += 2) {
          final label = '${rawUrlField[i] ?? ''}'.trim();
          final u = '${rawUrlField[i + 1] ?? ''}'.trim();
          if (u.isEmpty) continue;
          extractedUrls.add({
            'name': label.isNotEmpty ? label : '线路${extractedUrls.length + 1}',
            'url': u,
          });
        }
      } else {
        for (var i = 0; i < rawUrlField.length; i++) {
          final item = rawUrlField[i];
          if (item is Map) {
            final u = '${item['url'] ?? item['playUrl'] ?? ''}'.trim();
            final lbl = '${item['name'] ?? item['label'] ?? ''}'.trim();
            if (u.isNotEmpty) {
              extractedUrls.add({'name': lbl.isNotEmpty ? lbl : '线路${extractedUrls.length + 1}', 'url': u});
            }
          } else {
            final u = '${item ?? ''}'.trim();
            if (u.isNotEmpty) {
              extractedUrls.add({'name': '线路${extractedUrls.length + 1}', 'url': u});
            }
          }
        }
      }
      if (extractedUrls.isNotEmpty) {
        primaryUrl = '${extractedUrls.first['url'] ?? ''}'.trim();
      }
    } else if (rawUrlField != null) {
      primaryUrl = rawUrlField.toString().trim();
    }

    if (primaryUrl.toLowerCase().startsWith('toast://')) {
      final toastText = primaryUrl.substring(8).trim();
      if (extractedErr.isEmpty && toastText.isNotEmpty) extractedErr = toastText;
      primaryUrl = '';
    } else if (primaryUrl.toLowerCase() == 'hiker://empty') {
      primaryUrl = '';
    }

    return {
      'parse': primaryUrl.isEmpty ? 0 : (map['parse'] ?? 0),
      'playUrl': map['playUrl']?.toString() ?? '',
      'url': primaryUrl,
      if (extractedUrls.length > 1) 'urls': extractedUrls,
      if (extractedErr.isNotEmpty && primaryUrl.isEmpty) 'error': extractedErr,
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
