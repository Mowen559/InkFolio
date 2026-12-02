import 'package:dio/dio.dart';
import 'cloud_auth_email_helper.dart';
import 'cloud_auth_service.dart';
import 'cloud_auth_token_helper.dart';

class QrCreateResult {
  final String ticket;
  final String pairCode;
  final String qrContent;
  final int expiresIn;

  const QrCreateResult({
    required this.ticket,
    required this.pairCode,
    required this.qrContent,
    required this.expiresIn,
  });
}

class QrStatusResult {
  final String status;
  final int expiresIn;
  final String? exchangeCode;

  const QrStatusResult({
    required this.status,
    required this.expiresIn,
    this.exchangeCode,
  });
}

class QrScanInfo {
  final String ticket;
  final String pairCode;
  final String deviceType;
  final String deviceName;
  final String clientIp;
  final bool slotOccupied;
  final String? occupiedDeviceName;

  const QrScanInfo({
    required this.ticket,
    required this.pairCode,
    required this.deviceType,
    required this.deviceName,
    required this.clientIp,
    required this.slotOccupied,
    this.occupiedDeviceName,
  });
}

/// 跨端扫码登录协议与状态机请求辅助器
class CloudAuthQrHelper {
  CloudAuthQrHelper._();

  /// 从二维码内容或用户输入解析出 ticket 或 6 位配对码
  static ({String? ticket, String? pairCode}) parseQrInput(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return (ticket: null, pairCode: null);
    if (RegExp(r'^\d{6}$').hasMatch(trimmed)) {
      return (ticket: null, pairCode: trimmed);
    }
    final uri = Uri.tryParse(trimmed);
    final qTicket = uri?.queryParameters['ticket']?.trim();
    if (qTicket != null && qTicket.isNotEmpty) {
      return (ticket: qTicket, pairCode: null);
    }
    if (RegExp(r'^[a-fA-F0-9]{16,64}$').hasMatch(trimmed)) {
      return (ticket: trimmed, pairCode: null);
    }
    return (ticket: null, pairCode: null);
  }

