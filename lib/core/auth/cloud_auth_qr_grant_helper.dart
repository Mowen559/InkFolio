import 'package:dio/dio.dart';
import 'cloud_auth_qr_helper.dart';
import 'cloud_auth_service.dart';
import 'cloud_auth_token_helper.dart';

class QrGrantCreateResult {
  final String ticket;
  final String qrContent;
  final int expiresIn;
  final bool autoApprove;

  const QrGrantCreateResult({
    required this.ticket,
    required this.qrContent,
    required this.expiresIn,
    required this.autoApprove,
  });
}

class QrGrantSponsorStatus {
  final String status;
  final int expiresIn;
  final String? deviceType;
  final String? deviceName;
  final String? clientIp;
  final bool slotOccupied;
  final String? occupiedDeviceName;

  const QrGrantSponsorStatus({
    required this.status,
    required this.expiresIn,
    this.deviceType,
    this.deviceName,
    this.clientIp,
    required this.slotOccupied,
    this.occupiedDeviceName,
  });
}

class QrGrantClaimResult {
  final String ticket;
  final String sponsorUsername;
  final String status;
  final String claimSecret;
  final bool slotOccupied;
  final String? occupiedDeviceName;
  final String? exchangeCode;

  const QrGrantClaimResult({
    required this.ticket,
    required this.sponsorUsername,
    required this.status,
    required this.claimSecret,
    required this.slotOccupied,
    this.occupiedDeviceName,
    this.exchangeCode,
  });
}

/// 反向扫码授权回调协议辅助器（已登录端展示二维码 -> 未登录端扫码回调确认 -> 自动换票登录）
class CloudAuthQrGrantHelper {
  CloudAuthQrGrantHelper._();

  static String? parseGrantTicket(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.scheme.toLowerCase() == 'deepcloud' &&
        uri.host.toLowerCase() == 'qr-grant') {
      final ticket = uri.queryParameters['ticket']?.trim() ?? '';
      return ticket.isNotEmpty ? ticket : null;
    }
    return null;
  }

  static Future<QrGrantCreateResult> createGrant({
    required CloudAuthService auth,
    bool autoApprove = false,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/auth/qr/grant/create',
      data: {'autoApprove': autoApprove},
    );
    if (resp == null) throw Exception('请先登录当前端账号');
    final data = CloudAuthQrHelper.unwrapData(resp.data, fallback: '生成授权二维码失败');
    return QrGrantCreateResult(
      ticket: data['ticket']?.toString() ?? '',
      qrContent: data['qrContent']?.toString() ?? '',
      expiresIn: int.tryParse(data['expiresIn']?.toString() ?? '') ?? 180,
      autoApprove: data['autoApprove'] == true,
    );
  }

  static Future<QrGrantSponsorStatus> fetchSponsorStatus({
    required CloudAuthService auth,
    required String ticket,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'GET',
      '/api/v1/auth/qr/grant/sponsor-status?ticket=${Uri.encodeQueryComponent(ticket)}',
    );
    if (resp == null) throw Exception('登录态已失效');
    final data = CloudAuthQrHelper.unwrapData(resp.data, fallback: '查询授权回调状态失败');
    return QrGrantSponsorStatus(
      status: data['status']?.toString() ?? 'EXPIRED',
      expiresIn: int.tryParse(data['expiresIn']?.toString() ?? '') ?? 0,
      deviceType: data['deviceType']?.toString(),
      deviceName: data['deviceName']?.toString(),
      clientIp: data['clientIp']?.toString(),
      slotOccupied: data['slotOccupied'] == true,
      occupiedDeviceName: data['occupiedDeviceName']?.toString(),
    );
  }

  static Future<void> confirmGrant({
    required CloudAuthService auth,
    required String ticket,
    bool replaceConfirmed = true,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/auth/qr/grant/confirm',
      data: {'ticket': ticket, 'replaceConfirmed': replaceConfirmed},
    );
    if (resp == null) throw Exception('登录态已失效');
    CloudAuthQrHelper.unwrapData(resp.data, fallback: '确认授权失败', allowEmptyData: true);
  }

  static Future<void> cancelGrant({
    required CloudAuthService auth,
    required String ticket,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/auth/qr/grant/cancel',
      data: {'ticket': ticket},
    );
    if (resp == null) return;
    CloudAuthQrHelper.unwrapData(resp.data, fallback: '取消授权失败', allowEmptyData: true);
  }

  static Future<QrGrantClaimResult> claimGrant({
    required Dio dio,
    required String serverBaseUrl,
    required String ticket,
    bool? isTv,
  }) async {
    final devCtx = await CloudAuthTokenHelper.resolveDeviceContext(isTv: isTv);
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/auth/qr/grant/claim',
      data: {'ticket': ticket, 'device': devCtx.device},
      options: Options(headers: {'X-DeepCloud-Client': devCtx.clientHeader}),
    );
    final data = CloudAuthQrHelper.unwrapData(resp.data, fallback: '发送扫码回调失败');
    return QrGrantClaimResult(
      ticket: data['ticket']?.toString() ?? ticket,
      sponsorUsername: data['sponsorUsername']?.toString() ?? '已登录设备',
      status: data['status']?.toString() ?? 'CLAIMED',
      claimSecret: data['claimSecret']?.toString() ?? '',
      slotOccupied: data['slotOccupied'] == true,
      occupiedDeviceName: data['occupiedDeviceName']?.toString(),
      exchangeCode: data['exchangeCode']?.toString(),
    );
  }

  static Future<QrStatusResult> pollClaimantStatus({
    required Dio dio,
    required String serverBaseUrl,
    required String ticket,
    required String claimSecret,
  }) async {
    final resp = await dio.get(
      '$serverBaseUrl/api/v1/auth/qr/grant/status',
      queryParameters: {'ticket': ticket, 'claimSecret': claimSecret},
    );
    final data = CloudAuthQrHelper.unwrapData(resp.data, fallback: '查询授权确认状态失败');
    return QrStatusResult(
      status: data['status']?.toString() ?? 'EXPIRED',
      expiresIn: int.tryParse(data['expiresIn']?.toString() ?? '') ?? 0,
      exchangeCode: data['exchangeCode']?.toString(),
    );
  }

  static Future<Map<String, dynamic>> exchangeGrantTokens({
    required Dio dio,
    required String serverBaseUrl,
    required String ticket,
    required String exchangeCode,
    bool? isTv,
  }) async {
    final devCtx = await CloudAuthTokenHelper.resolveDeviceContext(isTv: isTv);
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/auth/qr/grant/exchange',
      data: {'ticket': ticket, 'exchangeCode': exchangeCode, 'device': devCtx.device},
      options: Options(headers: {'X-DeepCloud-Client': devCtx.clientHeader}),
    );
    return CloudAuthQrHelper.unwrapData(resp.data, fallback: '授权换票登录失败');
  }
}
