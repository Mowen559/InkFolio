import 'package:dio/dio.dart';
import '../network/friendly_network_error.dart';

/// 云端邮箱认证请求辅助工具（发送验证码 / 邮箱登录 / 邮箱重置密码）
class CloudAuthEmailHelper {
  const CloudAuthEmailHelper._();

  static Future<void> sendEmailCode({
    required Dio dio,
    required String serverBaseUrl,
    required String email,
    required String purpose,
  }) async {
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/auth/email/code',
      data: {'email': email.trim(), 'purpose': purpose},
    );
    _ensureSuccess(resp.data, fallback: '发送邮箱验证码失败');
  }

  static Future<Map<String, dynamic>> loginByEmail({
    required Dio dio,
    required String serverBaseUrl,
    required String email,
    required String code,
    required String clientHeader,
    required Map<String, dynamic> device,
  }) async {
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/auth/email/login',
      data: {'email': email.trim(), 'code': code.trim(), 'device': device},
      options: Options(headers: {'X-DeepCloud-Client': clientHeader}),
    );
    _ensureSuccess(resp.data, fallback: '邮箱验证码登录失败');
    final raw = resp.data;
    if (raw is Map && raw['data'] is Map) {
      return Map<String, dynamic>.from(raw['data'] as Map);
    }
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }

  static Future<void> resetPasswordByEmail({
    required Dio dio,
    required String serverBaseUrl,
    required String email,
    required String code,
    required String encryptedPassword,
  }) async {
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/auth/password/reset',
      data: {
        'email': email.trim(),
        'code': code.trim(),
        'newPassword': encryptedPassword,
      },
    );
    _ensureSuccess(resp.data, fallback: '重置密码失败');
  }

  static Future<Map<String, dynamic>> completeGuidedEmailBind({
    required Dio dio,
    required String serverBaseUrl,
    required String bindTicket,
    required String email,
    required String code,
  }) async {
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/auth/email/bind',
      data: {'bindTicket': bindTicket, 'email': email.trim(), 'code': code.trim()},
    );
    _ensureSuccess(resp.data, fallback: '引导绑定邮箱失败');
    final raw = resp.data;
    if (raw is Map && raw['data'] is Map) {
      return Map<String, dynamic>.from(raw['data'] as Map);
    }
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }

  static Future<String?> fetchUserEmail({
    required Future<Response<dynamic>?> Function(String method, String path, {dynamic data}) executeRequest,
  }) async {
    final res = await executeRequest('GET', '/api/v1/auth/userinfo');
    final raw = res?.data;
    final data = (raw is Map && raw['data'] is Map) ? raw['data'] as Map : (raw is Map ? raw : null);
    final email = data?['email']?.toString().trim();
    return (email == null || email.isEmpty) ? null : email;
  }

  static Future<({bool ok, String? error})> bindAccountEmail({
    required Future<Response<dynamic>?> Function(String method, String path, {dynamic data}) executeRequest,
    required String serverBaseUrl,
    required String email,
    required String code,
  }) async {
    try {
      final res = await executeRequest('PUT', '/api/v1/user/email', data: {'email': email.trim(), 'code': code.trim()});
      if (res == null) return (ok: false, error: '请求失败，请检查登录状态');
      _ensureSuccess(res.data, fallback: '邮箱绑定失败');
      return (ok: true, error: null);
    } catch (e) {
      return (ok: false, error: extractErrorMessage(e, serverBaseUrl: serverBaseUrl, fallback: '邮箱绑定失败'));
    }
  }

  static void _ensureSuccess(dynamic respData, {required String fallback}) {
    if (respData is Map) {
      final code = respData['code'];
      if (code != null && code != 200 && code != '200') {
        final msg = (respData['message'] ?? respData['msg'])?.toString();
        throw Exception(msg != null && msg.trim().isNotEmpty ? msg.trim() : fallback);
      }
    }
  }

  static String extractErrorMessage(
    Object error, {
    required String serverBaseUrl,
    String fallback = '请求失败，请检查网络或服务地址',
  }) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map) {
        final msg = data['message'] ?? data['msg'] ?? data['error'];
        if (msg != null && msg.toString().trim().isNotEmpty) {
          return msg.toString().trim();
        }
      }
      if (error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.connectionTimeout) {
        return FriendlyNetworkError.timeoutMessage;
      }
      if (error.type == DioExceptionType.connectionError) {
        return '无法连接云端服务 ($serverBaseUrl)';
      }
      final status = error.response?.statusCode;
      if (status == 404) return '接口未找到 (HTTP 404)，请检查服务地址';
      if (status != null && status >= 500) return '云端服务异常 (HTTP $status)，请稍后重试';
      if (status != null) return '请求失败 (HTTP $status)';
      return FriendlyNetworkError.formatDio(error, fallback: fallback);
    }
    return FriendlyNetworkError.format(error, fallback: fallback);
  }
}
