import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import '../../domain/models/hiker_rule_export_serializer.dart';
import '../../domain/models/rule.dart';
import '../auth/cloud_auth_service.dart';
import 'cloud_share_drive_models.dart';
import 'cloud_share_rule_reuse_helper.dart';
import 'cloud_share_upload_stream_helper.dart';
import 'export/deepcloud_compact_backup_codec.dart';

export 'cloud_share_drive_models.dart';
export 'cloud_share_rule_reuse_helper.dart'
    show CloudShareResolutionResult, CloudShareReuseStatus, CloudShareRuleReuseHelper;
export 'cloud_share_upload_stream_helper.dart'
    show CloudUploadProgress, CloudUploadStage, CloudShareUploadStreamHelper;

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
    int minBytesPerSecond = CloudShareUploadStreamHelper.defaultMinBytesPerSecond,
    int maxBytesPerSecond = CloudShareUploadStreamHelper.defaultMaxBytesPerSecond,
    void Function(CloudUploadProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    onProgress?.call(CloudUploadProgress(
      stage: CloudUploadStage.compressing,
      sentBytes: 0,
      totalBytes: 0,
      bytesPerSecond: 0,
      minRateBytesPerSec: minBytesPerSecond,
      maxRateBytesPerSec: maxBytesPerSecond,
    ));
    final encoded = await DeepCloudCompactBackupCodec.encodeCurrentDatabaseGzip();
    final effectiveTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : '备份 ${DateTime.now().toString().substring(0, 16)}';
    final summary =
        '规则 ${encoded.ruleCount} · 源 ${encoded.ruleSourceCount} · 足迹 ${encoded.historyCount} · 收藏 ${encoded.favoriteCount}';
    return _sendStreamingMultipart(
      method: 'POST',
      path: '$_base/upload',
      bytes: encoded.gzipBytes,
      minBytesPerSecond: minBytesPerSecond,
      maxBytesPerSecond: maxBytesPerSecond,
      onProgress: onProgress,
      cancelToken: cancelToken,
      dataBuilder: CloudShareUploadStreamHelper.buildMultipartDataBuilder(
        bytes: encoded.gzipBytes,
        filename: 'deepcloud-backup.dcbkv2.gz',
        fileType: 'FULL_BACKUP',
        minBytesPerSecond: minBytesPerSecond,
        maxBytesPerSecond: maxBytesPerSecond,
        title: effectiveTitle,
        summary: summary,
        password: password,
        expireDays: expireDays,
      ),
    );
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

  Future<CloudShareFileEntry> replaceWithCompactBackup(
    int id, {
    String? title,
    int minBytesPerSecond = CloudShareUploadStreamHelper.defaultMinBytesPerSecond,
    int maxBytesPerSecond = CloudShareUploadStreamHelper.defaultMaxBytesPerSecond,
    void Function(CloudUploadProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    onProgress?.call(CloudUploadProgress(
      stage: CloudUploadStage.compressing,
      sentBytes: 0,
      totalBytes: 0,
      bytesPerSecond: 0,
      minRateBytesPerSec: minBytesPerSecond,
      maxRateBytesPerSec: maxBytesPerSecond,
    ));
    final encoded = await DeepCloudCompactBackupCodec.encodeCurrentDatabaseGzip();
    final summary = '规则 ${encoded.ruleCount} · 源 ${encoded.ruleSourceCount} · 足迹 ${encoded.historyCount}';
    return _sendStreamingMultipart(
      method: 'PUT',
      path: '$_base/$id/file/upload',
      bytes: encoded.gzipBytes,
      minBytesPerSecond: minBytesPerSecond,
      maxBytesPerSecond: maxBytesPerSecond,
      onProgress: onProgress,
      cancelToken: cancelToken,
      dataBuilder: CloudShareUploadStreamHelper.buildReplaceMultipartDataBuilder(
        bytes: encoded.gzipBytes,
        filename: 'deepcloud-backup.dcbkv2.gz',
        fileType: 'FULL_BACKUP',
        minBytesPerSecond: minBytesPerSecond,
        maxBytesPerSecond: maxBytesPerSecond,
        title: title,
        summary: summary,
      ),
    );
  }

  Future<CloudShareFileEntry> _sendStreamingMultipart({
    required String method,
    required String path,
    required Uint8List bytes,
    required int minBytesPerSecond,
    required int maxBytesPerSecond,
    required FormData Function() dataBuilder,
    void Function(CloudUploadProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final totalPayload = bytes.length;
    onProgress?.call(CloudUploadProgress(
      stage: CloudUploadStage.uploading,
      sentBytes: 0,
      totalBytes: totalPayload,
      bytesPerSecond: 0,
      minRateBytesPerSec: minBytesPerSecond,
      maxRateBytesPerSec: maxBytesPerSecond,
    ));
    final tracker = CloudUploadSpeedTracker();
    final resp = await _requireAuth(
      method,
      path,
      dataBuilder: dataBuilder,
      cancelToken: cancelToken,
      onSendProgress: (sent, total) {
        final effectiveTotal = total > 0 ? total : totalPayload;
        final clampedSent = sent.clamp(0, effectiveTotal);
        onProgress?.call(CloudUploadProgress(
          stage: CloudUploadStage.uploading,
          sentBytes: clampedSent,
          totalBytes: effectiveTotal,
          bytesPerSecond: tracker.sample(clampedSent),
          minRateBytesPerSec: minBytesPerSecond,
          maxRateBytesPerSec: maxBytesPerSecond,
        ));
      },
    );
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

    final meta = await fetchPublicMeta(code);
    if (meta.expired) {
      throw Exception('分享码已过期');
    }
    if (meta.passwordProtected && (effectivePwd == null || effectivePwd.isEmpty)) {
      throw CloudSharePasswordRequiredException(code, meta: meta);
    }

    final auth = CloudAuthService.instance;
    try {
      final resp = await auth.dio.post(
        '${auth.serverBaseUrl}$_base/public/$code/pull',
        data: {if (effectivePwd != null) 'password': effectivePwd},
      );
      final body = resp.data;
      if (body is Map && body['code']?.toString() == '403') {
        throw CloudSharePasswordRequiredException(code, meta: meta);
      }
      final pulled = CloudSharePullResult.fromJson(Map<String, dynamic>.from(_unwrapSuccess(resp) as Map));
      return await hydrateDirectDownloadIfNeeded(pulled);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map && data['code']?.toString() == 'INK_BALANCE_INSUFFICIENT') {
        throw Exception((data['message'] ?? data['msg'])?.toString() ?? '墨水余额不足，请先签到或公开分享规则获取墨水');
      }
      if (e.response?.statusCode == 403 ||
          (data is Map && data['code']?.toString() == '403')) {
        throw CloudSharePasswordRequiredException(code, meta: meta);
      }
      throw Exception(_extractDioMsg(e));
    }
  }

  Future<Response<dynamic>> _requireAuth(
    String method,
    String path, {
    dynamic data,
    dynamic Function()? dataBuilder,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) {
      throw Exception('请先登录云端通行证后再使用规则云空间');
    }
    try {
      final resp = await auth.executeAuthorizedRequest(
        method,
        path,
        data: data,
        dataBuilder: dataBuilder,
        onSendProgress: onSendProgress,
        cancelToken: cancelToken,
      );
      if (resp == null) {
        throw Exception('登录态已过期，请重新登录云端通行证');
      }
      return resp;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        throw Exception('已取消上传');
      }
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

  /// 格式化云空间异常提示，避免出现 FormatUnexpected 等前缀截断
  static String formatError(Object error) {
    final msg = error.toString().trim();
    for (final prefix in const ['Exception: ', 'FormatException: ', 'StateError: ']) {
      if (msg.startsWith(prefix)) {
        return msg.substring(prefix.length).trim();
      }
    }
    return msg;
  }

  /// 当服务端采用 DIRECT_URL 预签名直链下发时，自动下载并还原为标准 CloudSharePullResult
  static Future<CloudSharePullResult> hydrateDirectDownloadIfNeeded(
    CloudSharePullResult pulled, {
    Future<Uint8List> Function(String url)? downloader,
  }) async {
    final hasInline = (pulled.contentText?.isNotEmpty ?? false) || (pulled.contentBase64?.isNotEmpty ?? false);
    final url = pulled.downloadUrl?.trim() ?? '';
    if (hasInline || url.isEmpty) return pulled;

    final bytes = downloader != null
        ? await downloader(url)
        : await _downloadDirectBytes(url);
    if (bytes.isEmpty) {
      throw Exception('云端直链返回空文件，请稍后重试');
    }

    final comp = (pulled.compression ?? '').toUpperCase();
    final fmt = pulled.contentFormat.toUpperCase();
    String nextFormat = pulled.contentFormat;
    String? nextText;
    String? nextBase64;

    if (comp == 'ZIP' || fmt == 'ZIP_BASE64') {
      nextFormat = 'ZIP_BASE64';
      nextBase64 = base64Encode(bytes);
    } else if (pulled.fileType.toUpperCase() != 'NATIVE_RULE' && (comp == 'GZIP' || fmt == 'GZIP_BASE64')) {
      nextFormat = 'GZIP_BASE64';
      nextBase64 = base64Encode(bytes);
    } else {
      final isGzip = comp == 'GZIP' || (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b);
      final raw = isGzip ? gzip.decode(bytes) : bytes;
      final isDcbkv2 = raw.length >= 6 && utf8.decode(raw.sublist(0, 6), allowMalformed: true) == 'DCBKV2';
      if (pulled.fileType.toUpperCase() != 'NATIVE_RULE' && isDcbkv2) {
        nextFormat = 'DCBKV2_BASE64';
        nextBase64 = base64Encode(raw);
      } else {
        nextText = utf8.decode(raw);
      }
    }

    return CloudSharePullResult(
      fileId: pulled.fileId,
      fileType: pulled.fileType,
      appId: pulled.appId,
      title: pulled.title,
      summary: pulled.summary,
      ownerUsername: pulled.ownerUsername,
      shareCode: pulled.shareCode,
      contentFormat: nextFormat,
      contentText: nextText,
      contentBase64: nextBase64,
      rawSizeBytes: pulled.rawSizeBytes,
      billedSizeBytes: pulled.billedSizeBytes,
      deliveryMode: pulled.deliveryMode,
      downloadUrl: pulled.downloadUrl,
      compression: pulled.compression,
      inkCharged: pulled.inkCharged,
      unlockedByMe: pulled.unlockedByMe,
      staleWarning: pulled.staleWarning,
      staleDays: pulled.staleDays,
    );
  }

  static Future<Uint8List> _downloadDirectBytes(String url) async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 3),
    ));
    final resp = await dio.get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(resp.data ?? const []);
  }

  static String _extractDioMsg(DioException e) {
    final d = e.response?.data;
    if (d is Map && (d['message'] ?? d['msg']) != null) {
      return (d['message'] ?? d['msg']).toString();
    }
    return e.message ?? '网络请求失败';
  }
}
