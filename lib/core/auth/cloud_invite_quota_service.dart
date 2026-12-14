import 'package:flutter/foundation.dart';
import 'cloud_auth_service.dart';

int? _asNullableInt(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString().trim());
}

int _asInt(dynamic v, [int fallback = 0]) => _asNullableInt(v) ?? fallback;

class RegisterConfigInfo {
  final String registerMode;
  final bool defaultStorageEnabled;
  final int defaultStorageBytes;
  final bool emailAuthRequired;

  const RegisterConfigInfo({
    required this.registerMode,
    required this.defaultStorageEnabled,
    required this.defaultStorageBytes,
    this.emailAuthRequired = false,
  });

  factory RegisterConfigInfo.fromJson(Map<String, dynamic> json) => RegisterConfigInfo(
        registerMode: json['registerMode']?.toString() ?? 'INVITE_OPTIONAL',
        defaultStorageEnabled: json['defaultStorageEnabled'] == true,
        defaultStorageBytes: _asInt(json['defaultStorageBytes']),
        emailAuthRequired: json['emailAuthRequired'] == true,
      );
}

class StorageGrantSummary {
  final int id;
  final String sourceType;
  final String sourceRef;
  final String? planCode;
  final String? title;
  final int grantBytes;
  final String? startsAt;
  final String? expireAt;

  const StorageGrantSummary({
    required this.id,
    required this.sourceType,
    required this.sourceRef,
    this.planCode,
    this.title,
    required this.grantBytes,
    this.startsAt,
    this.expireAt,
  });

  factory StorageGrantSummary.fromJson(Map<String, dynamic> json) => StorageGrantSummary(
        id: _asInt(json['id']),
        sourceType: json['sourceType']?.toString() ?? '',
        sourceRef: json['sourceRef']?.toString() ?? '',
        planCode: json['planCode']?.toString(),
        title: json['title']?.toString(),
        grantBytes: _asInt(json['grantBytes']),
        startsAt: json['startsAt']?.toString(),
        expireAt: json['expireAt']?.toString(),
      );
}

class InviteCodeEntry {
  final int id;
  final String code;
  final bool adminIssued;
  final int maxUses;
  final int usedCount;
  final int grantStorageBytes;
  final int? grantStorageDays;
  final int inviterRewardBytes;
  final int? grantInviteQuota;
  final int? grantNextInviteQuota;
  final int status;
  final String? expireAt;

  const InviteCodeEntry({
    required this.id,
    required this.code,
    required this.adminIssued,
    required this.maxUses,
    required this.usedCount,
    required this.grantStorageBytes,
    this.grantStorageDays,
    this.inviterRewardBytes = 0,
    this.grantInviteQuota,
    this.grantNextInviteQuota,
    required this.status,
    this.expireAt,
  });

  factory InviteCodeEntry.fromJson(Map<String, dynamic> json) => InviteCodeEntry(
        id: _asInt(json['id']),
        code: json['code']?.toString() ?? '',
        adminIssued: json['adminIssued'] == true,
        maxUses: _asInt(json['maxUses'], 1),
        usedCount: _asInt(json['usedCount']),
        grantStorageBytes: _asInt(json['grantStorageBytes']),
        grantStorageDays: _asNullableInt(json['grantStorageDays']),
        inviterRewardBytes: _asInt(json['inviterRewardBytes']),
        grantInviteQuota: _asNullableInt(json['grantInviteQuota']),
        grantNextInviteQuota: _asNullableInt(json['grantNextInviteQuota']),
        status: _asInt(json['status'], 1),
        expireAt: json['expireAt']?.toString(),
      );
}

class InviteRecordEntry {
  final int id;
  final String code;
  final int inviteeId;
  final String? inviteeUsername;
  final int grantedStorageBytes;
  final int inviterRewardBytes;
  final String? createdAt;

  const InviteRecordEntry({
    required this.id,
    required this.code,
    required this.inviteeId,
    this.inviteeUsername,
    required this.grantedStorageBytes,
    this.inviterRewardBytes = 0,
    this.createdAt,
  });

  factory InviteRecordEntry.fromJson(Map<String, dynamic> json) => InviteRecordEntry(
        id: _asInt(json['id']),
        code: json['code']?.toString() ?? '',
        inviteeId: _asInt(json['inviteeId']),
        inviteeUsername: json['inviteeUsername']?.toString(),
        grantedStorageBytes: _asInt(json['grantedStorageBytes']),
        inviterRewardBytes: _asInt(json['inviterRewardBytes']),
        createdAt: json['createdAt']?.toString(),
      );
}

class MyInviteSummaryInfo {
  final String registerMode;
  final int lifetimeQuota;
  final int usedInviteCount;
  final int remainingInviteQuota;
  final int inviteGrantBytes;
  final int? inviteGrantDays;
  final int inviteRewardBytes;
  final int? inviteRewardDays;
  final int inviteRewardMaxCount;
  final int inviteChildQuotaLifetime;
  final int effectiveStorageQuotaBytes;
  final bool defaultStorageEnabled;
  final int defaultStorageBytes;
  final bool inviteRedeemed;
  final int rewardGrantedBytes;
  final int packageGrantedBytes;
  final String? overrideExpireAt;
  final String? nearestExpireAt;
  final List<StorageGrantSummary> activeGrants;
  final List<InviteCodeEntry> codes;
  final List<InviteRecordEntry> records;

