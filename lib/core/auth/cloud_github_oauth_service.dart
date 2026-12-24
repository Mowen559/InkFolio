import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'cloud_auth_email_helper.dart';
import 'cloud_auth_service.dart';
import 'cloud_auth_token_helper.dart';

enum GitHubLoginStatus { success, bindingRequired, cancelled, failed }

class GitHubLoginResult {
  final GitHubLoginStatus status;
  final String? bindingTicket;
  final String? message;

  const GitHubLoginResult._(this.status, {this.bindingTicket, this.message});
  factory GitHubLoginResult.success() => const GitHubLoginResult._(GitHubLoginStatus.success);
  factory GitHubLoginResult.cancelled() => const GitHubLoginResult._(GitHubLoginStatus.cancelled);
  factory GitHubLoginResult.bindingRequired(String ticket) =>
      GitHubLoginResult._(GitHubLoginStatus.bindingRequired, bindingTicket: ticket);
  factory GitHubLoginResult.failed(String message) =>
      GitHubLoginResult._(GitHubLoginStatus.failed, message: message);
}

class GitHubCallbackParams {
  final String? code;
  final String? state;
  final String? error;
  final String? errorDescription;

  const GitHubCallbackParams({this.code, this.state, this.error, this.errorDescription});

  bool get hasCode => (code?.isNotEmpty ?? false) && (state?.isNotEmpty ?? false);
  bool get hasError => error?.isNotEmpty ?? false;
}

class SocialBindingInfo {
  final String provider;
  final String? email;
  final String? createdAt;
  final String? lastLoginAt;

  const SocialBindingInfo({
    required this.provider,
    this.email,
    this.createdAt,
    this.lastLoginAt,
  });

  factory SocialBindingInfo.fromJson(Map<String, dynamic> json) => SocialBindingInfo(
        provider: json['provider']?.toString() ?? '',
        email: json['email']?.toString(),
        createdAt: json['createdAt']?.toString(),
        lastLoginAt: json['lastLoginAt']?.toString(),
      );
}

class GitHubStarStatus {
  final String repo;
  final bool connected;
  final bool canStar;
  final bool starred;
  final String message;

  const GitHubStarStatus({
    required this.repo,
    required this.connected,
    required this.canStar,
    required this.starred,
    this.message = '',
  });

  factory GitHubStarStatus.fromJson(Map<String, dynamic> json) => GitHubStarStatus(
        repo: json['repo']?.toString() ?? '',
        connected: json['connected'] == true,
        canStar: json['canStar'] == true,
        starred: json['starred'] == true,
        message: json['message']?.toString() ?? '',
      );
}

/// 客户端 GitHub OAuth PKCE 登录服务（完全复用线上 `/api/v1/iam/auth/social/github/*`）
class CloudGitHubOAuthService {
  CloudGitHubOAuthService._();

  static const String defaultRedirectUri = String.fromEnvironment(
    'DEEPCLOUD_GITHUB_REDIRECT_URI',
    defaultValue: 'https://mowen.cc.cd/api/v1/iam/auth/social/github/callback',
  );

  static final Random _rng = Random.secure();

  static String _randomToken(int bytes) {
    final buf = List<int>.generate(bytes, (_) => _rng.nextInt(256));
    return base64Url.encode(buf).replaceAll('=', '');
  }

  /// 生成符合 RFC 7636 的 S256 PKCE 密钥对
  static ({String verifier, String challenge}) generatePkcePair() {
    final verifier = _randomToken(48);
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    return (verifier: verifier, challenge: challenge);
  }

  static String generateNonce() => _randomToken(24);

