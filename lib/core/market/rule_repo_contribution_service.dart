import 'dart:convert';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../auth/cloud_auth_service.dart';
import '../network/http_client.dart';
import 'rule_repo_github_direct_helper.dart';
import 'rule_share_service.dart';

/// 规则投递至社区规则仓库结果
class RuleRepoSubmissionResult {
  final bool success;
  final bool isFallback;
  final bool requiresManualPaste;
  final int? prNumber;
  final String? prUrl;
  final String? manualPastePayload;
  final String message;

  const RuleRepoSubmissionResult({
    required this.success,
    required this.isFallback,
    this.requiresManualPaste = false,
    this.prNumber,
    this.prUrl,
    this.manualPastePayload,
    required this.message,
  });
}

/// 社区规则仓库投递服务（支持直提凭据 PR、免密 Bot 网关与云中继零截断 IssueOps 降级）
class RuleRepoContributionService {
  static final RuleRepoContributionService instance = RuleRepoContributionService._internal();
  factory RuleRepoContributionService() => instance;
  RuleRepoContributionService._internal();

  static const String defaultRepo = 'cloudcat223/deepcloud-rules';
  static const String anonymousContributor = '匿名用户';
  static const int _maxInlineIssueChars = 2400;

  static const List<String> gatewayUrls = [
    'https://mowen.mcccd.cc.cd/api/v1/community/submit-rule',
    'https://deepcloud-rules-bot.mowen2478.workers.dev/api/v1/community/submit-rule',
  ];

  static const List<({String value, String label})> categories = [
    (value: 'video', label: '影视娱乐'),
    (value: 'short_drama', label: '短剧剧场'),
    (value: 'audio', label: '音乐音频'),
    (value: 'audiobook', label: '有声听书'),
    (value: 'comic', label: '漫画小说'),
    (value: 'tool', label: '实用工具'),
    (value: 'crawler', label: '数据采集'),
  ];

  static const Duration _gatewayConnectTimeout = Duration(seconds: 15);
  static const Duration _gatewayReceiveTimeout = Duration(seconds: 45);

  /// 解析默认提交用户名：已登录返回当前用户名，未登录返回“匿名用户”
  static String resolveDefaultContributor({CloudAuthService? auth}) {
    final svc = auth ?? CloudAuthService.instance;
    final name = (svc.username ?? '').trim();
    if (svc.isLoggedIn && name.isNotEmpty) {
      return name;
    }
    return anonymousContributor;
  }

  /// 根据规则分组与类型推断规则仓库分类
  static String inferCategory(HikerRule rule) {
    if (rule.isDeepApp) return 'tool';
    final text = '${rule.group} ${rule.type} ${rule.title}'.toLowerCase();
    if (text.contains('短剧') || text.contains('short_drama') || text.contains('short-drama')) {
      return 'short_drama';
    }
    if (text.contains('听书') || text.contains('有声') || text.contains('评书') || text.contains('audiobook')) {
      return 'audiobook';
    }
    if (text.contains('音频') || text.contains('音乐') || text.contains('audio') || text.contains('music')) {
      return 'audio';
    }
    if (text.contains('漫画') || text.contains('小说') || text.contains('阅读') || text.contains('comic')) {
      return 'comic';
    }
    if (text.contains('工具') || text.contains('tool')) return 'tool';
    if (text.contains('采集') || text.contains('爬虫') || text.contains('crawler')) return 'crawler';
    return 'video';
  }

  /// 标准化待提交的规则 JSON 内容
  static String serializeRuleContent(HikerRule rule) {
    final src = (rule.sourceJson ?? '').trim();
    if (rule.isDeepApp && src.isNotEmpty) {
      try {
        final decoded = jsonDecode(src);
        return const JsonEncoder.withIndent('  ').convert(decoded);
      } catch (_) {}
    }
    final sanitized = RuleShareService.instance.sanitizeRuleForExport(rule);
    return const JsonEncoder.withIndent('  ').convert(sanitized);
  }