  const MyInviteSummaryInfo({
    required this.registerMode,
    required this.lifetimeQuota,
    required this.usedInviteCount,
    required this.remainingInviteQuota,
    required this.inviteGrantBytes,
    this.inviteGrantDays,
    this.inviteRewardBytes = 0,
    this.inviteRewardDays,
    this.inviteRewardMaxCount = 0,
    this.inviteChildQuotaLifetime = 0,
    required this.effectiveStorageQuotaBytes,
    required this.defaultStorageEnabled,
    required this.defaultStorageBytes,
    this.inviteRedeemed = false,
    this.rewardGrantedBytes = 0,
    this.packageGrantedBytes = 0,
    this.overrideExpireAt,
    this.nearestExpireAt,
    this.activeGrants = const [],
    required this.codes,
    this.records = const [],
  });

  factory MyInviteSummaryInfo.fromJson(Map<String, dynamic> json) {
    final rawCodes = json['codes'] is List ? json['codes'] as List : const [];
    final rawGrants = json['activeGrants'] is List ? json['activeGrants'] as List : const [];
    final rawRecords = json['records'] is List ? json['records'] as List : const [];
    return MyInviteSummaryInfo(
      registerMode: json['registerMode']?.toString() ?? 'INVITE_OPTIONAL',
      lifetimeQuota: _asInt(json['lifetimeQuota']),
      usedInviteCount: _asInt(json['usedInviteCount']),
      remainingInviteQuota: _asInt(json['remainingInviteQuota']),
      inviteGrantBytes: _asInt(json['inviteGrantBytes']),
      inviteGrantDays: _asNullableInt(json['inviteGrantDays']),
      inviteRewardBytes: _asInt(json['inviteRewardBytes']),
      inviteRewardDays: _asNullableInt(json['inviteRewardDays']),
      inviteRewardMaxCount: _asInt(json['inviteRewardMaxCount']),
      inviteChildQuotaLifetime: _asInt(json['inviteChildQuotaLifetime']),
      effectiveStorageQuotaBytes: _asInt(json['effectiveStorageQuotaBytes']),
      defaultStorageEnabled: json['defaultStorageEnabled'] == true,
      defaultStorageBytes: _asInt(json['defaultStorageBytes']),
      inviteRedeemed: json['inviteRedeemed'] == true,
      rewardGrantedBytes: _asInt(json['rewardGrantedBytes']),
      packageGrantedBytes: _asInt(json['packageGrantedBytes']),
      overrideExpireAt: json['overrideExpireAt']?.toString(),
      nearestExpireAt: json['nearestExpireAt']?.toString(),
      activeGrants: rawGrants
          .whereType<Map>()
          .map((e) => StorageGrantSummary.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      codes: rawCodes
          .whereType<Map>()
          .map((e) => InviteCodeEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      records: rawRecords
          .whereType<Map>()
          .map((e) => InviteRecordEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

/// 邀请准入模式与个人规则云空间额度服务
class CloudInviteQuotaService {
  CloudInviteQuotaService._();
  static final CloudInviteQuotaService instance = CloudInviteQuotaService._();

  Future<RegisterConfigInfo?> fetchRegisterConfig() async {
    final auth = CloudAuthService.instance;
    try {
      final resp = await auth.dio.get('${auth.serverBaseUrl}/api/v1/auth/register-config');
      final data = _unwrapData(resp.data);
      if (data is Map) {
        return RegisterConfigInfo.fromJson(Map<String, dynamic>.from(data));
      }
    } catch (e) {
      debugPrint('[CloudInviteQuotaService] fetchRegisterConfig failed: $e');
    }
    return null;
  }

  Future<MyInviteSummaryInfo?> fetchMyInviteSummary() async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) return null;
    final resp = await auth.executeAuthorizedRequest('GET', '/api/v1/iam/invites/me');
    final data = _unwrapData(resp?.data);
    if (data is Map) {
      return MyInviteSummaryInfo.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  Future<InviteCodeEntry> createMyInviteCode() async {
    final auth = CloudAuthService.instance;
    final resp = await auth.executeAuthorizedRequest('POST', '/api/v1/iam/invites/me');
    final body = resp?.data;
    if (body is Map && body['code']?.toString() != '200') {
      throw Exception(body['message']?.toString() ?? '生成个人邀请码失败');
    }
    final data = _unwrapData(body);
    if (data is Map) {
      return InviteCodeEntry.fromJson(Map<String, dynamic>.from(data));
    }
    throw Exception('生成个人邀请码响应异常');
  }

  Future<MyInviteSummaryInfo> redeemMyInviteCode(String code) async {
    final normalized = code.trim().toUpperCase();
    if (normalized.isEmpty) {
      throw Exception('请输入有效的邀请码');
    }
    final auth = CloudAuthService.instance;
    final resp = await auth.executeAuthorizedRequest('POST', '/api/v1/iam/invites/me/redeem', data: {
      'code': normalized,
    });
    final body = resp?.data;
    if (body is Map && body['code']?.toString() != '200') {
      throw Exception(body['message']?.toString() ?? '兑换邀请码失败');
    }
    final data = _unwrapData(body);
    if (data is Map) {
      return MyInviteSummaryInfo.fromJson(Map<String, dynamic>.from(data));
    }
    throw Exception('兑换邀请码响应异常');
  }

  static dynamic _unwrapData(dynamic body) {
    if (body is Map && body.containsKey('data')) {
      return body['data'];
    }
    return body;
  }
}
