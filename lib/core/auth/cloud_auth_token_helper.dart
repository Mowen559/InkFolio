import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import '../device/device_profile.dart';
import 'device_hardware_id.dart';
import 'device_proof_signer.dart';

/// 云端 JWT 过期探测与 `/api/v1/auth/refresh` 续期辅助器
class CloudAuthTokenHelper {
  CloudAuthTokenHelper._();

  static String encryptPasswordWithPublicKey(String rawPassword, String publicKeyOrPem) {
    final trimmed = publicKeyOrPem.trim();
    final pem = trimmed.contains('BEGIN PUBLIC KEY')
        ? trimmed
        : '-----BEGIN PUBLIC KEY-----\n$trimmed\n-----END PUBLIC KEY-----';
    final dynamic parsedKey = enc.RSAKeyParser().parse(pem);
    return enc.Encrypter(enc.RSA(publicKey: parsedKey)).encrypt(rawPassword).base64;
  }

  static Future<String> fetchAndEncryptPassword({
    required Dio dio,
    required String serverBaseUrl,
    required String rawPassword,
  }) async {
    final body = (await dio.get('$serverBaseUrl/api/v1/auth/public-key')).data;
    final key = body is Map ? body['data']?.toString() : (body is String ? body : null);
    if (key == null || key.trim().isEmpty) throw Exception('获取云端加密公钥失败');
    return encryptPasswordWithPublicKey(rawPassword, key);
  }

  static String resolveClientHeader({bool? isTv}) {
    final tvMode = isTv ?? (DeviceProfile.overrideMode == FormFactorOverride.tv);
    if (tvMode) return 'native-tv';
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    return isDesktop ? 'flutter-desktop' : 'native-phone';
  }

  static Future<({String clientHeader, Map<String, dynamic> device})> resolveDeviceContext({
    bool? isTv,
  }) async {
    final tvMode = isTv ?? (DeviceProfile.overrideMode == FormFactorOverride.tv);
    final deviceId = await DeviceHardwareIdResolver.resolvePersistentHardwareId();
    final publicKeyBase64 = await DeviceProofSigner.instance.getPublicKeyBase64();
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final osLabel = Platform.isMacOS ? 'macOS' : (Platform.isLinux ? 'Linux' : 'Windows');
    return (
      clientHeader: resolveClientHeader(isTv: tvMode),
      device: {
        'type': tvMode ? 'TV' : (isDesktop ? 'FLUTTER_PC' : 'PHONE'),
        'fingerprint': deviceId,
        'publicKey': publicKeyBase64,
        'name': tvMode ? 'DeepCloud TV' : (isDesktop ? 'DeepCloud Desktop ($osLabel)' : 'DeepCloud Mobile'),
      },
    );
  }

