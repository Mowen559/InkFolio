/// 海阔视界 URL 宏变量解析器与占位符清洗中枢
/// 
/// 遵循海阔视界规范与主流 CMS (MacCMS, 苹果CMS, 海洋CMS) 多维筛选契约：
/// 当未选择或未提供地区、排序、年份等宏变量时，自动置为空字符串，
/// 杜绝字面量 "fyarea"、"fysort"、"fyyear" 污染请求导致源站返回空数据。
class HikerUrlResolver {
  /// 常见未赋值时需安全置空的海阔标准宏列表
  static const List<String> standardHikerFilterMacros = [
    'fyarea',
    'fysort',
    'fyyear',
    'fytype',
    'fylang',
    'fytab',
    'fyfilter',
    'fysecond',
  ];

  /// 解析海阔视界模板 URL
  /// 
  /// [rawUrl] 原始规则 URL (如 `https://example.com/list/fyclass-fyarea-fysort------fypage---fyyear.html;get;...`)
  /// [page] 当前请求页码，默认 1
  /// [category] 当前选中分类 (对应 fyclass 与 fyAll)
  /// [defaultCategory] 默认分类备选 (当 category 为空且 URL 含有 fyAll/fyclass 时兜底使用)
  /// [extraParams] 额外多维度筛选参数键值对
  /// [cleanRemainingMacros] 是否清空未匹配的占位宏 (默认为 true)
  static String resolveHikerUrl(
    String rawUrl, {
    int page = 1,
    String? category,
    String? defaultCategory,
    Map<String, String>? extraParams,
    bool cleanRemainingMacros = true,
  }) {
    if (rawUrl.isEmpty) return rawUrl;

    String url = rawUrl;
    final pageStr = page.toString();
    final defaultCat = (defaultCategory ?? '').trim();
    String cateStr = (category != null && category.trim().isNotEmpty) ? category.trim() : defaultCat;

    // 1. 分页宏替换 (fypage)
    url = url.replaceAll('fypage', pageStr);

    // 2. 分类宏替换 (fyclass 与 fyAll)
    url = url.replaceAll('fyAll', cateStr);
    url = url.replaceAll('fyclass', cateStr);

    // 3. 注入外部多维度筛选参数
    if (extraParams != null && extraParams.isNotEmpty) {
      extraParams.forEach((key, val) {
        url = url.replaceAll(key, val);
      });
    }

    // 4. 清洗剩余未匹配的海阔筛选宏占位符，防止字面量传递给服务端引发空搜索
    if (cleanRemainingMacros) {
      for (final macro in standardHikerFilterMacros) {
        url = url.replaceAll(macro, '');
      }
    }

    // 5. 路径防呆自愈：防止宏置空后在非协议位置产生畸形双斜杠 (例如 /radiopage//1 导致 404)
    // 保护开头的 http:// 或 https://，其余连续的双斜杠自愈为单个斜杠或填补默认分类
    final protocolMatch = RegExp(r'^(https?:\/\/)(.*)$', caseSensitive: false).firstMatch(url);
    if (protocolMatch != null) {
      final scheme = protocolMatch.group(1)!;
      var rest = protocolMatch.group(2)!;
      if (rest.contains('//')) {
        if (defaultCat.isNotEmpty) {
          rest = rest.replaceAll('//', '/$defaultCat/');
        } else {
          rest = rest.replaceAll(RegExp(r'/+'), '/');
        }
        url = '$scheme$rest';
      }
    }

    // 6. 兼容海阔 ## 多地址分割语法：取首个合法 HTTP/HTTPS 链接
    if (url.contains('##')) {
      final parts = url.split('##');
      for (final p in parts) {
        final trimmed = p.trim();
        if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
          url = trimmed;
          break;
        }
      }
    }

    return url;
  }

  /// 针对即将发送的底层 HTTP 请求做终极宏清洗，彻底杜绝残余占位符
  static String cleanRemainingMacros(String url) {
    if (url.isEmpty) return url;
    String result = url;
    for (final macro in standardHikerFilterMacros) {
      result = result.replaceAll(macro, '');
    }
    // 若仍有未替换的 fyclass 或 fypage，兜底替换
    result = result.replaceAll('fyclass', '');
    result = result.replaceAll('fypage', '1');
    result = result.replaceAll('fyAll', '');
    return result;
  }
}
