import 'dart:convert';

/// 清洗海阔 HTTP Header 值：还原海阔规则惯用全角转义 `；；` -> `;` 并剔除换行防注入
String sanitizeHikerHeaderValue(String raw) =>
    raw.replaceAll('；；', ';').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

/// 判断字符串是否仅包含合法 HTTP Header 可打印 ASCII/ISO-8859-1 字符
bool isSafeHttpHeaderValue(String value) {
  for (int i = 0; i < value.length; i++) {
    final code = value.codeUnitAt(i);
    if ((code < 0x20 && code != 0x09) || code > 0xFF) return false;
  }
  return true;
}

/// 海阔外挂字幕条目模型
class HikerSubtitleItem {
  final String title;
  final String url;

  const HikerSubtitleItem({
    required this.title,
    required this.url,
  });
}

/// 剥离海阔自定义 Header 后缀后的纯净 URL 与请求头集合
class HikerUrlWithHeaders {
  final String url;
  final Map<String, String> headers;
  final String? lyric;
  final List<HikerSubtitleItem> subtitles;

  const HikerUrlWithHeaders({
    required this.url,
    required this.headers,
    this.lyric,
    this.subtitles = const [],
  });
}

/// 海阔多线路/多画质播放载荷条目 (支持 {"urls":[...],"audioUrls":[...],"names":[...],"headers":[...]} 等格式)
class HikerPlaybackEntry {
  final String url;
  final String label;
  final Map<String, String> headers;
  final String? rawUrl;
  final String? audioUrl;
  final String? lyric;
  final List<HikerSubtitleItem> subtitles;

  const HikerPlaybackEntry({
    required this.url,
    required this.label,
    this.headers = const {},
    this.rawUrl,
    this.audioUrl,
    this.lyric,
    this.subtitles = const [],
  });
}

/// 动作协议解析结果类型
enum HikerActionKind {
  script,
  navigation,
}

/// 脚本动作模型 (@lazyRule, @rule, input://, select://, confirm://)
class HikerScriptAction {
  final String baseUrl;
  final String code;
  final String
      marker; // 'lazyRule' | 'rule' | 'webLazyRule' | 'input' | 'select' | 'confirm'
  final Map<String, dynamic>? extra;
  final bool isSelector;

  String get executionCode => isSelector
      ? 'return pd(request(input), ${jsonEncode(code)}, input);'
      : code;

  HikerScriptAction({
    required this.baseUrl,
    required this.code,
    required this.marker,
    this.extra,
    this.isSelector = false,
  });

  @override
  String toString() =>
      'HikerScriptAction(marker: $marker, baseUrl: $baseUrl, code: ${code.length > 40 ? '${code.substring(0, 40)}...' : code})';
}

/// 二级页面内联规则模型 (@rule=)
class HikerRuleNavAction {
  final String targetUrl;
  final String inlineRule;

  const HikerRuleNavAction({
    required this.targetUrl,
    required this.inlineRule,
  });

  @override
  String toString() =>
      'HikerRuleNavAction(targetUrl: $targetUrl, inlineRule: ${inlineRule.length > 30 ? inlineRule.substring(0, 30) : inlineRule})';
}

/// 导航动作种类
enum HikerNavKind {
  search,
  editFile,
  openFile,
  fileSelect,
  download,
  magnet,
  webview,
  browser,
  captcha,
  page,
  rule,
  rulePayload,
  ruleToken,
  collection,
  explore,
  localMedia,
  jsPlugin,
  filter,
  video,
  audio,
  novel,
  txt,
  comic,
  toast,
  copy,
  share,
  pics,
  back,
  unknown,
}

/// 导航动作模型
class HikerNavigation {
  final HikerNavKind kind;
  final String url;
  final String? keyword;
  final String? ruleTitle;
  final String? postRun;
  final String? filterKind;
  final String? filterValue;
  final String? filePath;
  final String? callbackJs;
  final Map<String, dynamic>? payload;
  final String? token;
  final String? rawUrl;
  final List<String>? picUrls;

  HikerNavigation({
    required this.kind,
    required this.url,
    this.keyword,
    this.ruleTitle,
    this.postRun,
    this.filterKind,
    this.filterValue,
    this.filePath,
    this.callbackJs,
    this.payload,
    this.token,
    this.rawUrl,
    this.picUrls,
  });

  @override
  String toString() => 'HikerNavigation(kind: $kind, url: $url)';
}
