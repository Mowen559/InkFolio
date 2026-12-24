import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';

/// 将底层 Dio / Socket / Timeout 异常统一翻译为简洁易懂的中文提示。
class FriendlyNetworkError {
  FriendlyNetworkError._();

  static const String timeoutMessage = '网络连接超时，请稍后重试';
  static const String offlineMessage = '无法连接服务器，请检查网络';
  static const String cancelledMessage = '请求已取消';

  static String format(
    Object error, {
    String fallback = '网络请求失败，请稍后重试',
  }) {
    if (error is DioException) {
      return formatDio(error, fallback: fallback);
    }
    if (error is TimeoutException) return timeoutMessage;
    if (error is SocketException) return offlineMessage;
    return formatText('$error', fallback: fallback);
  }

  static String formatDio(
    DioException e, {
    String fallback = '网络请求失败，请稍后重试',
  }) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return timeoutMessage;
      case DioExceptionType.connectionError:
        return offlineMessage;
      case DioExceptionType.cancel:
        return cancelledMessage;
      case DioExceptionType.badCertificate:
        return '安全证书校验失败';
      default:
        break;
    }
    final data = e.response?.data;
    if (data is Map) {
      final msg = data['message'] ?? data['msg'] ?? data['error'];
      if (msg != null && msg.toString().trim().isNotEmpty) {
        return formatText(msg.toString(), fallback: fallback);
      }
    }
    final status = e.response?.statusCode;
    if (status != null && status >= 500) {
      return '服务暂不可用 (HTTP $status)，请稍后重试';
    }
    if (e.error is TimeoutException) return timeoutMessage;
    if (e.error is SocketException) return offlineMessage;
    return formatText(e.message ?? '', fallback: fallback);
  }

  static String formatText(
    String raw, {
    String fallback = '网络请求失败，请稍后重试',
  }) {
    final cleaned = raw.replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    if (cleaned.isEmpty) return fallback;
    final lower = cleaned.toLowerCase();
    if (lower.contains('took longer than') ||
        lower.contains('receivetimeout') ||
        lower.contains('connectiontimeout') ||
        lower.contains('sendtimeout') ||
        lower.contains('timeoutexception') ||
        lower.contains('timed out')) {
      return timeoutMessage;
    }
    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('network is unreachable')) {
      return offlineMessage;
    }
    return cleaned;
  }
}
