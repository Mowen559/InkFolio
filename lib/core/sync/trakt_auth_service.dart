import 'package:dio/dio.dart';
import 'trakt_models.dart';

/// Cross-platform Trakt Device Code OAuth service (no Client Secret needed).
/// Requires a user-supplied Trakt Client ID.
class TraktAuthService {
  final Dio _dio;

  TraktAuthService({Dio? dio}) : _dio = dio ?? createTraktDio();

  Future<TraktDeviceCode> requestDeviceCode({
    required String clientId,
    String apiBaseUrl = 'https://api.trakt.tv',
  }) async {
    final cid = clientId.trim();
    if (cid.isEmpty) {
      throw const TraktSyncException(0, '请先填写 Trakt Client ID');
    }
    final resp = await _dio.post<Map<String, dynamic>>(
      '$apiBaseUrl/oauth/device/code',
      data: {'client_id': cid},
    );
    if (resp.statusCode != 200 || resp.data == null) {
      throw TraktSyncException(resp.statusCode ?? 0, '获取设备授权码失败');
    }
    final d = resp.data!;
    return TraktDeviceCode(
      deviceCode: d['device_code']?.toString() ?? '',
      userCode: d['user_code']?.toString() ?? '',
      verificationUrl: d['verification_url']?.toString() ?? 'https://trakt.tv/activate',
      expiresInSeconds: (d['expires_in'] as num?)?.toInt() ?? 600,
      intervalSeconds: (d['interval'] as num?)?.toInt() ?? 5,
    );
  }

  /// Returns a [TraktSession] once authorized, or null while authorization is still pending (HTTP 400).
  Future<TraktSession?> pollDeviceToken({
    required String clientId,
    required String deviceCode,
    String apiBaseUrl = 'https://api.trakt.tv',
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      '$apiBaseUrl/oauth/device/token',
      data: {'code': deviceCode, 'client_id': clientId.trim()},
    );
    if (resp.statusCode == 200 && resp.data != null) {
      final d = resp.data!;
      final expiresIn = (d['expires_in'] as num?)?.toInt() ?? 7776000;
      final createdAt = (d['created_at'] as num?)?.toInt() ??
          (DateTime.now().millisecondsSinceEpoch ~/ 1000);
      final token = d['access_token']?.toString() ?? '';
      final username = await fetchUsername(
        clientId: clientId,
        accessToken: token,
        apiBaseUrl: apiBaseUrl,
      );
      return TraktSession(
        accessToken: token,
        refreshToken: d['refresh_token']?.toString() ?? '',
        username: username,
        expiresAtMs: (createdAt + expiresIn) * 1000,
      );
    }
    if (resp.statusCode == 400) return null; // Pending user approval
    if (resp.statusCode == 409) {
      throw const TraktSyncException(409, '授权码已被使用');
    }
    if (resp.statusCode == 410 || resp.statusCode == 418) {
      throw TraktSyncException(resp.statusCode!, '授权码已过期或已取消');
    }
    if (resp.statusCode == 429) {
      throw const TraktSyncException(429, '轮询过于频繁，请稍后重试');
    }
    throw TraktSyncException(resp.statusCode ?? 0, 'Trakt 授权失败');
  }

  Future<String> fetchUsername({
    required String clientId,
    required String accessToken,
    String apiBaseUrl = 'https://api.trakt.tv',
  }) async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        '$apiBaseUrl/users/settings',
        options: Options(headers: buildTraktHeaders(clientId, accessToken)),
      );
      if (resp.statusCode == 200 && resp.data is Map) {
        final user = resp.data!['user'];
        if (user is Map) return user['username']?.toString() ?? '';
      }
    } catch (_) {}
    return '';
  }
}