  /// 从 Access JWT 中提取用户 ID 与用户名声明
  static ({String? userId, String? username}) extractJwtIdentity(String token) {
    final parts = token.split('.');
    if (parts.length < 2) return (userId: null, username: null);
    try {
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is! Map) return (userId: null, username: null);
      return (
        userId: payload['sub']?.toString(),
        username: payload['userName']?.toString() ?? payload['username']?.toString(),
      );
    } catch (_) {
      return (userId: null, username: null);
    }
  }

  static Future<({bool enabled, String? captchaId, Uint8List? imageBytes})> fetchCaptchaRaw({
    required Dio dio,
    required String serverBaseUrl,
  }) async {
    try {
      final resp = await dio.get('$serverBaseUrl/api/v1/auth/captcha');
      final raw = resp.data;
      final Map<String, dynamic> payload = (raw is Map && raw['data'] is Map)
          ? Map<String, dynamic>.from(raw['data'] as Map)
          : (raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{});
      if (payload['enabled'] != true) {
        return (enabled: false, captchaId: null, imageBytes: null);
      }
      final imgStr = payload['captchaImg']?.toString() ?? '';
      Uint8List? bytes;
      if (imgStr.isNotEmpty) {
        final b64 = imgStr.contains(',') ? imgStr.split(',').last : imgStr;
        bytes = base64Decode(b64);
      }
      return (enabled: true, captchaId: payload['captchaId']?.toString(), imageBytes: bytes);
    } catch (e) {
      debugPrint('[CloudAuthService] 获取验证码跳过: $e');
      return (enabled: false, captchaId: null, imageBytes: null);
    }
  }

  /// 解析 JWT `exp` 声明，判断是否已过期或即将过期
  static bool isJwtExpiredOrExpiringSoon(
    String token, {
    Duration threshold = const Duration(minutes: 5),
    DateTime? now,
  }) {
    final parts = token.split('.');
    if (parts.length < 2) return false;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is! Map) return false;
      final exp = payload['exp'];
      final expSec = exp is int ? exp : int.tryParse(exp?.toString() ?? '');
      if (expSec == null || expSec <= 0) return false;
      final current = now ?? DateTime.now();
      final expiry = DateTime.fromMillisecondsSinceEpoch(expSec * 1000);
      return expiry.difference(current) <= threshold;
    } catch (_) {
      return false;
    }
  }

  /// 判断响应是否属于需要触发令牌刷新的 401 鉴权失败
  static bool isAuthFailureResponse(int? statusCode, dynamic body) {
    if (statusCode == 401) return true;
    if (body is Map) {
      final code = body['code'];
      return code == 401 || code == '401';
    }
    return false;
  }

  /// 调用 `/api/v1/auth/refresh` 换取新的 Access/Refresh Token 对
  static Future<({
    String accessToken,
    String refreshToken,
    bool authRejected,
    String? errorMessage,
  })> refreshTokens({
    required Dio dio,
    required String serverBaseUrl,
    required String refreshToken,
    String? currentAccessToken,
    String? clientHeader,
  }) async {
    const path = '/api/v1/auth/refresh';
    final hasValidSid = currentAccessToken != null &&
        currentAccessToken.isNotEmpty &&
        (DeviceProofSigner.extractTokenBinding(currentAccessToken, path) ?? '').isNotEmpty;
    final bindingToken = hasValidSid ? currentAccessToken : refreshToken;
    final headers = await DeviceProofSigner.instance.buildAuthHeaders(
      method: 'POST',
      path: path,
      accessToken: bindingToken,
    );
    if (clientHeader != null && clientHeader.isNotEmpty) {
      headers['X-DeepCloud-Client'] = clientHeader;
    }
    final response = await dio.post(
      '$serverBaseUrl$path',
      data: {'refreshToken': refreshToken},
      options: Options(
        headers: headers,
        validateStatus: (_) => true,
      ),
    );
    final status = response.statusCode ?? 0;
    final body = response.data;
    final errMsg = body is Map
        ? (body['message'] ?? body['msg'] ?? body['error'])?.toString().trim()
        : null;
    // 仅 HTTP 401 才判定为服务端明确拒绝会话；代理/WAF/防火墙返回的 403 绝不误清本机登录态
    if (status == 401) {
      return (accessToken: '', refreshToken: '', authRejected: true, errorMessage: errMsg);
    }
    if (status >= 200 && status < 300 && body is Map) {
      final code = body['code'];
      final okCode = code == null || code == 200 || code == '200';
      if (!okCode) {
        final rejected = code == 401 || code == '401';
        return (accessToken: '', refreshToken: '', authRejected: rejected, errorMessage: errMsg);
      }
      final data = body['data'] is Map ? Map<String, dynamic>.from(body['data'] as Map) : Map<String, dynamic>.from(body);
      final newAccess = data['accessToken']?.toString() ?? data['token']?.toString() ?? '';
      final newRefresh = data['refreshToken']?.toString() ?? refreshToken;
      if (newAccess.isNotEmpty) {
        return (accessToken: newAccess, refreshToken: newRefresh, authRejected: false, errorMessage: null);
      }
    }
    return (accessToken: '', refreshToken: '', authRejected: false, errorMessage: errMsg);
  }

  /// 统一带 401 刷新重放的授权请求执行器（支持 dataBuilder 每次重试重建流与上传进度回调）
  static Future<Response<dynamic>?> executeAuthorizedRequest({
    required Dio dio,
    required String serverBaseUrl,
    required String method,
    required String path,
    dynamic data,
    dynamic Function()? dataBuilder,
    Map<String, String>? extraHeaders,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
    required bool Function() hasToken,
    required Future<Map<String, String>> Function(String method, String path) buildHeaders,
    required Future<bool> Function() refreshAccessToken,
  }) async {
    if (!hasToken()) return null;
    var authHeaders = await buildHeaders(method, path);
    if (authHeaders.isEmpty) return null;
    var headers = <String, String>{...?extraHeaders, ...authHeaders};

    var response = await dio.request(
      '$serverBaseUrl$path',
      data: dataBuilder != null ? dataBuilder() : data,
      cancelToken: cancelToken,
      onSendProgress: onSendProgress,
      options: Options(
        method: method,
        headers: headers,
        validateStatus: (_) => true,
      ),
    );
    if (isAuthFailureResponse(response.statusCode, response.data) && await refreshAccessToken()) {
      authHeaders = await buildHeaders(method, path);
      if (authHeaders.isEmpty) return response;
      headers = <String, String>{...?extraHeaders, ...authHeaders};
      response = await dio.request(
        '$serverBaseUrl$path',
        data: dataBuilder != null ? dataBuilder() : data,
        cancelToken: cancelToken,
        onSendProgress: onSendProgress,
        options: Options(
          method: method,
          headers: headers,
          validateStatus: (_) => true,
        ),
      );
    }
    return response;
  }
}
