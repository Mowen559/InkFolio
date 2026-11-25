import 'parser/action_pipeline_splitter.dart';
import 'parser/hiker_action_models.dart';
import 'parser/navigation_action_parser.dart';
import 'parser/playback_payload_parser.dart';
import 'parser/script_action_parser.dart';

export 'parser/hiker_action_models.dart';

/// 海阔视界自定义协议与通用语义解析器 (100% 同构对齐 PC 端 hiker-action-router)
class HikerActionParser {
  static String decoded(dynamic value) =>
      NavigationActionParser.decoded(value);

  /// 智能拆解海阔多动作链 (以分号 ; 连接的多个动作序列)
  static List<String> splitActionPipeline(String rawUrl) =>
      ActionPipelineSplitter.splitActionPipeline(rawUrl);

  /// 解析脚本动作 (优先匹配 input/select/confirm 与 @lazyRule=@rule)
  static HikerScriptAction? parseScriptAction(String rawUrl) =>
      ScriptActionParser.parseScriptAction(rawUrl);

  /// 解析带有内联规则的二级页面导航 (@rule= 或 rule=)
  static HikerRuleNavAction? parseRuleAction(String rawUrl) =>
      ScriptActionParser.parseRuleAction(rawUrl);

  /// 解析导航动作
  static HikerNavigation parseNavigation(String rawUrl,
          {bool preferAudio = false}) =>
      NavigationActionParser.parseNavigation(rawUrl, preferAudio: preferAudio);

  static HikerNavigation? parseReaderNavigation(String rawUrl) =>
      NavigationActionParser.parseReaderNavigation(rawUrl);

  /// The same classification is used by rule results and WebView resources.
  static HikerNavigation? parseMediaNavigation(String rawUrl,
          {bool preferAudio = false}) =>
      PlaybackPayloadParser.parseMediaNavigation(rawUrl,
          preferAudio: preferAudio);

  /// 解析海阔多线路 / 多清晰度播放载荷 (兼容 {"urls":[...],"names":[...],"headers":[...]}、{"url":...} 及嵌套 data/result)
  static List<HikerPlaybackEntry> parsePlaybackPayload(
    String rawPayload, {
    String fallbackTitle = '默认线路',
  }) =>
      PlaybackPayloadParser.parsePlaybackPayload(rawPayload,
          fallbackTitle: fallbackTitle);

  /// 剥离海阔修饰符及请求头后缀 (;{Referer@...&&Origin@...} / ;{"User-Agent":...})，返回纯净播放地址与 HTTP Header 映射
  static HikerUrlWithHeaders extractUrlAndHeaders(
    String rawUrl, {
    Map<String, String>? initialHeaders,
  }) =>
      PlaybackPayloadParser.extractUrlAndHeaders(rawUrl,
          initialHeaders: initialHeaders);

  /// 判断 URL 是否以标准 URI Scheme 开头
  static bool isUriScheme(String rawUrl) =>
      ActionPipelineSplitter.isUriScheme(rawUrl);

  /// 判断 URL 是否为含有 input 变量的直接 JS 拼接表达式
  static bool isDirectInputJsUrl(String rawUrl) =>
      ActionPipelineSplitter.isDirectInputJsUrl(rawUrl);
}
