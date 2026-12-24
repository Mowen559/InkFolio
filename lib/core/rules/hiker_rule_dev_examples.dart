/// 海阔兼容规则中立开发示例与调试闭环指南（100% 占位地址，零真实站点代码）
class HikerRuleDevExamples {
  HikerRuleDevExamples._();

  static const List<Map<String, String>> mcpWorkflow = [
    {
      'step': '1. 探查目标页面',
      'tool': 'inspect_target_page',
      'desc': '传入目标 http/https URL（动态页可设 mode="webview"），获取精简 DOM 与列表候选选择器。',
    },
    {
      'step': '2. 编写草稿并静态校验',
      'tool': 'validate_rule',
      'desc': '构造规则 JSON 调用 validate_rule，检查必填字段、括号引号平衡及 pages 子页面结构。',
    },
    {
      'step': '3. 无头沙箱试跑验证',
      'tool': 'test_rule_draft',
      'desc': '分别以 entry="home" / "search" / "detail" 试跑，确认 items 数组非空且字段映射准确。',
    },
    {
      'step': '4. 真机小窗热预览（可选）',
      'tool': 'preview_rule_draft',
      'desc': '将草稿推送至客户端内存预览总线，零写库污染即可查看真实渲染效果。',
    },
    {
      'step': '5. 规范化保存入库',
      'tool': 'save_rule',
      'desc': '确认无误后调用 save_rule 写入本地规则库，并通知客户端刷新列表。',
    },
  ];

  /// 完整可校验的 HTML 站点规则最小示例（首页分类 + 分页 + 搜索 + 二级选集 + lazyRule）
  static const Map<String, dynamic> minimalHtmlRule = {
    'title': '示例影视HTML规则',
    'author': 'dev',
    'version': 1,
    'group': '影视',
    'url': 'https://example.invalid/vod/type/fyclass-fypage.html',
    'class_name': '电影&剧集&动漫',
    'class_url': '1&2&4',
    'col_type': 'movie_3',
    'ua': 'mobile',
    'find_rule': '''js:
var d = [];
var html = fetch(MY_URL, { headers: { 'User-Agent': MOBILE_UA } });
var list = pdfa(html, 'ul.vod-list&&li');
for (var i = 0; i < list.length; i++) {
  var it = list[i];
  var title = pdfh(it, 'a&&title');
  var pic = pd(it, 'img&&data-original||src');
  var desc = pdfh(it, '.badge&&Text');
  var href = pd(it, 'a&&href');
  if (title && href) {
    d.push({
      title: title,
      pic_url: pic,
      desc: desc,
      url: href + '#immersiveTheme#',
      col_type: 'movie_3'
    });
  }
}
setResult(d);''',
    'search_url': 'https://example.invalid/vod/search.html?wd=**&page=fypage',
    'searchFind': '''js:
var d = [];
var html = fetch(MY_URL, { headers: { 'User-Agent': MOBILE_UA } });
var list = pdfa(html, '.search-list&&.search-item');
for (var i = 0; i < list.length; i++) {
  var it = list[i];
  d.push({
    title: pdfh(it, 'h3&&Text'),
    pic_url: pd(it, 'img&&src'),
    desc: pdfh(it, '.meta&&Text'),
    url: pd(it, 'a&&href'),
    col_type: 'movie_1_vertical_pic'
  });
}
setResult(d);''',
    'detail_find_rule': '''js:
var d = [];
var html = fetch(MY_URL, { headers: { 'User-Agent': MOBILE_UA } });
d.push({
  title: pdfh(html, 'h1.title&&Text'),
  pic_url: pd(html, '.poster img&&src'),
  desc: pdfh(html, '.intro&&Text'),
  col_type: 'movie_1_vertical_pic'
});
var eps = pdfa(html, '.playlist&&a');
for (var i = 0; i < eps.length; i++) {
  var ep = eps[i];
  var playPageUrl = pd(ep, 'a&&href');
  d.push({
    title: pdfh(ep, 'a&&Text'),
    url: playPageUrl + '@lazyRule=.js:var h=fetch(input,{});pdfh(h,"video source&&src")||input;',
    col_type: 'text_4'
  });
}
setResult(d);''',
    'pages': [
      {
        'name': '公共工具模块',
        'path': 'utils',
        'url': 'hiker://empty',
        'col_type': 'text_1',
        'rule': r'''js:
$.exports = {
  cleanText: function (s) {
    return (s || '').replace(/\s+/g, ' ').trim();
  }
};''',
      }
    ],
  };

