import 'dart:async';
import 'package:flutter/material.dart';
import 'browser_captcha_modal.dart';
import 'headless_media_sniffer.dart';
import 'in_app_browser_page.dart';

export 'browser_captcha_modal.dart';
export 'headless_media_sniffer.dart';
export 'in_app_browser_page.dart';

/// 浏览器与无头嗅探过盾中枢中立别名
typedef BrowserService = HikerBrowserService;

/// 移动端内嵌浏览器与无头嗅探过盾中枢 (HikerBrowserService)
///
/// 核心能力已模块化拆解至 [BrowserCaptchaModal]、[HeadlessMediaSniffer] 与 [InAppBrowserPage]，
/// 本类作为统一门面保持 100% 调用契约兼容。
class HikerBrowserService {
  static final HikerBrowserService instance = HikerBrowserService._init();

  HikerBrowserService._init();

  /// 1. 人机验证过盾弹窗：支持加载进度条、Cookie+DOM 联合探针与双向凭证回填
  Future<bool> openCaptchaModal(
    BuildContext context, {
    required String url,
    String title = '安全人机验证',
    String? ruleTitle,
    String? ua,
    VoidCallback? onVerified,
  }) =>
      BrowserCaptchaModal.show(
        context,
        url: url,
        title: title,
        ruleTitle: ruleTitle,
        ua: ua,
        onVerified: onVerified,
      );

  static Duration ruleWebViewTimeout(Map<String, dynamic> options) =>
      HeadlessMediaSniffer.ruleWebViewTimeout(options);

  /// 2. 无头 WebView 加载页面并返回渲染源码或 checkJs 求值结果
  Future<({String html, String url, String cookie})> fetchCodeByWebView(
    String rawUrl,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) =>
      HeadlessMediaSniffer.fetchCodeByWebView(
        rawUrl,
        options,
        cancelled: cancelled,
        fallbackUa: fallbackUa,
      );

  /// 3. 无头静默嗅探目标页面的真实音视频播放直链（含 XHR/Fetch Hook 与广告过滤排序）
  Future<({String url, Map<String, String> headers})?> sniffMediaUrl({
    required String targetUrl,
    required Map<String, String> headers,
    required Future<void> cancelled,
  }) =>
      HeadlessMediaSniffer.sniffMediaUrl(
        targetUrl: targetUrl,
        headers: headers,
        cancelled: cancelled,
      );

  /// 4. 打开沉浸式内嵌浏览器（含前进/后退/刷新、深链拦截与多流嗅探选播）
  void openInAppBrowser(
    BuildContext context, {
    required String url,
    String? title,
    Function(String mediaUrl)? onMediaDetected,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => InAppBrowserPage(
          url: url,
          title: title,
          onMediaDetected: onMediaDetected,
        ),
      ),
    );
  }
}
