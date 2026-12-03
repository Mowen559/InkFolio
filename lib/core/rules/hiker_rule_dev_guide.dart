import '../../domain/models/col_type.dart';
import 'hiker_rule_dev_examples.dart';

/// 快捷代码片段条目（供全屏高亮编辑器底部快捷栏与弹窗使用）
class HikerCodeSnippet {
  final String label;
  final String code;
  final String description;
  final int? cursorBackOffset;

  const HikerCodeSnippet({
    required this.label,
    required this.code,
    required this.description,
    this.cursorBackOffset,
  });
}

/// 布局类型分组信息（100% 中立框架文档）
class HikerColTypeInfo {
  final String code;
  final String category;
  final int spanCount;
  final String description;

  const HikerColTypeInfo({
    required this.code,
    required this.category,
    required this.spanCount,
    required this.description,
  });
}

/// 客户端内置海阔规则开发速查手册（严格中立，零第三方站点业务脚本）
class HikerRuleDevGuide {
  HikerRuleDevGuide._();

  static const List<String> recommendedUaPresets = [
    'mobile',
    'pc',
    'system',
    'auto',
  ];

  static const List<String> quickSymbols = [
    '{',
    '}',
    '[',
    ']',
    '(',
    ')',
    "'",
    '"',
    ';',
    '=>',
    '=',
    '.',
  ];

  static const List<HikerCodeSnippet> scriptSnippets = [
    HikerCodeSnippet(
      label: 'js:',
      code: 'js:\n',
      description: '声明海阔 JavaScript 脚本头',
    ),
    HikerCodeSnippet(
      label: 'setResult',
      code: 'setResult(d);',
      description: '向客户端提交渲染结果数组 d',
    ),
    HikerCodeSnippet(
      label: 'd.push',
      code: "d.push({\n  title: '',\n  pic_url: '',\n  desc: '',\n  url: '',\n  col_type: 'movie_3'\n});",
      description: '向结果数组追加标准条目卡片',
      cursorBackOffset: 54,
    ),
    HikerCodeSnippet(
      label: 'fetch',
      code: "fetch(MY_URL, { headers: { 'User-Agent': MOBILE_UA } })",
      description: '发起同步 HTTP 请求并返回响应文本',
    ),
    HikerCodeSnippet(
      label: 'pdfa',
      code: "pdfa(html, 'list&&item')",
      description: '解析 HTML 节点列表并返回节点 HTML 字符串数组',
      cursorBackOffset: 2,
    ),
    HikerCodeSnippet(
      label: 'pdfh',
      code: "pdfh(it, 'selector&&Text')",
      description: '提取单个节点文本或属性',
      cursorBackOffset: 2,
    ),
    HikerCodeSnippet(
      label: 'pd',
      code: "pd(it, 'a&&href')",
      description: '提取链接/图片地址并自动补全为绝对 URL',
      cursorBackOffset: 2,
    ),
    HikerCodeSnippet(
      label: 'MY_URL',
      code: 'MY_URL',
      description: '当前页面目标链接全局变量',
    ),
    HikerCodeSnippet(
      label: 'MY_PAGE',
      code: 'MY_PAGE',
      description: '当前分页页码（从 1 开始）',
    ),
    HikerCodeSnippet(
      label: r'$.require',
      code: r"$.require('path')",
      description: r'加载当前规则 pages 子页面暴露的 $.exports 模块',
      cursorBackOffset: 2,
    ),
    HikerCodeSnippet(
      label: 'log',
      code: 'log();',
      description: '向 HikerDebugConsole 调试台输出日志',
      cursorBackOffset: 2,
    ),
    HikerCodeSnippet(
      label: '@lazyRule',
      code: "@lazyRule=.js:input",
      description: '点击后延迟解析真实播放/阅读目标地址',
    ),
  ];

  static final List<HikerColTypeInfo> colTypeCatalog = [
    for (final t in ArticleColType.values)
      HikerColTypeInfo(
        code: t.code,
        category: _categorizeColType(t.code),
        spanCount: t.spanCount,
        description: _describeColType(t.code, t.spanCount),
      ),
  ];

  static Map<String, dynamic> toGuidePayload({String topic = 'all'}) {
    final t = topic.trim().toLowerCase();
    final includeAll = t.isEmpty || t == 'all';
    return {
      'neutralityNotice': '仅提供通用沙箱字段契约、API 签名与中立示例，不包含任何第三方业务站点代码',
      if (includeAll || t == 'examples')
        'mcpWorkflow': HikerRuleDevExamples.mcpWorkflow,
      if (includeAll || t == 'fields')
        'ruleFields': {
          'required': ['title', 'url'],
          'core': [
            'title',
            'author',
            'version (integer)',
            'group',
            'url',
            'col_type',
            'ua (mobile|pc|system|auto)',
            'preRule',
            'find_rule',
            'search_url',
            'searchFind',
            'detail_find_rule',
            'sdetail_find_rule',
            'pages (array of {name, path, url, col_type, rule})',
          ],
          'filterFields': [
            'class_name',
            'class_url',
            'area_name',
            'area_url',
            'year_name',
            'year_url',
            'sort_name',
            'sort_url',
          ],
          'placeholders': {
            'fypage': '当前页码，默认从 1 递增',
            'fyclass': '选中一级分类值',
            'fyarea / fyyear / fysort': '选中地区/年份/排序过滤值',
            '**': '搜索关键词占位（search_url 使用）',
          },
        },
      if (includeAll || t == 'col_type' || t == 'coltypes')
        'colTypes': colTypeCatalog
            .map((c) => {
                  'code': c.code,
                  'category': c.category,
                  'span': c.spanCount,
                  'desc': c.description,
                })
            .toList(),
      if (includeAll || t == 'api' || t == 'vars')
        'globalsAndApis': {
          'variables': [
            'MY_URL (当前目标地址)',
            'MY_PAGE (当前页码)',
            'MY_RULE (当前规则元数据)',
            'MY_HOME (主地址)',
            'MY_TYPE (home|search|detail|page)',
            'MY_PARAMS / MY_PRE_HTML / input',
            'MOBILE_UA / PC_UA',
          ],
          'functions': [
            'setResult(itemsArray)',
            'fetch(url, options)',
            'request(url, options)',
            'pdfa(html, selector)',
            'pdfh(html, selector)',
            'pd(html, selector, baseUrl?)',
            'getVar(key, fallback?) / putVar(key, val) / clearVar(key)',
            'getItem(key, fallback?) / setItem(key, val)',
            'getPublicItem(key, fallback?) / setPublicItem(key, val)',
            r'$.toString(fn) / $.require(path) / $.exports',
            'log(msg)',
          ],
        },
      if (includeAll || t == 'examples')
        'hikerExamples': HikerRuleDevExamples.toExamplesMap(),
    };
  }

  static String _categorizeColType(String code) {
    if (code.startsWith('text')) return '文本列表';
    if (code.startsWith('movie')) return '影视海报卡片';
    if (code.startsWith('pic')) return '图片展示';
    if (code.startsWith('card_pic')) return '图文封面卡片';
    if (code.startsWith('icon')) return '图标入口';
    return '交互与容器';
  }

  static String _describeColType(String code, int spanCount) {
    final cols = spanCount > 0 ? (60 ~/ spanCount) : 1;
    final layoutHint = cols <= 1 ? '通栏 1 列' : '每行 $cols 列';
    return '$code ($layoutHint，栅格跨度 $spanCount/60)';
  }
}
