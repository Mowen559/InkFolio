import 'dart:convert';
import 'package:dio/dio.dart';
import '../../domain/models/hiker_rule_export_serializer.dart';
import '../../domain/models/rule.dart';
import '../auth/cloud_auth_service.dart';
import 'cloud_share_rule_reuse_helper.dart';
import 'export/deepcloud_compact_backup_codec.dart';

export 'cloud_share_rule_reuse_helper.dart'
    show CloudShareResolutionResult, CloudShareReuseStatus, CloudShareRuleReuseHelper;

int _asInt(dynamic v, [int fallback = 0]) {
  if (v == null) return fallback;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString().trim()) ?? fallback;
}

class CloudSharePasswordRequiredException implements Exception {
  final String shareCode;
  final CloudSharePublicMeta? meta;

  CloudSharePasswordRequiredException(this.shareCode, {this.meta});

  @override
  String toString() => '该分享文件受密码保护，请输入提取密码';
}

class CloudShareFileEntry {
  final int id;
  final String fileType;
  final String? appId;
  final String title;
  final String? summary;
  final String initialShareCode;
  final String activeShareCode;
  final String shareUri;
  final bool passwordProtected;
  final String? expireAt;
  final bool expired;
  final int rawSizeBytes;
  final int billedSizeBytes;
  final int downloadCount;
  final int resetCount;
  final String? updatedAt;

  const CloudShareFileEntry({
    required this.id,
    required this.fileType,
    this.appId,
    required this.title,
    this.summary,
    required this.initialShareCode,
    required this.activeShareCode,
    required this.shareUri,
    required this.passwordProtected,
    this.expireAt,
    required this.expired,
    required this.rawSizeBytes,
    required this.billedSizeBytes,
    required this.downloadCount,
    required this.resetCount,
    this.updatedAt,
  });

  factory CloudShareFileEntry.fromJson(Map<String, dynamic> j) => CloudShareFileEntry(
        id: _asInt(j['id']),
        fileType: j['fileType']?.toString() ?? 'NATIVE_RULE',
        appId: j['appId']?.toString(),
        title: j['title']?.toString() ?? '未命名文件',
        summary: j['summary']?.toString(),
        initialShareCode: j['initialShareCode']?.toString() ?? '',
        activeShareCode: j['activeShareCode']?.toString() ?? '',
        shareUri: j['shareUri']?.toString() ?? 'dccloud://${j['activeShareCode'] ?? ''}',
        passwordProtected: j['passwordProtected'] == true,
        expireAt: j['expireAt']?.toString(),
        expired: j['expired'] == true,
        rawSizeBytes: _asInt(j['rawSizeBytes']),
        billedSizeBytes: _asInt(j['billedSizeBytes']),
        downloadCount: _asInt(j['downloadCount']),
        resetCount: _asInt(j['resetCount']),
        updatedAt: j['updatedAt']?.toString(),
      );
}

class CloudShareDriveSummary {
  final int usedBytes;
  final int quotaBytes;
  final int remainingBytes;
  final bool quotaEnabled;
  final bool overQuota;
  final bool inviteRedeemed;
  final String? quotaExpireAt;
  final List<CloudShareFileEntry> files;

  const CloudShareDriveSummary({
    required this.usedBytes,
    required this.quotaBytes,
    required this.remainingBytes,
    required this.quotaEnabled,
    this.overQuota = false,
    this.inviteRedeemed = false,
    this.quotaExpireAt,
    required this.files,
  });

