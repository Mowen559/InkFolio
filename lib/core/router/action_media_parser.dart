import 'action_models.dart';
import 'parser/playback_payload_parser.dart';
import 'parser/script_action_parser.dart';

/// 动作路由音视频多媒体嗅探与请求头解析器（统一委托 PlaybackPayloadParser，消除重复实现）
class ActionMediaParser {
  static RegExp get audioMarker => PlaybackPayloadParser.audioMarkerExposed;
  static RegExp get videoMarker => PlaybackPayloadParser.videoMarkerExposed;
  static RegExp get audioProtocol => PlaybackPayloadParser.audioProtocolExposed;
  static RegExp get videoProtocol => PlaybackPayloadParser.videoProtocolExposed;

  /// 快速判断是否为音视频多媒体直链
  static bool isMediaUrl(String rawUrl) => parseMediaNavigation(rawUrl) != null;

  /// 判断字符串是否为 JSON 对象或数组
  static bool isJsonPayload(String text) => ScriptActionParser.isJsonPayload(text);

  /// 解析多媒体导航动作
  static HikerNavigation? parseMediaNavigation(
    String rawUrl, {
    bool preferAudio = false,
    HikerScriptAction? Function(String)? scriptActionParser,
  }) =>
      PlaybackPayloadParser.parseMediaNavigation(
        rawUrl,
        preferAudio: preferAudio,
        scriptActionParser: scriptActionParser,
      );

  /// 解析多线路/多清晰度播放载荷 (兼容 {"urls":[...],"names":[...],"headers":[...]}、{"url":...} 等)
  static List<HikerPlaybackEntry> parsePlaybackPayload(
    String rawPayload, {
    String fallbackTitle = '默认线路',
    HikerScriptAction? Function(String)? scriptActionParser,
  }) =>
      PlaybackPayloadParser.parsePlaybackPayload(
        rawPayload,
        fallbackTitle: fallbackTitle,
        scriptActionParser: scriptActionParser,
      );

  /// 剥离修饰符及请求头后缀 (;{Referer@...} / ;{"User-Agent":...})，返回纯净播放地址与 HTTP Header
  static HikerUrlWithHeaders extractUrlAndHeaders(
    String rawUrl, {
    Map<String, String>? initialHeaders,
    HikerScriptAction? Function(String)? scriptActionParser,
  }) =>
      PlaybackPayloadParser.extractUrlAndHeaders(
        rawUrl,
        initialHeaders: initialHeaders,
      );
}
