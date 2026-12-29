import 'dart:io';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../core/browser/headless_media_sniffer.dart';
import '../../../core/browser/service/headless_webview_fetcher.dart';
import '../../../core/network/http_client.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/router/hiker_action_parser.dart';

/// 内嵌 WebView 配置解析器与多流嗅探池
///
/// 职责：
/// 1. 统一解析规则 `extra` 配置（UA 模式、自定义请求头、广告拦截规则、提前/延迟注入脚本、沉浸工具栏与自动起播策略）；
/// 2. 维护去重、过滤广告/探针流并按清晰度/协议优先级排序的多流媒体池 [SniffedMediaPool]。
class EmbeddedWebviewConfig {
  final String cleanUrl;
  final Map<String, String> headers;
  final bool defaultDesktopUa;
  final String? customUa;
  final List<String> blockRules;
  final bool blockStaticAssets;
  final String? onLoadStartJs;
  final String? onLoadStopJs;
  final bool showToolbar;
  final bool showProgress;
  final bool canBack;
  final bool autoPlaySniffed;

  const EmbeddedWebviewConfig({
    required this.cleanUrl,
    required this.headers,
    required this.defaultDesktopUa,
    required this.customUa,
    required this.blockRules,
    required this.blockStaticAssets,
    required this.onLoadStartJs,
    required this.onLoadStopJs,
    required this.showToolbar,
    this.showProgress = true,
    this.canBack = false,
    required this.autoPlaySniffed,
  });

  static final RegExp _jsPrefixReg = RegExp(r'^\s*\.?js:\s*', caseSensitive: false);

  /// 从原始 URL 与规则 `extra` 解析完整配置
  factory EmbeddedWebviewConfig.fromRaw({
    required String rawUrl,
    Map<String, dynamic>? extra,
    bool? isDesktopPlatformOverride,
    bool? showToolbarOverride,
  }) {
    final parsed = AppHttpClient.parseHikerUrl(rawUrl.trim());
    final map = extra ?? const <String, dynamic>{};

    final mergedHeaders = <String, String>{
      for (final e in parsed.headers.entries) e.key: e.value.toString(),
    };
    final rawHeaderObj = map['headers'] ?? map['header'];
    if (rawHeaderObj is Map) {
      for (final e in rawHeaderObj.entries) {
        final k = e.key.toString().trim();
        if (k.isNotEmpty) mergedHeaders[k] = e.value?.toString() ?? '';
      }
    }

    final isDesktopPlatform = isDesktopPlatformOverride ??
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final uaState = _parseUa(map, mergedHeaders, isDesktopPlatform);

    final rawJs = _normalizeJs(map['js']?.toString());
    final loadingInject = map['jsLoadingInject'];
    String? startJs;
    String? stopJs = rawJs;
    if (loadingInject == true) {
      startJs = rawJs;
      stopJs = null;
    } else if (loadingInject is String && loadingInject.trim().isNotEmpty) {
      startJs = _normalizeJs(loadingInject);
    }

    final toolbarVisible = showToolbarOverride ?? _parseShowToolbar(map);
    final showProgressFlag = _parseBool(map['showProgress'], fallback: true);
    final canBackFlag = _parseBool(map['canBack'], fallback: false);
    final autoPlay = _parseBool(
      map['autoPlaySniffed'] ?? map['autoPlay'],
      fallback: true,
    );

    return EmbeddedWebviewConfig(
      cleanUrl: parsed.url.isNotEmpty ? parsed.url : rawUrl.trim(),
      headers: Map.unmodifiable(mergedHeaders),
      defaultDesktopUa: uaState.isDesktop,
      customUa: uaState.customUa,
      blockRules: List.unmodifiable(_parseBlockRules(map['blockRules'])),
      blockStaticAssets: map['blockStaticAssets'] == true,
      onLoadStartJs: startJs,
      onLoadStopJs: stopJs,
      showToolbar: toolbarVisible,
      showProgress: showProgressFlag,
      canBack: canBackFlag,
      autoPlaySniffed: autoPlay,
    );
  }

