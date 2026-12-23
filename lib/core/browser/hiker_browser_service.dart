import 'dart:async';
import 'package:flutter/material.dart';
import '../router/hiker_action_parser.dart';
import 'service/captcha_modal_sheet.dart';
import 'service/headless_media_url_sniffer.dart';
import 'service/headless_webview_fetcher.dart';
import 'service/in_app_browser_scaffold.dart';

/// 移动端内嵌浏览器与无头嗅探过盾中枢 (HikerBrowserService)
///
/// 具备三大核心能力：
/// 1. 人机验证过盾门禁 (Captcha Pass-Gate)：Cloudflare 5秒盾 / 滑动拼图半屏浮层，滑完秒关并回填 Cookie；
/// 2. 无头嗅探引擎 (Headless Media Sniffer)：静默加载抓包，毫秒级提取混淆隐藏的 .m3u8 / .mp4 直链；
/// 3. 单网页小程序与完整网页浏览模式 (In-App Browser)。
class HikerBrowserService {
  static final HikerBrowserService instance = HikerBrowserService._init();

  HikerBrowserService._init();

  @visibleForTesting
  Future<({String url, Map<String, String> headers})?> Function(
    String targetUrl,
    Map<String, String> headers,
  )? debugSniffOverride;

  static final RegExp _directMediaReg = RegExp(
    r'(?:\.|\/|=)(?:m3u8|mp4|flv|mkv|webm|mov|ts|mp3|aac|flac|m4a)(?:[?#&";%@]|$)',
    caseSensitive: false,
  );
  static final RegExp _knownStreamCdnReg = RegExp(
    r'^https?:\/\/[^\/]*(?:douyinvod|bytevod|bilivideo|upos-)[^\/]*\/',
    caseSensitive: false,
  );
  static final RegExp _webPlayExtReg = RegExp(
    r'\.(?:html?|shtml|php|aspx?|jsp)$',
    caseSensitive: false,
  );
  static final RegExp _webPlayPathReg = RegExp(
    r'/(?:qkwplay|vod-play|vodplay)(?:/|$)|/(?:vod|play|watch)/\d+',
    caseSensitive: false,
  );

  /// 判断 URL 是否属于非直链 HTTP 网页（排除已知媒体后缀、回环代理与短视频直链 CDN）
  static bool needsHeadlessSniffing(String url) {
    final clean = url.split(';').first.split('#').first.trim().toLowerCase();
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) return false;
    if (clean.contains('127.0.0.1') || clean.contains('localhost')) return false;
    if (_directMediaReg.hasMatch(clean) ||
        clean.contains('.m3u8') ||
        clean.contains('.mp4') ||
        clean.contains('.flv') ||
        clean.contains('.mkv') ||
        clean.contains('.webm') ||
        clean.contains('.ts') ||
        clean.contains('.mov') ||
        clean.contains('/hls/') ||
        clean.contains('/video/tos/') ||
        clean.contains('mime_type=video') ||
        _knownStreamCdnReg.hasMatch(clean)) {
      return false;
    }
    return true;
  }

  /// 判断播放目标是否为需无头嗅探的网页播放页（兼容显式 video:// 协议与 /vod-play/ 等无后缀伪静态地址）
  static bool isWebVideoPage(String raw) {
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    final hasVideoProto = lower.startsWith('video://') || lower.startsWith('hiker://video');
    var inner = trimmed;
    if (lower.startsWith('video://')) {
      inner = trimmed.substring('video://'.length);
    } else if (lower.startsWith('hiker://video')) {
      final suffix = trimmed.substring('hiker://video'.length);
      inner = suffix.startsWith('?url=') ? (Uri.tryParse(trimmed)?.queryParameters['url'] ?? suffix) : suffix;
    }
    final cleanTarget = HikerActionParser.extractUrlAndHeaders(inner).url.trim();
    if (!needsHeadlessSniffing(cleanTarget)) return false;
    if (hasVideoProto) return true;
    final path = Uri.tryParse(cleanTarget)?.path ?? '';
    return _webPlayExtReg.hasMatch(path) || _webPlayPathReg.hasMatch(path);
  }

  /// 1. 人机验证过盾弹窗：以底部 Modal 或大屏对话框呈现，探针实时感知，过盾后自动捕获 Cookie 并关闭
  Future<bool> openCaptchaModal(
    BuildContext context, {
    required String url,
    String title = '安全人机验证',
    String? ruleTitle,
    String? ua,
    VoidCallback? onVerified,
  }) =>
      CaptchaModalSheet.show(
        context,
        url: url,
        title: title,
        ruleTitle: ruleTitle,
        ua: ua,
        onVerified: onVerified,
      );

  static Duration ruleWebViewTimeout(Map<String, dynamic> options) =>
      HeadlessWebViewFetcher.ruleWebViewTimeout(options);

  static Duration ruleWebViewCheckInterval(Map<String, dynamic> options) =>
      HeadlessWebViewFetcher.ruleWebViewCheckInterval(options);

  /// 对齐海阔 V8.81 `executeWebRule(url, rule, options)` / `ewr`：
  /// 在真实 WebView 中加载页面并按 `checkTime` 轮询执行 `rule` 直至返回有效结果或超时。
  Future<({String html, String url, String cookie})> executeWebRule(
    String rawUrl,
    String rule,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) =>
      HeadlessWebViewFetcher.executeWebRule(
        rawUrl,
        rule,
        options,
        cancelled: cancelled,
        fallbackUa: fallbackUa,
      );

  /// Loads a rule URL in the platform WebView and returns the rendered source
  /// (or a result produced by its checkJs callback).
  Future<({String html, String url, String cookie})> fetchCodeByWebView(
    String rawUrl,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) =>
      HeadlessWebViewFetcher.fetchCodeByWebView(
        rawUrl,
        options,
        cancelled: cancelled,
        fallbackUa: fallbackUa,
      );

  /// Resolves video URLs that require a page to run before issuing media requests.
  Future<({String url, Map<String, String> headers})?> sniffMediaUrl({
    required String targetUrl,
    required Map<String, String> headers,
    required Future<void> cancelled,
    String? innerJs,
  }) =>
      debugSniffOverride != null
          ? debugSniffOverride!(targetUrl, headers)
          : HeadlessMediaUrlSniffer.sniffMediaUrl(
              targetUrl: targetUrl,
              headers: headers,
              cancelled: cancelled,
              innerJs: innerJs,
            );

  /// 3. 打开全屏内嵌浏览器 (InAppBrowser)
  void openInAppBrowser(
    BuildContext context, {
    required String url,
    String? title,
    Function(String mediaUrl)? onMediaDetected,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => InAppBrowserScaffold(
          url: url,
          title: title,
          onMediaDetected: onMediaDetected,
        ),
      ),
    );
  }
}
