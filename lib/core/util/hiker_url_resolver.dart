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

  /// 从多维筛选状态中解构主分类 (fyclass)、联合串 (fyAll) 与扩展宏映射 (fyarea/fysort/fyyear 等)
  static ({String category, String allFilter, Map<String, String> extraParams})
      resolveFilterSelection({
    required String fallbackFilter,
    required Map<String, String> selectedMap,
    String defaultCategory = '',
  }) {
    final extra = <String, String>{};
    for (final entry in selectedMap.entries) {
      if (standardHikerFilterMacros.contains(entry.key)) {
        extra[entry.key] = entry.value.trim();
      }
    }
    final rawPrimary = selectedMap['fyclass'] ??
        selectedMap['dim_0'] ??
        (fallbackFilter.contains('*')
            ? fallbackFilter.split('*').first
            : fallbackFilter);
    final category = rawPrimary.trim().isNotEmpty
        ? rawPrimary.trim()
        : defaultCategory.trim();
    final allFilter =
        fallbackFilter.trim().isNotEmpty ? fallbackFilter.trim() : category;
    return (category: category, allFilter: allFilter, extraParams: extra);
  }

  /// 解析海阔视界模板 URL
  /// 
  /// [rawUrl] 原始规则 URL (如 `https://example.com/list/fyclass-fyarea-fysort------fypage---fyyear.html;get;...`)
  /// [page] 当前请求页码，默认 1
  /// [category] 当前选中分类 (对应 fyclass)
  /// [allFilter] 完整联合筛选值 (对应 fyAll，未提供时回退至 category)
  /// [defaultCategory] 默认分类备选 (当 category 为空且 URL 含有 fyAll/fyclass 时兜底使用)
  /// [extraParams] 额外多维度筛选参数键值对
  /// [cleanRemainingMacros] 是否清空未匹配的占位宏 (默认为 true)
  ///
  /// 计算传给规则 JS 的 MY_URL / currentUrl（海阔语义）：
  /// 只替换分页/分类/筛选宏，保留 `hiker://empty##https://host/##fypage` 中的 `##N` 页码段与
  /// `https://host##fypage` 的修饰符结构，不折叠为首个 HTTP 地址。
  /// 实际 HTTP 预取仍使用 [resolveHikerUrl]。
  static String resolveHikerRuleUrl(
    String rawUrl, {
    int page = 1,
    String? category,
    String? allFilter,
    String? defaultCategory,
    Map<String, String>? extraParams,
    bool cleanRemainingMacros = true,
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return rawUrl;
    // 仅 hiker://empty##https://host/##fypage 这类三段式规则需要把完整海阔 URL 作为 MY_URL
    // （例如 avtoday 通过 MY_URL.split('##')[2] 读取页码）；普通规则保持原有清洗后的 MY_URL。
    if (!trimmed.toLowerCase().startsWith('hiker://empty##')) {
      return resolveHikerUrl(
        rawUrl,
        page: page,
        category: category,
        allFilter: allFilter,
        defaultCategory: defaultCategory,
        extraParams: extraParams,
        cleanRemainingMacros: cleanRemainingMacros,
      );
    }

    String url = rawUrl;
    final pageStr = page.toString();
    final defaultCat = (defaultCategory ?? '').trim();
    String cateStr = (category != null && category.trim().isNotEmpty) ? category.trim() : defaultCat;
    final allStr = (allFilter != null && allFilter.trim().isNotEmpty) ? allFilter.trim() : cateStr;

    // 1. 分页宏替换 (fypage)
    url = url.replaceAll('fypage', pageStr);

    // 2. 分类宏替换 (fyAll 使用联合筛选值，fyclass 严格使用纯净主分类)
    url = url.replaceAll('fyAll', allStr);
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
    return url;
  }

  static String resolveHikerUrl(
    String rawUrl, {
    int page = 1,
    String? category,
    String? allFilter,
    String? defaultCategory,
    Map<String, String>? extraParams,
    bool cleanRemainingMacros = true,
  }) {
    if (rawUrl.isEmpty) return rawUrl;

    String url = rawUrl;
    final pageStr = page.toString();
    final defaultCat = (defaultCategory ?? '').trim();
    String cateStr = (category != null && category.trim().isNotEmpty) ? category.trim() : defaultCat;
    final allStr = (allFilter != null && allFilter.trim().isNotEmpty) ? allFilter.trim() : cateStr;

    // 1. 分页宏替换 (fypage)
    url = url.replaceAll('fypage', pageStr);

    // 2. 分类宏替换 (fyAll 使用联合筛选值，fyclass 严格使用纯净主分类)
    url = url.replaceAll('fyAll', allStr);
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

    // 5. 兼容海阔 ## 多地址分割语法：取首个合法 HTTP/HTTPS 链接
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

    // 6. 仅修复路径中的空段，查询参数和规则附加的请求头保留原文。
    final pathMatch = RegExp(r'^(https?://[^/?#;]+)([^?#;]*)', caseSensitive: false)
        .firstMatch(url);
    if (pathMatch != null) {
      final requestPath = pathMatch[2]!;
      final normalized = defaultCat.isNotEmpty
          ? requestPath.replaceAll('//', '/$defaultCat/')
          : requestPath.replaceAll(RegExp(r'/+'), '/');
      url = pathMatch[1]! + normalized + url.substring(pathMatch.end);
    }

    return url;
  }

  /// 把作为参数值出现的 `fypage` 占位符替换为真实页码（如 `hiker://empty?page=fypage@rule=js:...`）
  static String replaceFypagePlaceholder(String url, int page) {
    if (url.isEmpty || !url.contains('fypage')) return url;
    return url.replaceAllMapped(
      RegExp(r'([?&=#])fypage(?=[&#@]|$)', caseSensitive: false),
      (m) => '${m.group(1)}${page.toString()}',
    );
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