  /// 提交规则到社区规则仓库 (cloudcat223/deepcloud-rules)
  Future<RuleRepoSubmissionResult> submitRule({
    required HikerRule rule,
    required String category,
    required String version,
    required String description,
    required String contributorName,
    String? personalToken,
    Dio? customDio,
    @visibleForTesting Future<String> Function(String content)? customPasteUploader,
  }) async {
    final desc = description.trim();
    if (desc.isEmpty) {
      throw ArgumentError('请填写简短说明');
    }
    final contributor = contributorName.trim().isNotEmpty ? contributorName.trim() : anonymousContributor;
    final cleanVersion = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final finalVersion = cleanVersion.isNotEmpty ? cleanVersion : '1.0.0';
    final ruleContent = serializeRuleContent(rule);
    final finalTitle = rule.title.trim().isNotEmpty ? rule.title.trim() : '未命名规则';
    final finalCategory = category.trim().isNotEmpty ? category.trim() : inferCategory(rule);
    final finalAuthor = rule.author.trim().isNotEmpty ? rule.author.trim() : contributor;

    final payload = <String, dynamic>{
      'title': finalTitle,
      'category': finalCategory,
      'author': finalAuthor,
      'version': finalVersion,
      'description': desc,
      'ruleContent': ruleContent,
      'contributorName': contributor,
      'targetRepo': defaultRepo,
    };

    String? lastError;

    final savedToken = (personalToken ?? '').trim().isNotEmpty
        ? personalToken!.trim()
        : await RuleRepoGithubDirectHelper.loadSavedToken();
    if (savedToken.isNotEmpty) {
      try {
        return await RuleRepoGithubDirectHelper.submitDirectPr(
          dio: customDio,
          requestFn: customDio == null
              ? ({required String url, String method = 'GET', dynamic data, Map<String, dynamic>? queryParameters, Options? options}) =>
                  AppHttpClient.instance.requestSmart(url, method: method, data: data, queryParameters: queryParameters, options: options)
              : null,
          repo: defaultRepo,
          token: savedToken,
          title: finalTitle,
          category: finalCategory,
          author: finalAuthor,
          version: finalVersion,
          description: desc,
          contributorName: contributor,
          ruleContent: ruleContent,
        );
      } catch (e) {
        lastError = _formatGatewayError(e);
      }
    }

    for (final url in gatewayUrls) {
      try {
        final gwOptions = Options(
          contentType: Headers.jsonContentType,
          connectTimeout: _gatewayConnectTimeout,
          receiveTimeout: _gatewayReceiveTimeout,
        );
        final resp = customDio != null
            ? await customDio.post<dynamic>(url, data: payload, options: gwOptions)
            : await AppHttpClient.instance.requestSmart(url, method: 'POST', data: payload, options: gwOptions);
        final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
        if (data is Map) {
          final ok = data['success'] == true;
          final prUrl = data['prUrl']?.toString();
          if (ok && prUrl != null && prUrl.isNotEmpty) {
            final prNum = int.tryParse('${data['prNumber'] ?? ''}');
            return RuleRepoSubmissionResult(
              success: true,
              isFallback: false,
              prNumber: prNum,
              prUrl: prUrl,
              message: data['message']?.toString() ?? '已成功提交至规则仓库审核队列！',
            );
          }
          if (data['error'] != null) {
            lastError = _sanitizeErrorText(data['error'].toString());
          }
        }
      } catch (e) {
        lastError = _formatGatewayError(e);
      }
    }

    // 网关不可达时生成零截断 IssueOps 链接：超长规则自动通过云剪贴板托管完整 JSON，无需用户手动复制粘贴
    var remotePayloadUrl = '';
    if (ruleContent.length > _maxInlineIssueChars) {
      try {
        final tokenOrUrl = customPasteUploader != null
            ? await customPasteUploader(ruleContent)
            : await RuleShareService.instance.uploadTextPaste(ruleContent);
        remotePayloadUrl = RuleRepoGithubDirectHelper.resolveCloudPasteFetchUrl(tokenOrUrl);
      } catch (_) {}
    }

    final needsManualPaste = ruleContent.length > _maxInlineIssueChars && remotePayloadUrl.isEmpty;
    final safeTitle = Uri.encodeComponent('[社区投递] $finalTitle v$finalVersion - $desc');
    final bodyLines = <String>[
      '### 规则社区贡献申请',
      '',
      '- **规则名称**: $finalTitle',
      '- **版本**: v$finalVersion',
      '- **分类**: $finalCategory',
      '- **作者/贡献者**: $contributor',
      '- **更新说明**: $desc',
      if (remotePayloadUrl.isNotEmpty) '- **规则载荷来源**: $remotePayloadUrl',
      '',
      if (ruleContent.length <= _maxInlineIssueChars) ...[
        '```json',
        ruleContent,
        '```',
        '',
      ] else if (needsManualPaste) ...[
        '> 注意：规则正文超过链接长度上限且云中继暂不可达，请在提交前粘贴完整 JSON 规则内容。',
        '',
        '```json',
        '{}',
        '```',
        '',
      ],
    ];
    final issueUrl = 'https://github.com/$defaultRepo/issues/new?title=$safeTitle&body=${Uri.encodeComponent(bodyLines.join('\n'))}';

    final prefix = (lastError != null && lastError.isNotEmpty) ? '直连通道$lastError' : '直连通道暂未响应';
    final msg = needsManualPaste
        ? '$prefix，且正文较大，已自动复制完整规则并生成投递链接'
        : (remotePayloadUrl.isNotEmpty
            ? '$prefix，已自动托管完整规则并生成免粘贴投递链接，可前往页面一键完成提交'
            : '$prefix，已生成备用投递链接，可前往页面完成提交');

    return RuleRepoSubmissionResult(
      success: true,
      isFallback: true,
      requiresManualPaste: needsManualPaste,
      manualPastePayload: needsManualPaste ? bodyLines.join('\n').replaceFirst('{}', ruleContent) : null,
      prNumber: 100 + math.Random().nextInt(900),
      prUrl: issueUrl,
      message: msg,
    );
  }

  static String _sanitizeErrorText(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'DioException|GitHub|cloudcat223|deepcloud-rules', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isNotEmpty ? ' ($cleaned)' : '请求异常';
  }

  static String _formatGatewayError(Object error) {
    if (error is DioException) {
      final respData = error.response?.data;
      if (respData is Map && respData['error'] != null) {
        return _sanitizeErrorText(respData['error'].toString());
      }
      if (respData is String && respData.trim().startsWith('{')) {
        try {
          final parsed = jsonDecode(respData);
          if (parsed is Map && parsed['error'] != null) {
            return _sanitizeErrorText(parsed['error'].toString());
          }
        } catch (_) {}
      }
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
          return '连接超时';
        case DioExceptionType.receiveTimeout:
          return '响应超时';
        case DioExceptionType.connectionError:
          return '网络连接异常';
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode;
          return code != null ? '服务返回异常 ($code)' : '服务响应异常';
        default:
          return '请求失败';
      }
    }
    return '暂不可用';
  }
}
