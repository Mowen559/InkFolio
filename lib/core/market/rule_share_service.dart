import 'dart:convert';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../auth/cloud_auth_service.dart';
import 'cloud_share_drive_service.dart';

/// 支持的云剪贴板通道
enum CloudPasteProvider {
  /// cmd.im -> 云5oooole
  cmdIm,

  /// PasteMe -> 云6oooole
  pasteMe,
}

/// 短口令生成结果
class RuleShareResult {
  final String command;
  final String? cloudCode;
  final CloudPasteProvider? provider;
  final bool isCloudShort;

  const RuleShareResult({
    required this.command,
    this.cloudCode,
    required this.provider,
    required this.isCloudShort,
  });
}

/// 海阔规则短口令生成与云剪贴板随机分发服务
/// 自动在云剪切 5 (cmd.im) 与云剪切 6 (PasteMe) 间随机择一并支持自动故障转移，无需用户手动选择。
class RuleShareService {
  static final RuleShareService instance = RuleShareService._internal();
  factory RuleShareService() => instance;
  RuleShareService._internal();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
      },
    ),
  );

  /// 字段清洗与规范化：对齐 PC 端及海阔视界官方移动端规范
  /// 1. 彻底剔除 id, rule_id, source_json, source_hash 等本地数据库私有字段，避免移动端 SQLite 主键冲突
  /// 2. 字段名归一化：prerule -> preRule (驼峰), searchfind -> searchFind, detail_find -> detail_find_rule
  /// 3. version 严格整型数值化，彻底根除 Android FastJSON "cast error, field : version, value 0.0"
  /// 4. pages 规整为标准 JSON 字符串
  Map<String, dynamic> sanitizeRuleForExport(HikerRule rule) {
    final map = Map<String, dynamic>.from(rule.toMap());
    const internalFields = [
      'id',
      'rule_id',
      'source_hash',
      'source_kind',
      'imported_at',
      'is_deleted',
      'deleted_at',
      'create_time',
      'update_time',
      'ext',
      'dependent',
      'group_lpcolumn',
      '_ruleObj',
      'lastusetime',
    ];
    for (final f in internalFields) {
      map.remove(f);
    }
    if (!rule.isDeepApp) {
      map.remove('source_json');
    }

    // 驼峰命名 preRule
    if (map['prerule'] != null && map['preRule'] == null) {
      map['preRule'] = map['prerule'];
    }
    map.remove('prerule');
    map.remove('pre_rule');

    // 字段映射归一化
    if (map['search_find'] != null && map['searchFind'] == null) {
      map['searchFind'] = map['search_find'];
    }
    map.remove('search_find');

    if (map['detail_find'] != null && map['detail_find_rule'] == null) {
      map['detail_find_rule'] = map['detail_find'];
    }
    map.remove('detail_find');

    if (map['sdetail_find'] != null && map['sdetail_find_rule'] == null) {
      map['sdetail_find_rule'] = map['sdetail_find'];
    }
    map.remove('sdetail_find');

    // 严格整数 version，彻底根除 FastJSON "cast error, field : version, value 0.0"
    final rawVerStr = rule.version.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final intVer = int.tryParse(rawVerStr);
    map['version'] = intVer ?? 0;

    // pages 规整为标准 JSON 字符串
    if (map['pages'] != null && map['pages'] is! String) {
      try {
        map['pages'] = jsonEncode(map['pages']);
      } catch (_) {
        map['pages'] = '[]';
      }
    }

    return map;
  }

  /// 构造标准离线分享口令（携带海阔官方小程序识别前缀，供云剪贴板托管与离线兜底）
  String buildStandardRuleCommand(HikerRule rule) {
    final title = rule.title.trim().isNotEmpty ? rule.title.trim() : '海阔规则';
    final map = sanitizeRuleForExport(rule);
    final jsonStr = jsonEncode(map);
    final b64 = base64Encode(utf8.encode(jsonStr));
    return '海阔视界规则分享，当前分享的是：小程序【$title】￥home_rule_v2￥base64://@$title@$b64';
  }

  /// 主选 PasteMe (云6oooole，海阔全版本原生唯一通用支持)，cmd.im 仅作为网络异常时的静默备选
  @visibleForTesting
  List<CloudPasteProvider> pickCloudPasteProviders({math.Random? random}) {
    return const [CloudPasteProvider.pasteMe, CloudPasteProvider.cmdIm];
  }

  @visibleForTesting
  String? parseCmdImLocation(String? location) {
    if (location == null || location.trim().isEmpty) return null;
    final codeId = location.trim().replaceFirst(RegExp(r'^/+'), '');
    if (codeId.isEmpty) return null;
    return '云5oooole/xxxxxx/$codeId';
  }

  @visibleForTesting
  String? parsePasteMeResponse(dynamic raw) {
    dynamic data = raw;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } catch (_) {
        return null;
      }
    }
    if (data is! Map) return null;
    if (data['result_code'] != 'SUCCESS') return null;
    final inner = data['data'];
    if (inner is! Map) return null;
    final codeId = inner['path']?.toString().trim() ?? '';
    if (codeId.isEmpty) return null;
    final password = inner['password']?.toString().trim() ?? '';
    return password.isNotEmpty && password != 'xxxxxx'
        ? '云6oooole/xxxxxx/$codeId@$password'
        : '云6oooole/xxxxxx/$codeId';
  }

  Future<String?> _uploadToCmdIm(String content) async {
    final resp = await _dio.post(
      'https://cmd.im/',
      data: 'txt=${Uri.encodeQueryComponent(content)}',
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    final location = resp.headers.value('location');
    return parseCmdImLocation(location);
  }

  Future<String?> _uploadToPasteMe(String content) async {
    final resp = await _dio.post(
      'https://pasteme.tyrantg.com/api/create',
      data: {'content': content},
      options: Options(
        contentType: Headers.jsonContentType,
      ),
    );
    return parsePasteMeResponse(resp.data);
  }

  /// 生成规则标准短口令（格式对齐 PC 端：两行式云口令，失败自动降级为标准离线口令）
  /// 云口令标准格式：
  /// 云6oooole/xxxxxx/<path>
  /// 小程序：<title>
  Future<RuleShareResult> generateShortCommand(
    HikerRule rule, {
    math.Random? random,
  }) async {
    // 规则双轨分流：墨海原生 DeepApp 优先使用原生规则云空间 (dccloud://)，原海阔规则保留云剪贴板通道
    if (rule.isDeepApp) {
      if (CloudAuthService.instance.isLoggedIn) {
        final uploaded = await CloudShareDriveService.instance.uploadNativeRule(rule);
        return RuleShareResult(
          command: uploaded.shareUri,
          cloudCode: uploaded.activeShareCode,
          provider: null,
          isCloudShort: true,
        );
      }
      throw Exception('墨海原生规则请先登录云端通行证后上传至规则云空间，或使用离线完整口令');
    }

    final standardCmd = buildStandardRuleCommand(rule);
    final title = rule.title.trim().isNotEmpty ? rule.title.trim() : '海阔规则';
    final providers = pickCloudPasteProviders(random: random);

    for (final provider in providers) {
      try {
        final cloudToken = provider == CloudPasteProvider.cmdIm
            ? await _uploadToCmdIm(standardCmd)
            : await _uploadToPasteMe(standardCmd);
        if (cloudToken != null && cloudToken.isNotEmpty) {
          // 两行式短口令：第一行纯云短码，第二行小程序标题，无前置【】￥符号
          final shareCommand = '$cloudToken\n小程序：$title';
          return RuleShareResult(
            command: shareCommand,
            cloudCode: cloudToken,
            provider: provider,
            isCloudShort: true,
          );
        }
      } catch (e) {
        debugPrint('[RuleShareService] ${provider.name} 上传失败，自动切换备选通道: $e');
      }
    }

    return RuleShareResult(
      command: standardCmd,
      cloudCode: null,
      provider: null,
      isCloudShort: false,
    );
  }

  /// 上传纯文本到云剪贴板（对齐海阔原生 sharePaste(content, paste)）
  Future<String> uploadTextPaste(String content, {String? preferred}) async {
    final text = content.trim();
    if (text.isEmpty) return '';
    final pref = (preferred ?? '').toLowerCase();
    final providers = pref.contains('5') || pref.contains('cmd')
        ? const [CloudPasteProvider.cmdIm, CloudPasteProvider.pasteMe]
        : const [CloudPasteProvider.pasteMe, CloudPasteProvider.cmdIm];
    for (final provider in providers) {
      try {
        final token = provider == CloudPasteProvider.cmdIm
            ? await _uploadToCmdIm(text)
            : await _uploadToPasteMe(text);
        if (token != null && token.isNotEmpty) return token;
      } catch (e) {
        debugPrint('[RuleShareService] uploadTextPaste(${provider.name}) 失败: $e');
      }
    }
    return '';
  }
}
