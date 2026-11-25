import 'dart:async';
import 'package:flutter/material.dart';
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
  }) =>
      HeadlessMediaUrlSniffer.sniffMediaUrl(
        targetUrl: targetUrl,
        headers: headers,
        cancelled: cancelled,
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