  /// 拦截内置 WebView 中的回调跳转（兼容 HTTPS 后端回调与 `deepcloud://` 深链）
  static GitHubCallbackParams? tryParseCallbackUri(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return null;
    final isBackendCallback = (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.path.endsWith('/api/v1/iam/auth/social/github/callback');
    final isSchemeCallback =
        uri.scheme == 'deepcloud' && uri.host == 'auth' && uri.path == '/oidc/callback';
    if (!isBackendCallback && !isSchemeCallback) return null;
    return GitHubCallbackParams(
      code: uri.queryParameters['code']?.trim(),
      state: uri.queryParameters['state']?.trim(),
      error: uri.queryParameters['error']?.trim(),
      errorDescription: uri.queryParameters['error_description']?.trim(),
    );
  }

  static Future<({String authorizationUrl, String state})> requestAuthUrl({
    required Dio dio,
    required String serverBaseUrl,
    required String nonce,
    required String codeChallenge,
    String redirectUri = defaultRedirectUri,
    bool starScope = false,
  }) async {
    final resp = await dio.get(
      '$serverBaseUrl/api/v1/iam/auth/social/github/auth-url',
      queryParameters: {
        'nonce': nonce,
        'codeChallenge': codeChallenge,
        'redirectUri': redirectUri,
        if (starScope) 'starScope': 'true',
      },
    );
    final body = resp.data;
    final data = (body is Map && body['data'] is Map) ? body['data'] as Map : body as Map?;
    final authUrl = data?['authorizationUrl']?.toString().trim() ?? '';
    final state = data?['state']?.toString().trim() ?? '';
    if (authUrl.isEmpty || state.isEmpty) {
      final msg = (body is Map ? (body['message'] ?? body['msg']) : null)?.toString();
      throw Exception(msg?.isNotEmpty == true ? msg! : '获取 GitHub 授权地址失败');
    }
    return (authorizationUrl: authUrl, state: state);
  }

  /// 轮询系统浏览器授权回调结果（一次性消费，绑定 `state` + `codeChallenge`）
  static Future<GitHubCallbackParams?> pollCallback({
    required Dio dio,
    required String serverBaseUrl,
    required String state,
    required String codeChallenge,
  }) async {
    final resp = await dio.get(
      '$serverBaseUrl/api/v1/iam/auth/social/github/poll',
      queryParameters: {
        'state': state,
        'codeChallenge': codeChallenge,
      },
    );
    final body = resp.data;
    final data = (body is Map && body['data'] is Map) ? body['data'] as Map : body as Map?;
    final status = data?['status']?.toString().toUpperCase() ?? 'PENDING';
    if (status == 'PENDING') return null;
    if (status == 'READY') {
      return GitHubCallbackParams(
        code: data?['code']?.toString().trim(),
        state: state,
      );
    }
    return GitHubCallbackParams(
      error: data?['error']?.toString().trim() ?? 'oauth_error',
      errorDescription: data?['errorDescription']?.toString().trim(),
      state: state,
    );
  }

  static Future<GitHubLoginResult> exchangeCallback({
    required CloudAuthService auth,
    required Dio dio,
    required String code,
    required String state,
    required String codeVerifier,
  }) async {
    final serverBaseUrl = auth.serverBaseUrl;
    try {
      final devCtx = await CloudAuthTokenHelper.resolveDeviceContext();
      final resp = await dio.post(
        '$serverBaseUrl/api/v1/iam/auth/social/github/callback',
        options: Options(headers: {'X-DeepCloud-Client': devCtx.clientHeader}),
        data: {
          'code': code,
          'state': state,
          'codeVerifier': codeVerifier,
          'device': devCtx.device,
        },
      );
      return await _handleTokenResponse(auth, resp.data);
    } catch (e) {
      final msg = CloudAuthEmailHelper.extractErrorMessage(
        e,
        serverBaseUrl: serverBaseUrl,
        fallback: 'GitHub 登录失败，请稍后重试',
      );
      final ticket = _extractBindingTicket(msg);
      if (ticket != null) return GitHubLoginResult.bindingRequired(ticket);
      return GitHubLoginResult.failed(msg);
    }
  }

  static Future<bool> sendBindingEmailCode({
    required Dio dio,
    required String serverBaseUrl,
    required String ticket,
  }) async {
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/iam/auth/social/binding/$ticket/email-code',
    );
    final body = resp.data;
    return body is! Map || '${body['code'] ?? '200'}' == '200' || body['code'] == 0;
  }

  static Future<GitHubLoginResult> confirmBinding({
    required CloudAuthService auth,
    required Dio dio,
    required String ticket,
    required String email,
    required String code,
  }) async {
    final serverBaseUrl = auth.serverBaseUrl;
    try {
      final devCtx = await CloudAuthTokenHelper.resolveDeviceContext();
      final resp = await dio.post(
        '$serverBaseUrl/api/v1/iam/auth/social/binding/confirm',
        options: Options(headers: {'X-DeepCloud-Client': devCtx.clientHeader}),
        data: {
          'ticket': ticket,
          'email': email.trim(),
          'code': code.trim(),
          'device': devCtx.device,
        },
      );
      return await _handleTokenResponse(auth, resp.data);
    } catch (e) {
      return GitHubLoginResult.failed(
        CloudAuthEmailHelper.extractErrorMessage(
          e,
          serverBaseUrl: serverBaseUrl,
          fallback: '绑定失败，请检查验证码后重试',
        ),
      );
    }
  }

