import 'dart:convert';
import 'package:dio/dio.dart';
import 'device_proof_signer.dart';

/// 云端 JWT 过期探测与 `/api/v1/auth/refresh` 续期辅助器
class CloudAuthTokenHelper {
  CloudAuthTokenHelper._();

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

  /// 调用 `/api/v1/auth/refresh` 换取新的 Access/Refresh Token 对
  static Future<({String accessToken, String refreshToken, bool authRejected})> refreshTokens({
    required Dio dio,
    required String serverBaseUrl,
    required String refreshToken,
    String? currentAccessToken,
  }) async {
    const path = '/api/v1/auth/refresh';
    final bindingToken = (currentAccessToken != null && currentAccessToken.isNotEmpty)
        ? currentAccessToken
        : refreshToken;
    final headers = await DeviceProofSigner.instance.buildAuthHeaders(
      method: 'POST',
      path: path,
      accessToken: bindingToken,
    );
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
    if (status == 401 || status == 403) {
      return (accessToken: '', refreshToken: '', authRejected: true);
    }
    if (status >= 200 && status < 300 && body is Map) {
      final code = body['code'];
      final okCode = code == null || code == 200 || code == '200';
      if (!okCode) {
        final rejected = code == 401 || code == '401';
        return (accessToken: '', refreshToken: '', authRejected: rejected);
      }
      final data = body['data'] is Map ? Map<String, dynamic>.from(body['data'] as Map) : Map<String, dynamic>.from(body);
      final newAccess = data['accessToken']?.toString() ?? data['token']?.toString() ?? '';
      final newRefresh = data['refreshToken']?.toString() ?? refreshToken;
      if (newAccess.isNotEmpty) {
        return (accessToken: newAccess, refreshToken: newRefresh, authRejected: false);
      }
    }
    return (accessToken: '', refreshToken: '', authRejected: false);
  }
}
