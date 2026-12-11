import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'cloud_auth_service.dart';

typedef WebViewCookieWriter = Future<void> Function({
  required WebUri url,
  required String name,
  required String value,
  required String domain,
  required String path,
  required bool isSecure,
  required bool isHttpOnly,
});

/// 端内 WebView OIDC 单点登录会话桥接器
///
/// 将已登录的 DeepCloud Access Token 同步到活动 WebView 的 Cookie 容器中，
/// 使小程序在端内跳转到平台 `/oauth2/authorize` 时可直接完成免登。
class OidcWebviewBridge {
  OidcWebviewBridge({
    WebViewCookieWriter? cookieWriter,
    bool Function()? isWindowsChecker,
    CloudAuthService? authService,
  })  : _cookieWriter = cookieWriter,
        _isWindowsChecker = isWindowsChecker,
        _authService = authService;

  static final OidcWebviewBridge instance = OidcWebviewBridge();
  static const String accessTokenCookieName = 'deepcloud_access_token';

  final WebViewCookieWriter? _cookieWriter;
  final bool Function()? _isWindowsChecker;
  final CloudAuthService? _authService;

  bool get _isWindows => _isWindowsChecker != null ? _isWindowsChecker!() : Platform.isWindows;
  CloudAuthService get _auth => _authService ?? CloudAuthService.instance;

  /// 判断目标 URI 是否为当前墨海服务的 OIDC 授权或登录端点
  bool isPlatformAuthorizeUri(Uri? uri) {
    if (uri == null) return false;
    final serverUri = Uri.tryParse(_auth.serverBaseUrl);
    if (serverUri == null || serverUri.host.isEmpty) return false;
    if (uri.host.toLowerCase() != serverUri.host.toLowerCase()) return false;
    final p = uri.path;
    return p.startsWith('/oauth2/authorize') || p.startsWith('/oauth2/consent') || p == '/login';
  }

  /// 将当前登录态写入活动 WebView Cookie 容器（严格遵守 Windows 活动视窗守卫）
  Future<bool> syncSessionCookie({Uri? targetUri, bool hasActiveWebView = false}) async {
    if (_isWindows && !hasActiveWebView) return false;
    final token = _auth.token?.trim() ?? '';
    if (!_auth.isLoggedIn || token.isEmpty) return false;
    final serverUri = Uri.tryParse(_auth.serverBaseUrl);
    if (serverUri == null || serverUri.host.isEmpty) return false;
    if (targetUri != null &&
        targetUri.host.isNotEmpty &&
        targetUri.host.toLowerCase() != serverUri.host.toLowerCase()) {
      return false;
    }

    try {
      final writer = _cookieWriter ?? _defaultCookieWriter;
      await writer(
        url: WebUri('${serverUri.scheme}://${serverUri.host}${serverUri.hasPort ? ':${serverUri.port}' : ''}'),
        name: accessTokenCookieName,
        value: token,
        domain: serverUri.host,
        path: '/',
        isSecure: serverUri.scheme.toLowerCase() == 'https',
        isHttpOnly: true,
      );
      return true;
    } catch (e) {
      debugPrint('[OidcWebviewBridge] 同步 OIDC 会话 Cookie 失败: $e');
      return false;
    }
  }

  /// 若目标 URL 是平台 OIDC 授权端点则同步 Cookie（供 shouldOverrideUrlLoading 使用）
  void syncIfAuthorizeUrl(Uri? uri, {bool hasActiveWebView = false}) {
    if (isPlatformAuthorizeUri(uri)) {
      syncSessionCookie(targetUri: uri, hasActiveWebView: hasActiveWebView);
    }
  }

  Future<void> _defaultCookieWriter({
    required WebUri url,
    required String name,
    required String value,
    required String domain,
    required String path,
    required bool isSecure,
    required bool isHttpOnly,
  }) {
    return CookieManager.instance().setCookie(
      url: url,
      name: name,
      value: value,
      domain: domain,
      path: path,
      isSecure: isSecure,
      isHttpOnly: isHttpOnly,
    );
  }
}