  /// 计算当前生效的 User-Agent
  String resolveEffectiveUa({required bool isDesktopUa, String? customUaOverride}) {
    final activeCustom = customUaOverride ?? customUa;
    if (activeCustom != null && activeCustom.isNotEmpty) return activeCustom;
    return isDesktopUa ? AppHttpClient.defaultDesktopUa : AppHttpClient.defaultUa;
  }

  /// 构建带自定义请求头的初始 URLRequest
  URLRequest buildInitialRequest() {
    return URLRequest(
      url: WebUri(cleanUrl),
      headers: headers.isEmpty ? null : headers,
    );
  }

  /// 生成纯 Dart 跨平台 URL 拦截正则列表（不触碰原生平台枚举）
  List<String> buildBlockUrlFilterPatterns() {
    final patterns = <String>[];
    for (final rule in blockRules) {
      final pattern = _toUrlFilterPattern(rule);
      if (pattern.isNotEmpty) patterns.add(pattern);
    }
    if (blockStaticAssets) {
      patterns.add(r'.*\.(?:png|jpe?g|gif|webp|ico|svg|ttf|woff2?)(?:\?.*)?$');
    }
    return patterns;
  }

  /// 构建广告与追踪拦截器列表（Windows / Linux 安全跳过原生 ContentBlockerActionType.BLOCK）
  List<ContentBlocker> buildContentBlockers() {
    if (!HeadlessWebViewFetcher.supportsContentBlockers) return const <ContentBlocker>[];
    return [
      for (final pattern in buildBlockUrlFilterPatterns())
        ContentBlocker(
          trigger: ContentBlockerTrigger(urlFilter: pattern),
          action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
        ),
    ];
  }

  static ({bool isDesktop, String? customUa}) _parseUa(
    Map<String, dynamic> map,
    Map<String, String> headers,
    bool isDesktopPlatform,
  ) {
    final headerUa = headers.entries
        .where((e) => const {'user-agent', 'ua'}.contains(e.key.toLowerCase()))
        .map((e) => e.value)
        .firstOrNull;
    final rawUa = (map['ua'] ??
            map['UA'] ??
            map['User-Agent'] ??
            map['user-agent'] ??
            headerUa)
        ?.toString()
        .trim();

    if (rawUa == null || rawUa.isEmpty) {
      return (isDesktop: isDesktopPlatform, customUa: null);
    }
    final lower = rawUa.toLowerCase();
    if (lower == 'auto' || lower == 'system' || lower == 'default') {
      return (isDesktop: isDesktopPlatform, customUa: null);
    }
    if (lower == 'pc' || lower == 'pc_ua' || lower == 'desktop') {
      return (isDesktop: true, customUa: null);
    }
    if (lower == 'mobile' || lower == 'phone' || lower == 'mobile_ua') {
      return (isDesktop: false, customUa: null);
    }
    final looksDesktop = rawUa.contains('Windows') ||
        rawUa.contains('Macintosh') ||
        rawUa.contains('x86_64') ||
        rawUa.contains('WOW64');
    return (isDesktop: looksDesktop, customUa: rawUa);
  }

