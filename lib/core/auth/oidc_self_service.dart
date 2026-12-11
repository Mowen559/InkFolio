import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'cloud_auth_service.dart';

typedef AuthorizedRequestExecutor = Future<Response<dynamic>?> Function(
  String method,
  String path, {
  dynamic data,
});

/// 自助申请的单点登录（OIDC）应用视图模型
class OidcClientInfo {
  final String clientId;
  final String clientName;
  final String clientType;
  final String? clientIdIssuedAt;
  final List<String> redirectUris;
  final List<String> postLogoutRedirectUris;
  final List<String> scopes;
  final bool requireConsent;
  final bool systemClient;

  const OidcClientInfo({
    required this.clientId,
    required this.clientName,
    required this.clientType,
    this.clientIdIssuedAt,
    this.redirectUris = const [],
    this.postLogoutRedirectUris = const [],
    this.scopes = const ['openid'],
    this.requireConsent = true,
    this.systemClient = false,
  });

  factory OidcClientInfo.fromJson(Map<String, dynamic> json) {
    List<String> strList(String key) {
      final raw = json[key];
      if (raw is! List) return const [];
      return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }

    return OidcClientInfo(
      clientId: json['clientId']?.toString() ?? '',
      clientName: json['clientName']?.toString() ?? '',
      clientType: json['clientType']?.toString() ?? 'PUBLIC',
      clientIdIssuedAt: json['clientIdIssuedAt']?.toString(),
      redirectUris: strList('redirectUris'),
      postLogoutRedirectUris: strList('postLogoutRedirectUris'),
      scopes: strList('scopes'),
      requireConsent: json['requireConsent'] != false,
      systemClient: json['systemClient'] == true,
    );
  }
}

/// 创建或轮换密钥后的一次性凭据响应
class OidcClientSecretInfo {
  final String clientId;
  final String? clientSecret;

  const OidcClientSecretInfo({required this.clientId, this.clientSecret});

  factory OidcClientSecretInfo.fromJson(Map<String, dynamic> json) {
    final secret = json['clientSecret']?.toString();
    return OidcClientSecretInfo(
      clientId: json['clientId']?.toString() ?? '',
      clientSecret: (secret == null || secret.isEmpty) ? null : secret,
    );
  }
}

/// 面向普通用户与小程序开发者的自助式 OIDC 应用管理与会话桥接服务
class OidcSelfService {
  OidcSelfService({AuthorizedRequestExecutor? executeRequest})
      : _executeRequest = executeRequest;

  static final OidcSelfService instance = OidcSelfService();
  static const String _basePath = '/api/v1/iam/oidc-clients/my';

  final AuthorizedRequestExecutor? _executeRequest;

  Future<Response<dynamic>?> _call(String method, String path, {dynamic data}) {
    final custom = _executeRequest;
    if (custom != null) return custom(method, path, data: data);
    return CloudAuthService.instance.executeAuthorizedRequest(method, path, data: data);
  }

  Future<List<OidcClientInfo>> listMyClients({String? keyword}) async {
    final trimmed = keyword?.trim() ?? '';
    final query = trimmed.isNotEmpty
        ? '?pageNum=1&pageSize=50&keyword=${Uri.encodeQueryComponent(trimmed)}'
        : '?pageNum=1&pageSize=50';
    final resp = await _call('GET', '$_basePath$query');
    final data = _unwrapSuccess(resp?.data, fallbackError: '获取单点登录应用列表失败');
    final records = (data is Map && data['records'] is List)
        ? data['records'] as List
        : (data is List ? data : const []);
    return records
        .whereType<Map>()
        .map((e) => OidcClientInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<OidcClientSecretInfo> createMyClient({
    required String clientName,
    required String clientIdPrefix,
    required String clientType,
    required List<String> redirectUris,
    List<String> postLogoutRedirectUris = const [],
    List<String> scopes = const ['openid', 'profile', 'email'],
    bool requireConsent = true,
  }) async {
    final resp = await _call('POST', _basePath, data: {
      'clientName': clientName.trim(),
      'clientIdPrefix': clientIdPrefix.trim().toLowerCase(),
      'clientType': clientType,
      'redirectUris': redirectUris,
      'postLogoutRedirectUris': postLogoutRedirectUris,
      'scopes': scopes,
      'requireConsent': requireConsent,
    });
    final data = _unwrapSuccess(resp?.data, fallbackError: '申请单点登录应用失败');
    if (data is Map) {
      return OidcClientSecretInfo.fromJson(Map<String, dynamic>.from(data));
    }
    throw Exception('申请单点登录应用响应异常');
  }

  Future<void> updateMyClient(
    String clientId, {
    required String clientName,
    required List<String> redirectUris,
    List<String> postLogoutRedirectUris = const [],
    List<String> scopes = const ['openid', 'profile', 'email'],
    bool requireConsent = true,
  }) async {
    final resp = await _call('PUT', '$_basePath/${Uri.encodeComponent(clientId)}', data: {
      'clientName': clientName.trim(),
      'redirectUris': redirectUris,
      'postLogoutRedirectUris': postLogoutRedirectUris,
      'scopes': scopes,
      'requireConsent': requireConsent,
    });
    _unwrapSuccess(resp?.data, fallbackError: '更新单点登录应用失败');
  }

  Future<OidcClientSecretInfo> rotateMySecret(String clientId) async {
    final resp = await _call('POST', '$_basePath/${Uri.encodeComponent(clientId)}/secret/rotate');
    final data = _unwrapSuccess(resp?.data, fallbackError: '轮换应用密钥失败');
    if (data is Map) {
      return OidcClientSecretInfo.fromJson(Map<String, dynamic>.from(data));
    }
    throw Exception('轮换应用密钥响应异常');
  }

  Future<void> deleteMyClient(String clientId) async {
    final resp = await _call('DELETE', '$_basePath/${Uri.encodeComponent(clientId)}');
    _unwrapSuccess(resp?.data, fallbackError: '删除单点登录应用失败');
  }

  Future<bool> bridgeSession() async {
    try {
      final resp = await _call('POST', '/api/v1/iam/oauth2/session-bridge');
      final data = _unwrapSuccess(resp?.data, fallbackError: '同步会话失败');
      return data is Map && data['bridged'] == true;
    } catch (e) {
      debugPrint('[OidcSelfService] bridgeSession failed: $e');
      return false;
    }
  }

  static dynamic _unwrapSuccess(dynamic body, {required String fallbackError}) {
    if (body == null) throw Exception(fallbackError);
    if (body is Map) {
      final code = body['code']?.toString();
      if (code != null && code != '200') {
        throw Exception(body['message']?.toString() ?? body['msg']?.toString() ?? fallbackError);
      }
      if (body.containsKey('data')) return body['data'];
    }
    return body;
  }
}