  factory CloudShareDriveSummary.fromJson(Map<String, dynamic> j) {
    final rawFiles = j['files'] is List ? j['files'] as List : const [];
    return CloudShareDriveSummary(
      usedBytes: _asInt(j['usedBytes']),
      quotaBytes: _asInt(j['quotaBytes']),
      remainingBytes: _asInt(j['remainingBytes']),
      quotaEnabled: j['quotaEnabled'] == true,
      overQuota: j['overQuota'] == true,
      inviteRedeemed: j['inviteRedeemed'] == true,
      quotaExpireAt: j['quotaExpireAt']?.toString(),
      files: rawFiles
          .whereType<Map>()
          .map((e) => CloudShareFileEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class CloudSharePublicMeta {
  final String fileType;
  final String? appId;
  final String title;
  final String? summary;
  final String? ownerUsername;
  final String shareCode;
  final bool passwordProtected;
  final String? expireAt;
  final bool expired;
  final int rawSizeBytes;
  final int billedSizeBytes;
  final int downloadCount;

  const CloudSharePublicMeta({
    required this.fileType,
    this.appId,
    required this.title,
    this.summary,
    this.ownerUsername,
    required this.shareCode,
    required this.passwordProtected,
    this.expireAt,
    required this.expired,
    required this.rawSizeBytes,
    required this.billedSizeBytes,
    required this.downloadCount,
  });

  factory CloudSharePublicMeta.fromJson(Map<String, dynamic> j) => CloudSharePublicMeta(
        fileType: j['fileType']?.toString() ?? 'NATIVE_RULE',
        appId: j['appId']?.toString(),
        title: j['title']?.toString() ?? '云空间分享文件',
        summary: j['summary']?.toString(),
        ownerUsername: j['ownerUsername']?.toString(),
        shareCode: j['shareCode']?.toString() ?? '',
        passwordProtected: j['passwordProtected'] == true,
        expireAt: j['expireAt']?.toString(),
        expired: j['expired'] == true,
        rawSizeBytes: _asInt(j['rawSizeBytes']),
        billedSizeBytes: _asInt(j['billedSizeBytes']),
        downloadCount: _asInt(j['downloadCount']),
      );
}

class CloudSharePullResult {
  final int fileId;
  final String fileType;
  final String? appId;
  final String title;
  final String? summary;
  final String? ownerUsername;
  final String shareCode;
  final String contentFormat;
  final String? contentText;
  final String? contentBase64;

  const CloudSharePullResult({
    required this.fileId,
    required this.fileType,
    this.appId,
    required this.title,
    this.summary,
    this.ownerUsername,
    required this.shareCode,
    required this.contentFormat,
    this.contentText,
    this.contentBase64,
  });

  factory CloudSharePullResult.fromJson(Map<String, dynamic> j) => CloudSharePullResult(
        fileId: _asInt(j['fileId']),
        fileType: j['fileType']?.toString() ?? 'NATIVE_RULE',
        appId: j['appId']?.toString(),
        title: j['title']?.toString() ?? '云空间规则',
        summary: j['summary']?.toString(),
        ownerUsername: j['ownerUsername']?.toString(),
        shareCode: j['shareCode']?.toString() ?? '',
        contentFormat: j['contentFormat']?.toString() ?? 'DEEPAPP_JSON',
        contentText: j['contentText']?.toString(),
        contentBase64: j['contentBase64']?.toString(),
      );
}

/// 墨海原生规则与紧凑全量备份云分享网盘客户端服务
class CloudShareDriveService {
  CloudShareDriveService._();
  static final CloudShareDriveService instance = CloudShareDriveService._();

  static const String _base = '/api/v1/market/cloud-shares';

  static ({String code, String? password})? parseShareUri(String input) {
    final m = RegExp(r'dccloud:\/\/([A-Za-z0-9]{6,32})(?:@([^\s]+))?', caseSensitive: false)
        .firstMatch(input.trim());
    if (m == null) return null;
    final code = m.group(1)!.toUpperCase();
    final pwd = m.group(2)?.trim();
    return (code: code, password: (pwd != null && pwd.isNotEmpty) ? pwd : null);
  }

  /// 提取规则合法 JSON 原文（同时支持墨海原生 DeepApp 与标准海阔规则）
  static String extractRulePayloadJson(HikerRule rule) {
    if (rule.isDeepApp) {
      final raw = (rule.sourceJson ?? '').trim();
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return jsonEncode(decoded);
      }
      throw Exception('该原生规则缺少完整 DeepApp JSON 载荷');
    }
    return jsonEncode(HikerRuleExportSerializer.sanitize(rule));
  }

  /// 兼容旧名：现同步放开标准海阔规则提取
  static String extractDeepAppJson(HikerRule rule) => extractRulePayloadJson(rule);

  Future<CloudShareDriveSummary> fetchMyDrive() async {
    final resp = await _requireAuth('GET', '$_base/me');
    final data = _unwrapSuccess(resp);
    return CloudShareDriveSummary.fromJson(Map<String, dynamic>.from(data as Map));
  }

  Future<CloudShareFileEntry> uploadNativeRule(
    HikerRule rule, {
    String? password,
    int? expireDays,
  }) async {
    final fullRule = await CloudShareRuleReuseHelper.hydrateRuleIfNeeded(rule);
    if (!CloudShareRuleReuseHelper.hasExecutablePayload(fullRule)) {
      throw Exception('规则「${fullRule.title}」缺少可执行脚本或子页面内容，已阻止空壳上传');
    }
    final contentText = extractRulePayloadJson(fullRule);
    return uploadNativeJsonText(
      contentText,
      title: fullRule.title,
      password: password,
      expireDays: expireDays,
    );
  }

  /// 分享单条规则时优先复用已有云空间口令（过期自动刷新，残缺旧壳自动补全，仅首次触发上传）
  Future<CloudShareResolutionResult?> shareOrReuseNativeRule(
    HikerRule rule, {
    CloudShareDriveSummary? cachedDrive,
    required Future<({String? password, int? expireDays})?> Function(String title) promptUploadOptions,
  }) {
    return CloudShareRuleReuseHelper.shareOrReuseRule(
      rule,
      cachedDrive: cachedDrive,
      loadDrive: fetchMyDrive,
      promptUploadOptions: promptUploadOptions,
      uploadRule: uploadNativeRule,
      replaceRule: replaceWithRule,
      resetCode: resetShareCode,
    );
  }

  Future<CloudShareFileEntry> uploadNativeJsonText(
    String jsonText, {
    String? title,
    String? password,
    int? expireDays,
  }) async {
    final resp = await _requireAuth('POST', _base, data: {
      'fileType': 'NATIVE_RULE',
      'contentText': jsonText,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (password != null && password.trim().isNotEmpty) 'password': password.trim(),
      if (expireDays != null && expireDays > 0)
        'expireAt': DateTime.now().add(Duration(days: expireDays)).toIso8601String().substring(0, 19),
    });
    return CloudShareFileEntry.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
  }

  Future<CloudShareFileEntry> uploadCompactFullBackup({
    String? title,
    String? password,
    int? expireDays,
  }) async {
    final encoded = await DeepCloudCompactBackupCodec.encodeCurrentDatabaseGzip();
    final summary =
        '规则 ${encoded.ruleCount} · 源 ${encoded.ruleSourceCount} · 足迹 ${encoded.historyCount} · 收藏 ${encoded.favoriteCount}';
    final resp = await _requireAuth('POST', _base, data: {
      'fileType': 'FULL_BACKUP',
      'payloadBase64': base64Encode(encoded.gzipBytes),
      'payloadEncoding': 'GZIP_BASE64',
      'title': (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : '全量紧凑备份 ${DateTime.now().toString().substring(0, 16)}',
      'summary': summary,
      if (password != null && password.trim().isNotEmpty) 'password': password.trim(),
      if (expireDays != null && expireDays > 0)
        'expireAt': DateTime.now().add(Duration(days: expireDays)).toIso8601String().substring(0, 19),
    });
    return CloudShareFileEntry.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
  }

  Future<CloudShareFileEntry> replaceWithRule(int id, HikerRule rule) async {
    final fullRule = await CloudShareRuleReuseHelper.hydrateRuleIfNeeded(rule);
    if (!CloudShareRuleReuseHelper.hasExecutablePayload(fullRule)) {
      throw Exception('规则「${fullRule.title}」缺少可执行脚本或子页面内容，已阻止空壳替换');
    }
    final contentText = extractRulePayloadJson(fullRule);
    final resp = await _requireAuth('PUT', '$_base/$id/file', data: {
      'contentText': contentText,
      'title': fullRule.title,
    });
    return CloudShareFileEntry.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
  }

  Future<CloudShareFileEntry> replaceWithCompactBackup(int id, {String? title}) async {
    final encoded = await DeepCloudCompactBackupCodec.encodeCurrentDatabaseGzip();
    final resp = await _requireAuth('PUT', '$_base/$id/file', data: {
      'payloadBase64': base64Encode(encoded.gzipBytes),
      'payloadEncoding': 'GZIP_BASE64',
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      'summary': '规则 ${encoded.ruleCount} · 源 ${encoded.ruleSourceCount} · 足迹 ${encoded.historyCount}',
    });
    return CloudShareFileEntry.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
  }

  Future<CloudShareFileEntry> updateSettings(
    int id, {
    int? expireDays,
    bool clearExpireAt = false,
    String? password,
    bool clearPassword = false,
  }) async {
    final resp = await _requireAuth('PATCH', '$_base/$id/settings', data: {
      'clearExpireAt': clearExpireAt,
      if (!clearExpireAt && expireDays != null && expireDays > 0)
        'expireAt': DateTime.now().add(Duration(days: expireDays)).toIso8601String().substring(0, 19),
      'clearPassword': clearPassword,
      if (!clearPassword && password != null && password.trim().isNotEmpty) 'password': password.trim(),
    });
    return CloudShareFileEntry.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
  }

  Future<CloudShareFileEntry> resetShareCode(int id) async {
    final resp = await _requireAuth('POST', '$_base/$id/reset-code');
    return CloudShareFileEntry.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
  }

  Future<void> deleteFile(int id) async {
    final resp = await _requireAuth('DELETE', '$_base/$id');
    _unwrapSuccess(resp);
  }

  Future<CloudSharePublicMeta> fetchPublicMeta(String rawCode) async {
    final parsed = parseShareUri(rawCode);
    final code = parsed?.code ?? rawCode.trim().toUpperCase();
    final auth = CloudAuthService.instance;
    try {
      final resp = await auth.dio.get('${auth.serverBaseUrl}$_base/public/$code/meta');
      return CloudSharePublicMeta.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
    } on DioException catch (e) {
      throw Exception(_extractDioMsg(e));
    }
  }

  Future<CloudSharePullResult> pullPublicFile(String rawInput, {String? password}) async {
    final parsed = parseShareUri(rawInput);
    final code = parsed?.code ?? rawInput.trim().toUpperCase();
    final effectivePwd = (password != null && password.isNotEmpty) ? password : parsed?.password;
    final auth = CloudAuthService.instance;

    final meta = await fetchPublicMeta(code);
    if (meta.expired) {
      throw Exception('分享码已过期');
    }
    if (meta.passwordProtected && (effectivePwd == null || effectivePwd.isEmpty)) {
      throw CloudSharePasswordRequiredException(code, meta: meta);
    }

    try {
      final resp = await auth.dio.post(
        '${auth.serverBaseUrl}$_base/public/$code/pull',
        data: {if (effectivePwd != null) 'password': effectivePwd},
      );
      final body = resp.data;
      if (body is Map && body['code']?.toString() == '403') {
        throw CloudSharePasswordRequiredException(code, meta: meta);
      }
      return CloudSharePullResult.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
    } on DioException catch (e) {
      if (e.response?.statusCode == 403 ||
          (e.response?.data is Map && e.response?.data['code']?.toString() == '403')) {
        throw CloudSharePasswordRequiredException(code, meta: meta);
      }
      throw Exception(_extractDioMsg(e));
    }
  }

  Future<Response<dynamic>> _requireAuth(String method, String path, {dynamic data}) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) {
      throw Exception('请先登录云端通行证后再使用规则云空间');
    }
    try {
      final resp = await auth.executeAuthorizedRequest(method, path, data: data);
      if (resp == null) {
        throw Exception('登录态已过期，请重新登录云端通行证');
      }
      return resp;
    } on DioException catch (e) {
      throw Exception(_extractDioMsg(e));
    }
  }

  static dynamic _unwrapSuccess(Response<dynamic> resp) {
    final body = resp.data;
    if (body is Map) {
      final code = body['code']?.toString();
      if (code != null && code != '200') {
        throw Exception((body['message'] ?? body['msg'])?.toString() ?? '请求失败');
      }
      if (body.containsKey('data')) return body['data'];
    }
    return body;
  }

  static String _extractDioMsg(DioException e) {
    final d = e.response?.data;
    if (d is Map && (d['message'] ?? d['msg']) != null) {
      return (d['message'] ?? d['msg']).toString();
    }
    return e.message ?? '网络请求失败';
  }
}
