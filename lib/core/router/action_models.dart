import 'hiker_action_parser.dart' show HikerScriptAction, HikerRuleNavAction;
export 'hiker_action_parser.dart' show HikerScriptAction, HikerRuleNavAction;

/// 剥离自定义 Header 后缀后的纯净 URL 与请求头集合
class HikerUrlWithHeaders {
  final String url;
  final Map<String, String> headers;

  const HikerUrlWithHeaders({
    required this.url,
    required this.headers,
  });
}

/// 多线路/多画质播放载荷条目 (支持 {"urls":[...],"names":[...],"headers":[...]} 等格式)
class HikerPlaybackEntry {
  final String url;
  final String label;
  final Map<String, String> headers;
  final String? rawUrl;

  const HikerPlaybackEntry({
    required this.url,
    required this.label,
    this.headers = const {},
    this.rawUrl,
  });
}

/// 动作协议解析结果类型
enum HikerActionKind {
  script,
  navigation,
}

/// 导航动作种类
enum HikerNavKind {
  search,
  editFile,
  openFile,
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
    this.payload,
    this.token,
    this.rawUrl,
    this.picUrls,
  });

  @override
  String toString() => 'HikerNavigation(kind: $kind, url: $url)';
}

/// 下拉选择结果数据模型
class HikerSelectResult {
  final String value;
  final int index;
  final String? title;

  const HikerSelectResult({
    required this.value,
    required this.index,
    this.title,
  });

  String get effectiveTitle => title ?? value;
}

// 统一去品牌化泛型别名 (供未来通用多规则引擎平滑过渡)
typedef UrlWithHeaders = HikerUrlWithHeaders;
typedef PlaybackEntry = HikerPlaybackEntry;
typedef ActionKind = HikerActionKind;
typedef ScriptAction = HikerScriptAction;
typedef RuleNavAction = HikerRuleNavAction;
typedef NavKind = HikerNavKind;
typedef NavigationAction = HikerNavigation;
typedef SelectResult = HikerSelectResult;