  static Future<QrCreateResult> createQrSession({
    required Dio dio,
    required String serverBaseUrl,
    bool? isTv,
  }) async {
    final devCtx = await CloudAuthTokenHelper.resolveDeviceContext(isTv: isTv);
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/auth/qr/create',
      data: {'device': devCtx.device},
      options: Options(headers: {'X-DeepCloud-Client': devCtx.clientHeader}),
    );
    final data = _unwrapData(resp.data, fallback: '创建扫码会话失败');
    return QrCreateResult(
      ticket: data['ticket']?.toString() ?? '',
      pairCode: data['pairCode']?.toString() ?? '',
      qrContent: data['qrContent']?.toString() ?? '',
      expiresIn: int.tryParse(data['expiresIn']?.toString() ?? '') ?? 180,
    );
  }

  static Future<QrStatusResult> pollQrStatus({
    required Dio dio,
    required String serverBaseUrl,
    required String ticket,
  }) async {
    final resp = await dio.get(
      '$serverBaseUrl/api/v1/auth/qr/status',
      queryParameters: {'ticket': ticket},
    );
    final data = _unwrapData(resp.data, fallback: '查询扫码状态失败');
    return QrStatusResult(
      status: data['status']?.toString() ?? 'EXPIRED',
      expiresIn: int.tryParse(data['expiresIn']?.toString() ?? '') ?? 0,
      exchangeCode: data['exchangeCode']?.toString(),
    );
  }

  static Future<Map<String, dynamic>> exchangeQrTokens({
    required Dio dio,
    required String serverBaseUrl,
    required String ticket,
    required String exchangeCode,
    bool? isTv,
  }) async {
    final devCtx = await CloudAuthTokenHelper.resolveDeviceContext(isTv: isTv);
    final resp = await dio.post(
      '$serverBaseUrl/api/v1/auth/qr/exchange',
      data: {
        'ticket': ticket,
        'exchangeCode': exchangeCode,
        'device': devCtx.device,
      },
      options: Options(headers: {'X-DeepCloud-Client': devCtx.clientHeader}),
    );
    return _unwrapData(resp.data, fallback: '扫码换票登录失败');
  }

  static Future<QrScanInfo> scanQrCode({
    required CloudAuthService auth,
    String? ticket,
    String? pairCode,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/auth/qr/scan',
      data: {
        if (ticket != null && ticket.isNotEmpty) 'ticket': ticket,
        if (pairCode != null && pairCode.isNotEmpty) 'pairCode': pairCode,
      },
    );
    if (resp == null) throw Exception('请先登录当前端账号');
    final data = _unwrapData(resp.data, fallback: '识别二维码或配对码失败');
    return QrScanInfo(
      ticket: data['ticket']?.toString() ?? '',
      pairCode: data['pairCode']?.toString() ?? '',
      deviceType: data['deviceType']?.toString() ?? '',
      deviceName: data['deviceName']?.toString() ?? '未知设备',
      clientIp: data['clientIp']?.toString() ?? 'unknown',
      slotOccupied: data['slotOccupied'] == true,
      occupiedDeviceName: data['occupiedDeviceName']?.toString(),
    );
  }

  static Future<void> confirmQrLogin({
    required CloudAuthService auth,
    String? ticket,
    String? pairCode,
    bool replaceConfirmed = true,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/auth/qr/confirm',
      data: {
        if (ticket != null && ticket.isNotEmpty) 'ticket': ticket,
        if (pairCode != null && pairCode.isNotEmpty) 'pairCode': pairCode,
        'replaceConfirmed': replaceConfirmed,
      },
    );
    if (resp == null) throw Exception('请先登录当前端账号');
    _unwrapData(resp.data, fallback: '确认授权登录失败', allowEmptyData: true);
  }

  static Future<void> cancelQrLogin({
    required CloudAuthService auth,
    String? ticket,
    String? pairCode,
  }) async {
    final resp = await auth.executeAuthorizedRequest(
      'POST',
      '/api/v1/auth/qr/cancel',
      data: {
        if (ticket != null && ticket.isNotEmpty) 'ticket': ticket,
        if (pairCode != null && pairCode.isNotEmpty) 'pairCode': pairCode,
      },
    );
    if (resp == null) return;
  }

  static Map<String, dynamic> unwrapData(
    dynamic raw, {
    required String fallback,
    bool allowEmptyData = false,
  }) =>
      _unwrapData(raw, fallback: fallback, allowEmptyData: allowEmptyData);

  static Map<String, dynamic> _unwrapData(
    dynamic raw, {
    required String fallback,
    bool allowEmptyData = false,
  }) {
    if (raw is! Map) throw Exception(fallback);
    final code = raw['code'];
    final ok = code == null || code == 200 || code == '200';
    if (!ok) {
      throw Exception((raw['message'] ?? raw['msg'])?.toString() ?? fallback);
    }
    if (raw['data'] is Map) {
      return Map<String, dynamic>.from(raw['data'] as Map);
    }
    if (allowEmptyData) return <String, dynamic>{};
    return Map<String, dynamic>.from(raw);
  }

  static Future<bool> applyQrTokens(CloudAuthService auth, Map<String, dynamic> data) async {
    final token = data['accessToken']?.toString() ?? data['token']?.toString() ?? '';
    if (token.isEmpty) return false;
    final refresh = data['refreshToken']?.toString() ?? '';
    final id = CloudAuthTokenHelper.extractJwtIdentity(token);
    await auth.applyLoginSession(
      token: token,
      refresh: refresh,
      user: {if (id.userId != null) 'id': id.userId, if (id.username != null) 'username': id.username},
      fallbackUsername: id.username ?? '云端用户',
    );
    return true;
  }

  static String formatError(Object err, {String fallback = '操作失败'}) =>
      CloudAuthEmailHelper.extractErrorMessage(err, serverBaseUrl: '', fallback: fallback);
}