  /// 完整可校验的 JSON API 规则最小示例
  static const Map<String, dynamic> minimalJsonApiRule = {
    'title': '示例JSON接口规则',
    'author': 'dev',
    'version': 1,
    'group': '影视',
    'url': 'https://example.invalid/api/list?pg=fypage',
    'col_type': 'movie_3',
    'ua': 'mobile',
    'find_rule': '''js:
var d = [];
var raw = fetch(MY_URL, { headers: { 'User-Agent': MOBILE_UA } });
var json = JSON.parse(raw || '{}');
var list = json.list || [];
for (var i = 0; i < list.length; i++) {
  var row = list[i];
  d.push({
    title: row.title || '',
    pic_url: row.cover || '',
    desc: row.remark || '',
    url: 'https://example.invalid/api/detail?id=' + row.id,
    col_type: 'movie_3'
  });
}
setResult(d);''',
  };

  static const Map<String, String> selectorSyntax = {
    'list&&item': 'pdfa(html, "ul.list&&li") 获取列表节点 HTML 数组',
    'selector&&Text': 'pdfh(it, ".title&&Text") 提取纯文本（自动去标签）',
    'selector&&Html': 'pdfh(it, ".content&&Html") 提取内部 HTML',
    'attrFallback': 'pd(it, "img&&data-original||src") 按顺序回退读取属性并补全绝对 URL',
    'indexAccess': 'pdfh(html, ".tag,1&&Text") 或 "a,-1&&href" 指定正/负索引节点',
    'nestedChain': 'pdfa(html, ".box&&.row&&a") 多级嵌套定位',
  };

  static const String lazyRuleTemplate = '''var lazyCode = '@lazyRule=.js:(() => {' +
  '  var pageUrl = input;' +
  '  var html = request(pageUrl, { headers: { "Referer": "https://example.invalid/" } });' +
  '  var src = pdfh(html, "video source&&src");' +
  '  if (src && src.indexOf("http") === 0) {' +
  '    return src + "@Referer=https://example.invalid/";' +
  '  }' +
  '  return pageUrl;' +
  '})()';''';

  static const String headersSugarExample =
      'https://example.invalid/live/stream.m3u8@Referer=https://example.invalid/&User-Agent=Mozilla/5.0';

  static const List<String> commonPitfalls = [
    '所有 js: 脚本末尾必须调用 setResult(d)，否则页面无渲染输出。',
    '提取链接或图片地址优先使用 pd(it, "a&&href")，避免相对路径无法加载。',
    'version 字段应为正整数（如 1、2），group 建议使用 影视/音乐/听书/小说/漫画/工具。',
    '若详情页需要再次请求才能拿到真实播放地址，请给条目 url 拼接 @lazyRule=.js:...，避免首页并发风暴。',
    '需要防盗链请求头时在返回流地址后拼接 @Referer=...&User-Agent=... 语法糖。',
    '排查脚本异常可调用 get_rule_debug_logs 读取 HikerDebugConsole 运行时日志。',
  ];

  static Map<String, dynamic> toExamplesMap() => {
        'mcpWorkflow': mcpWorkflow,
        'minimalHtmlRule': minimalHtmlRule,
        'minimalJsonApiRule': minimalJsonApiRule,
        'selectorSyntax': selectorSyntax,
        'lazyRuleTemplate': lazyRuleTemplate,
        'headersSugarExample': headersSugarExample,
        'commonPitfalls': commonPitfalls,
      };
}