  static Future<GitHubLoginResult> _handleTokenResponse(
    CloudAuthService auth,
    dynamic raw,
  ) async {
    if (raw is! Map) return GitHubLoginResult.failed('云端响应格式异常');
    final code = raw['code']?.toString() ?? '';
    final msg = (raw['message'] ?? raw['msg'])?.toString() ?? '';
    if (code != '200' && code != '0' && code != 'OK' && code.isNotEmpty) {
      final ticket = _extractBindingTicket(msg);
      if (ticket != null) return GitHubLoginResult.bindingRequired(ticket);
      return GitHubLoginResult.failed(msg.isNotEmpty ? msg : 'GitHub 登录失败');
    }
    final data = raw['data'] is Map ? Map<String, dynamic>.from(raw['data'] as Map) : Map<String, dynamic>.from(raw);
    final accessToken = data['accessToken']?.toString().trim() ?? '';
    final refreshToken = data['refreshToken']?.toString().trim() ?? '';
    if (accessToken.isEmpty) {
      return GitHubLoginResult.failed('未获取到有效登录凭证');
    }
    final identity = CloudAuthTokenHelper.extractJwtIdentity(accessToken);
    await auth.applyLoginSession(
      token: accessToken,
      refresh: refreshToken,
      user: {
        if (identity.userId != null) 'id': identity.userId,
        if (identity.username != null) 'username': identity.username,
      },
      fallbackUsername: identity.username ?? 'GitHub 用户',
    );
    return GitHubLoginResult.success();
  }

  static String? _extractBindingTicket(String msg) {
    const marker = 'OIDC_ACCOUNT_BINDING_REQUIRED:';
    final idx = msg.indexOf(marker);
    if (idx < 0) return null;
    final ticket = msg.substring(idx + marker.length).trim();
    return ticket.isNotEmpty ? ticket : null;
  }

  /// 查询当前已登录用户绑定的第三方身份列表
  static Future<List<SocialBindingInfo>> fetchSocialBindings({
    required CloudAuthService auth,
  }) async {
    final resp = await auth.executeAuthorizedRequest('GET', '/api/v1/user/social-bindings');
    if (resp == null) return const [];
    final body = resp.data;
    if (body is! Map) throw Exception('绑定状态响应异常');
    final code = body['code']?.toString() ?? '';
    if (code != '200' && code != '0' && code != 'OK' && code.isNotEmpty) {
      throw Exception((body['message'] ?? body['msg'] ?? '获取绑定状态失败').toString());
    }
    final list = body['data'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((item) => SocialBindingInfo.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// 已登录用户主动绑定第三方账号（复用 PKCE 授权码）
  static Future<SocialBindingInfo> bindSocialAccount({
    required CloudAuthService auth,
    required String provider,
    required String code,
    required String state,
    required String codeVerifier,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/user/social-bindings/$provider/bind',
      data: {'code': code, 'state': state, 'codeVerifier': codeVerifier},
    );
    if (resp == null) throw Exception('请先登录云端通行证');
    final body = resp.data;
    if (body is! Map) throw Exception('绑定响应异常');
    final respCode = body['code']?.toString() ?? '';
    if (respCode != '200' && respCode != '0' && respCode != 'OK' && respCode.isNotEmpty) {
      throw Exception((body['message'] ?? body['msg'] ?? '绑定失败').toString());
    }
    final data = body['data'];
    if (data is Map) return SocialBindingInfo.fromJson(Map<String, dynamic>.from(data));
    return SocialBindingInfo(provider: provider);
  }

  /// 已登录用户安全解绑第三方账号（服务端执行防锁死校验）
  static Future<void> unbindSocialProvider({
    required CloudAuthService auth,
    required String provider,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'DELETE',
      '/api/v1/user/social-bindings/$provider',
    );
    if (resp == null) throw Exception('请先登录云端通行证');
    final body = resp.data;
    if (body is Map) {
      final respCode = body['code']?.toString() ?? '';
      if (respCode != '200' && respCode != '0' && respCode != 'OK' && respCode.isNotEmpty) {
        throw Exception((body['message'] ?? body['msg'] ?? '解绑失败').toString());
      }
    }
  }

  /// 查询当前已登录用户对官方白名单仓库的 Star 状态
  static Future<GitHubStarStatus?> fetchStarStatus({
    required CloudAuthService auth,
    required String repo,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'GET',
      '/api/v1/user/github/star-status?repo=${Uri.encodeQueryComponent(repo)}',
    );
    return _parseStarStatusResponse(resp?.data);
  }

  /// 由后端托管 token 为官方白名单仓库执行软件内一键点亮
  static Future<GitHubStarStatus?> starRepository({
    required CloudAuthService auth,
    required String repo,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/user/github/star',
      data: {'repo': repo},
    );
    return _parseStarStatusResponse(resp?.data);
  }

  static GitHubStarStatus? _parseStarStatusResponse(dynamic body) {
    if (body is! Map) return null;
    final code = body['code']?.toString() ?? '';
    if (code != '200' && code != '0' && code != 'OK' && code.isNotEmpty) return null;
    final data = body['data'];
    if (data is! Map) return null;
    return GitHubStarStatus.fromJson(Map<String, dynamic>.from(data));
  }
}
