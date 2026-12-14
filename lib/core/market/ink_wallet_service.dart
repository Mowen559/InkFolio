import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';

class InkSummary {
  final int balance;
  final int totalEarned;
  final int totalSpent;
  final int totalBurned;
  final bool checkedInToday;
  final int checkinRewardAmount;
  final String? todayDate;

  const InkSummary({
    required this.balance,
    this.totalEarned = 0,
    this.totalSpent = 0,
    this.totalBurned = 0,
    this.checkedInToday = false,
    this.checkinRewardAmount = 5,
    this.todayDate,
  });

  factory InkSummary.fromJson(Map<String, dynamic> j) => InkSummary(
        balance: _toInt(j['balance']),
        totalEarned: _toInt(j['totalEarned']),
        totalSpent: _toInt(j['totalSpent']),
        totalBurned: _toInt(j['totalBurned']),
        checkedInToday: j['checkedInToday'] == true,
        checkinRewardAmount: _toInt(j['checkinRewardAmount'], 5),
        todayDate: j['todayDate']?.toString(),
      );
}

class InkCheckinResult {
  final bool justCheckedIn;
  final bool checkedInToday;
  final int rewardAmount;
  final int balance;
  final String? checkinDate;

  const InkCheckinResult({
    required this.justCheckedIn,
    required this.checkedInToday,
    required this.rewardAmount,
    required this.balance,
    this.checkinDate,
  });

  factory InkCheckinResult.fromJson(Map<String, dynamic> j) => InkCheckinResult(
        justCheckedIn: j['justCheckedIn'] == true,
        checkedInToday: j['checkedInToday'] == true,
        rewardAmount: _toInt(j['rewardAmount'], 5),
        balance: _toInt(j['balance']),
        checkinDate: j['checkinDate']?.toString(),
      );
}

class InkLedgerItem {
  final int id;
  final String txId;
  final String bizType;
  final int delta;
  final int balanceAfter;
  final int burnedFee;
  final String? remark;
  final String? createdAt;

  const InkLedgerItem({
    required this.id,
    required this.txId,
    required this.bizType,
    required this.delta,
    required this.balanceAfter,
    this.burnedFee = 0,
    this.remark,
    this.createdAt,
  });

  factory InkLedgerItem.fromJson(Map<String, dynamic> j) => InkLedgerItem(
        id: _toInt(j['id']),
        txId: j['txId']?.toString() ?? '',
        bizType: j['bizType']?.toString() ?? '',
        delta: _toInt(j['delta']),
        balanceAfter: _toInt(j['balanceAfter']),
        burnedFee: _toInt(j['burnedFee']),
        remark: j['remark']?.toString(),
        createdAt: j['createdAt']?.toString(),
      );
}

int _toInt(dynamic v, [int fallback = 0]) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? fallback;

/// 云通行证墨水钱包、每日签到 (+5 墨水) 与收支明细服务
class InkWalletService extends ChangeNotifier {
  InkWalletService._();
  static final InkWalletService instance = InkWalletService._();

  InkSummary? _cached;
  InkSummary? get cachedSummary => _cached;

  void clearCache() {
    _cached = null;
    notifyListeners();
  }

  Future<InkSummary?> fetchMySummary({bool silent = true}) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) {
      _cached = null;
      return null;
    }
    try {
      final resp = await auth.executeAuthorizedRequest('GET', '/api/v1/iam/ink/me');
      final data = _unwrapData(resp);
      if (data is Map) {
        _cached = InkSummary.fromJson(Map<String, dynamic>.from(data));
        notifyListeners();
        return _cached;
      }
    } catch (e) {
      if (!silent) rethrow;
    }
    return _cached;
  }

  Future<InkCheckinResult> dailyCheckIn() async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) throw Exception('请先登录云通行证后再签到领取墨水');
    try {
      final resp = await auth.executeAuthorizedRequest('POST', '/api/v1/iam/ink/check-in');
      final data = Map<String, dynamic>.from(_unwrapData(resp) as Map);
      final res = InkCheckinResult.fromJson(data);
      final prev = _cached;
      _cached = InkSummary(
        balance: res.balance,
        totalEarned: (prev?.totalEarned ?? 0) + (res.justCheckedIn ? res.rewardAmount : 0),
        totalSpent: prev?.totalSpent ?? 0,
        totalBurned: prev?.totalBurned ?? 0,
        checkedInToday: res.checkedInToday,
        checkinRewardAmount: res.rewardAmount,
        todayDate: res.checkinDate,
      );
      notifyListeners();
      return res;
    } on DioException catch (e) {
      throw Exception(_extractMsg(e));
    }
  }

  Future<List<InkLedgerItem>> fetchLedger({int pageNum = 1, int pageSize = 20}) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) return const [];
    final resp = await auth.executeAuthorizedRequest(
      'GET',
      '/api/v1/iam/ink/ledger?pageNum=$pageNum&pageSize=$pageSize',
    );
    final data = _unwrapData(resp);
    if (data is Map && data['records'] is List) {
      return (data['records'] as List)
          .whereType<Map>()
          .map((e) => InkLedgerItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  static dynamic _unwrapData(Response<dynamic>? resp) {
    final body = resp?.data;
    if (body is Map) {
      final code = body['code']?.toString();
      if (code != null && code != '200') {
        throw Exception((body['message'] ?? body['msg'])?.toString() ?? '请求失败');
      }
      if (body.containsKey('data')) return body['data'];
    }
    return body;
  }

  static String _extractMsg(DioException e) {
    final d = e.response?.data;
    if (d is Map && (d['message'] ?? d['msg']) != null) {
      return (d['message'] ?? d['msg']).toString();
    }
    return e.message ?? '网络请求失败';
  }
}