  static String? _normalizeJs(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceFirst(_jsPrefixReg, '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static bool _parseShowToolbar(Map<String, dynamic> map) {
    if (map.containsKey('showToolbar')) {
      return _parseBool(map['showToolbar'], fallback: true);
    }
    if (map.containsKey('hideToolbar')) {
      return !_parseBool(map['hideToolbar'], fallback: false);
    }
    return true;
  }

  static bool _parseBool(dynamic val, {required bool fallback}) {
    if (val is bool) return val;
    if (val is num) return val != 0;
    if (val is String) {
      final lower = val.trim().toLowerCase();
      if (lower == 'true' || lower == '1' || lower == 'yes') return true;
      if (lower == 'false' || lower == '0' || lower == 'no') return false;
    }
    return fallback;
  }

  static List<String> _parseBlockRules(dynamic raw) {
    if (raw is List) {
      return raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return raw
          .split(RegExp(r'[\n,;]+'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return const [];
  }

  static String _toUrlFilterPattern(String rule) {
    final trimmed = rule.trim();
    if (trimmed.isEmpty) return '';
    // 支持显式通配符（如 *.doubleclick.net*）或字面量安全转义
    if (trimmed.contains('*')) {
      return trimmed.split('*').map(RegExp.escape).join('.*');
    }
    return '.*${RegExp.escape(trimmed)}.*';
  }
}

/// 嗅探到的多流去重与优先级优选池
class SniffedMediaPool {
  final List<String> _orderedStreams = [];
  final Set<String> _seen = {};
  bool _autoCallbackDispatched = false;

  List<String> get streams => List.unmodifiable(_orderedStreams);
  String? get bestStream => _orderedStreams.isEmpty ? null : _orderedStreams.first;
  int get length => _orderedStreams.length;
  bool get isEmpty => _orderedStreams.isEmpty;
  bool get autoCallbackDispatched => _autoCallbackDispatched;

  void markAutoCallbackDispatched() => _autoCallbackDispatched = true;

  void clear() {
    _orderedStreams.clear();
    _seen.clear();
    _autoCallbackDispatched = false;
  }

  /// 尝试吸收候选流地址：过滤广告/探针流、解包播放壳并按优先级重排。
  /// 若产生新的有效正片流，返回标准化后的地址，否则返回 null。
  String? record(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;

    // 使用 HeadlessMediaSniffer 统一广告/探针过滤与嵌套流解包
    final candidate = HeadlessMediaSniffer.pickBestMediaStream([trimmed]) ??
        (_isFallbackDirectMedia(trimmed) ? trimmed : null);
    if (candidate == null || !_seen.add(candidate)) return null;

    _orderedStreams.add(candidate);
    final best = HeadlessMediaSniffer.pickBestMediaStream(_orderedStreams);
    if (best != null && _orderedStreams.remove(best)) {
      _orderedStreams.insert(0, best);
    }
    return candidate;
  }

  static bool _isFallbackDirectMedia(String url) {
    final parsed = HikerActionParser.parseMediaNavigation(url);
    if (parsed == null) return false;
    final lower = url.toLowerCase();
    return !lower.contains('doubleclick') &&
        !lower.contains('googlesyndication') &&
        !lower.contains('/ads/') &&
        !lower.contains('preroll') &&
        !lower.contains('speedtest') &&
        !lower.contains('blank.mp4');
  }

  /// 生成便于用户识别的流标签（协议类型 + 域名）
  static String formatTag(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.m3u8') || lower.contains('/hls/') || lower.contains('getm3u8')) {
      return 'HLS';
    }
    if (lower.contains('.mpd')) return 'DASH';
    if (lower.contains('.mp4')) return 'MP4';
    if (lower.contains('.flv')) return 'FLV';
    if (lower.contains('.mkv')) return 'MKV';
    if (lower.contains('.webm')) return 'WEBM';
    if (lower.contains('.mp3') || lower.contains('.flac') || lower.contains('.m4a')) {
      return 'AUDIO';
    }
    return 'STREAM';
  }

  static String shortLabel(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    return seg.isNotEmpty ? '${uri.host}/…/$seg' : uri.host;
  }

  /// 对 `#EXT-X-STREAM-INF` Master M3U8 文本按最高 `BANDWIDTH` 挑选子流 URL
  static String selectHighestBandwidthVariant(
    String masterPlaylistContent,
    String baseUrl, {
    Map<String, String> headers = const {},
  }) {
    if (!masterPlaylistContent.contains('#EXT-X-STREAM-INF')) return baseUrl;
    final tracks = M3u8QualityService.instance.parseMasterPlaylist(
      masterPlaylistContent,
      baseUrl,
      headers: headers,
    );
    return tracks.isNotEmpty ? tracks.first.url : baseUrl;
  }
}
