import 'dart:convert';
import '../hiker_rule_dev_examples.dart';
import 'developer_manual_models.dart';

String _pretty(Object value) => const JsonEncoder.withIndent('  ').convert(value);

/// 海阔视界兼容规则全景开发者手册章节（100% 中立占位域名）
class DeveloperManualHikerSections {
  DeveloperManualHikerSections._();

  static final List<ManualSection> sections = [
    const ManualSection(
      id: 'hiker_schema',
      title: '一、规则基础架构与核心字段',
      badge: 'Schema',
      summary: '海阔兼容规则为标准 JSON 对象，由元数据声明、导航分类、解析入口、搜索与二级详情四大板块构成。',
      rows: [
        ManualTableRow(name: 'title', detail: '必填。规则唯一显示标题与命名空间键名', example: '"示例影视规则"'),
        ManualTableRow(name: 'author / version', detail: '作者名与正整数版本号（建议从 1 递增）', example: '"version": 1'),
        ManualTableRow(name: 'group', detail: '分类分组，建议 影视/音乐/听书/小说/漫画/工具', example: '"group": "影视"'),
        ManualTableRow(name: 'url', detail: '必填。首页请求模板，支持 fyclass/fypage 占位', example: 'https://example.invalid/type/fyclass-fypage.html'),
        ManualTableRow(name: 'class_name / class_url', detail: '一级分类显示名与参数路由（& 分隔）', example: '"电影&剧集" / "1&2"'),
        ManualTableRow(name: 'area/year/sort_*', detail: '多维筛选名称与占位值（对应 fyarea/fyyear/fysort）', example: '"area_name": "全部&地区A"'),
        ManualTableRow(name: 'ua', detail: '请求 UA 预设：mobile / pc / system / auto', example: '"ua": "mobile"'),
        ManualTableRow(name: 'preRule', detail: '规则初始化脚本（仅启动时运行一次）', example: 'js: putVar(...)'),
        ManualTableRow(name: 'find_rule', detail: '一级列表/首页解析模板或 js: 动态脚本', example: 'js: ... setResult(d);'),
        ManualTableRow(name: 'search_url / searchFind', detail: '搜索模板（** 代指关键词）与搜索结果解析', example: 'https://example.invalid/search?wd=**&page=fypage'),
        ManualTableRow(name: 'detail_find_rule / sdetail_find_rule', detail: '二级详情页（选集/简介/线路）与搜索二级规则', example: 'js: ... setResult(d);'),
        ManualTableRow(name: 'pages', detail: '子页面与可复用 \$.exports 公共模块数组', example: '[{name, path, url, col_type, rule}]'),
      ],
    ),
    const ManualSection(
      id: 'hiker_paradigms',
      title: '二、四大主流解析实现方式',
      badge: '4 Modes',
      summary: '引擎同时支持无代码声明式选择器、JS 沙箱脚本、纯 JSON API 直连与模块化工程复用。',
      bullets: [
        '1. 声明式选择器模板：直接写 ".item&&a&&href"、".title&&Text"，零 JS 开销，适合静态直出页面。',
        '2. 动态 JS 沙箱脚本（推荐）：以 "js:" 开头，支持循环、条件、加密与分页计算，末尾必须调用 setResult(d)。',
        '3. 纯 API / JSON 直连：用 request() 获取 REST JSON 后 JSON.parse() 映射卡片，性能最佳且抗 DOM 改版。',
        '4. 模块化工程：通过 \$.require("path") 或 @import 加载当前规则 pages 中暴露的 \$.exports 公共函数库。',
      ],
      codeBlocks: [
        ManualCodeBlock(
          label: '声明式选择器简写',
          language: 'text',
          code: '.module-item&&a&&href\n.module-item&&img&&data-original||src\n.module-item-title&&Text',
        ),
        ManualCodeBlock(
          label: '模块化导出与引用',
          language: 'js',
          code: 'js:\n// 在 pages[path="utils"] 中导出:\n\$.exports = { clean: function (s) { return (s || "").trim(); } };\n\n// 在 find_rule 中引入:\nvar utils = \$.require("utils");\nsetResult([]);',
        ),
      ],
    ),
    const ManualSection(
      id: 'hiker_dom_apis',
      title: '三、DOM 解析与选择器语法全景',
      badge: 'HTML Parser',
      summary: '融合原版海阔全部选择器约定，支持链式定位、属性回退、正负索引以及 String.prototype 扩展。',
      rows: [
        ManualTableRow(name: 'pdfa(html, rule)', detail: '返回匹配的 HTML 子节点字符串数组', example: "pdfa(html, 'ul.list&&li')"),
        ManualTableRow(name: 'pdfh(html, rule)', detail: '提取纯文本（&&Text）、内联 HTML（&&Html）或属性', example: "pdfh(it, 'a&&title||Text')"),
        ManualTableRow(name: 'pd(html, rule, baseUrl?)', detail: '提取链接/图片并自动补全为绝对 URL', example: "pd(it, 'img&&data-original||src')"),
        ManualTableRow(name: 'pdfl / parseDom / parseDomForArray', detail: '兼容原版别名与复杂嵌套 DOM 定位函数', example: "pdfl(html, '.box&&.row')"),
        ManualTableRow(name: '&&Text / &&Html / attr1||attr2', detail: '文本、HTML 提取及多属性回退读取', example: "img&&data-src||src"),
        ManualTableRow(name: '索引与嵌套', detail: '支持正负索引（,1 / ,-1 / :eq(0)）与多级 && 串联', example: ".tag,-1&&Text / ul&&li:eq(0)"),
        ManualTableRow(name: 'String.prototype 链式调用', detail: '支持直接对字符串调用 pdfa/pdfh/pd', example: "html.pdfa('.item').map(x => x.pdfh('h2&&Text'))"),
      ],
    ),
    const ManualSection(
      id: 'hiker_runtime_apis',
      title: '四、网络、Cookie、控制流、加解密与存储 API',
      badge: 'Sandbox API',
      summary: '沙箱（HikerRuntime）自动注入常用同步网络请求、浏览器过盾、加解密与隔离存储能力。',
      rows: [
        ManualTableRow(name: 'request(url, opts) / fetch(url, opts)', detail: '同步 HTTP 请求，支持 headers/method/body/timeout', example: "fetch(MY_URL, { headers: { 'User-Agent': MOBILE_UA } })"),
        ManualTableRow(name: 'post(url, data, opts)', detail: '便捷发送 POST 请求并附带请求体', example: "post('https://example.invalid/api', { page: 1 })"),
        ManualTableRow(name: 'fetchCodeByBrowser(url, opts)', detail: '唤起内嵌无头浏览器渲染重度混淆或校验页并返回 DOM', example: "fetchCodeByBrowser(MY_URL, {})"),
        ManualTableRow(name: 'getCookie(url) / setCookie(url, str)', detail: '读写指定域名持久化 Cookie 容器', example: "getCookie('https://example.invalid')"),
        ManualTableRow(name: 'setResult / setHomeResult / setSearchResult', detail: '提交渲染卡片数组至宿主 UI 层', example: 'setResult(d);'),
        ManualTableRow(name: 'addItemBefore / addItemAfter / setError', detail: '动态插卡或中断解析并展示可视化诊断卡片', example: "setError('接口返回空数据')"),
        ManualTableRow(name: 'base64Encode / base64Decode', detail: 'UTF-8 安全 Base64 编解码', example: "base64Decode('aGVsbG8=')"),
        ManualTableRow(name: 'md5 / sha1 / sha256', detail: '常见散列摘要函数', example: "md5('payload')"),
        ManualTableRow(name: 'aesEncode / aesDecode / rsaEncrypt', detail: 'AES 对称（CBC/ECB + PKCS7）与 RSA 公钥加密', example: "aesDecode(key, iv, cipher)"),
        ManualTableRow(name: 'getVar / putVar / clearVar', detail: '全局共享变量（跨规则持久化）', example: "putVar('tok', 'abc')"),
        ManualTableRow(name: 'getMyVar / putMyVar / clearMyVar', detail: '当前规则独占变量（推荐存清晰度/游标）', example: "putMyVar('line', '1')"),
        ManualTableRow(name: 'getItem / setItem / getPublicItem / setPublicItem', detail: '规则私有与公共键值项存储', example: "getItem('cfg', '')"),
        ManualTableRow(name: 'log / toast / confirm', detail: '调试日志输出与轻提示交互', example: 'log({ count: d.length })'),
      ],
    ),
    const ManualSection(
      id: 'hiker_globals',
      title: '五、沙箱全局运行期上下文变量',
      badge: 'Globals',
      summary: '每次进入规则入口前自动注入的只读环境变量，便于构造通用解析逻辑。',
      rows: [
        ManualTableRow(name: 'input', detail: '当前事件目标 URL 或上一节点传入数据对象'),
        ManualTableRow(name: 'MY_URL', detail: '当前规则执行时的完整请求地址（已替换占位符）'),
        ManualTableRow(name: 'MY_PAGE', detail: '当前分页页码（整型，从 1 开始）'),
        ManualTableRow(name: 'MY_CATE', detail: '当前激活分类标识（对应 class_url 项）'),
        ManualTableRow(name: 'MY_HOME', detail: '规则主入口基准地址'),
        ManualTableRow(name: 'MY_TYPE', detail: '当前阶段：home / search / detail / page'),
        ManualTableRow(name: 'MY_RULE', detail: '当前规则对象的完整元数据快照'),
        ManualTableRow(name: 'MY_PARAMS / params / MY_PRE_HTML', detail: '路由透传参数与预请求 HTML 内容'),
        ManualTableRow(name: 'MOBILE_UA / PC_UA', detail: '内置移动端与桌面端标准 User-Agent 字符串'),
      ],
    ),
    const ManualSection(
      id: 'hiker_lazy_and_headers',
      title: '六、@lazyRule 延迟解析与 @Headers 请求头透传',
      badge: 'Playback',
      summary: '选集阶段仅拼接延迟解析脚本，点击具体剧集时才执行请求获取直链，防止并发风暴与风控。',
      codeBlocks: [
        ManualCodeBlock(
          label: '标准 @lazyRule 模板（仅示例域名）',
          language: 'js',
          code: HikerRuleDevExamples.lazyRuleTemplate,
        ),
        ManualCodeBlock(
          label: '媒体请求头语法糖 (@Headers)',
          language: 'text',
          code: HikerRuleDevExamples.headersSugarExample,
        ),
      ],
      callout: '若防盗链站点需要自定义 Referer 或 User-Agent，在返回直链末尾拼接 @Referer=...&User-Agent=...，播放器内核会自动转为 HTTP 请求头。',
    ),
    const ManualSection(
      id: 'hiker_ui_flow',
      title: '七、UI 排版形态 (col_type) 与事件分发',
      badge: 'Rendering',
      summary: '渲染管线：交互更新上下文 → 沙箱执行 find_rule / detail_find_rule → setResult(d) → 按 col_type 排版 → 点击分发（详情 / @lazyRule / 音频 / 视频 / WebView）。',
      rows: [
        ManualTableRow(name: 'banner_carousel', detail: '21:9 沉浸大屏轮播，适合首页置顶推荐'),
        ManualTableRow(name: 'movie_3 / movie_2 / movie_1', detail: '竖版/通栏影视海报卡片（3 列 / 2 列 / 1 列）'),
        ManualTableRow(name: 'movie_1_vertical_pic', detail: '左海报右简介详情头部或搜索结果卡片'),
        ManualTableRow(name: 'pic_1_card', detail: '单张大图卡片，常用于专题或详情头图'),
        ManualTableRow(name: 'text_1 / text_3 / text_4', detail: '分节标题或 3/4 列网格选集按钮'),
        ManualTableRow(name: 'icon_4', detail: '一行 4 个应用功能入口金刚区'),
      ],
      bullets: [
        '点击普通链接或 hiker://page/：进入二级详情页并调用 detail_find_rule。',
        '点击含 @lazyRule= 链接：静默唤起微型沙箱计算播放直链后自动送入播放器。',
        '点击直链音频（含 #isMusic=true#）自动接管音频舞台；点击 M3U8/MP4 拉起视频播放器与弹幕引擎。',
      ],
    ),
    ManualSection(
      id: 'hiker_examples',
      title: '八、完整中立规则示例与常见避坑',
      badge: 'Examples',
      summary: '以下示例均使用 https://example.invalid 占位域名，可直接复制到编辑器或经 MCP validate_rule 校验。',
      codeBlocks: [
        ManualCodeBlock(
          label: '完整 HTML 规则（首页 + 搜索 + 详情 + lazyRule + 模块）',
          language: 'json',
          code: _pretty(HikerRuleDevExamples.minimalHtmlRule),
        ),
        ManualCodeBlock(
          label: '完整 JSON API 规则',
          language: 'json',
          code: _pretty(HikerRuleDevExamples.minimalJsonApiRule),
        ),
      ],
      bullets: HikerRuleDevExamples.commonPitfalls,
    ),
  ];
}
