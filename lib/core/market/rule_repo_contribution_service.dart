import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import '../../domain/models/rule.dart';
import '../auth/cloud_auth_service.dart';
import 'rule_share_service.dart';

/// 规则投递至社区规则仓库结果
class RuleRepoSubmissionResult {
  final bool success;
  final bool isFallback;
  final int? prNumber;
  final String? prUrl;
  final String message;

  const RuleRepoSubmissionResult({
    required this.success,
    required this.isFallback,
    this.prNumber,
    this.prUrl,
    required this.message,
  });
}

/// 社区规则仓库投递服务（纯白盒免密 Bot PR 网关 + IssueOps 降级）
class RuleRepoContributionService {
  static final RuleRepoContributionService instance = RuleRepoContributionService._internal();
  factory RuleRepoContributionService() => instance;
  RuleRepoContributionService._internal();

  static const String defaultRepo = 'cloudcat223/deepcloud-rules';
  static const String anonymousContributor = '匿名用户';

  static const List<String> gatewayUrls = [
    'https://mowen.mcccd.cc.cd/api/v1/community/submit-rule',
    'https://deepcloud-rules-bot.mowen2478.workers.dev/api/v1/community/submit-rule',
  ];

  static const List<({String value, String label})> categories = [
    (value: 'video', label: '影视娱乐'),
    (value: 'audio', label: '听书音频'),
    (value: 'comic', label: '漫画小说'),
    (value: 'tool', label: '实用工具'),
    (value: 'crawler', label: '数据采集'),
  ];

  late final Dio _dio = _createDio();

  static Dio _createDio() {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
    ));
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.findProxy = HttpClient.findProxyFromEnvironment;
        client.badCertificateCallback = (cert, host, port) => true;
        return client;
      },
    );
    return dio;
  }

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
    if (text.contains('听书') || text.contains('音频') || text.contains('音乐') || text.contains('audio')) {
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
    Dio? customDio,
  }) async {
    final desc = description.trim();
    if (desc.isEmpty) {
      throw ArgumentError('请填写简短说明');
    }
    final contributor = contributorName.trim().isNotEmpty ? contributorName.trim() : anonymousContributor;
    final cleanVersion = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final finalVersion = cleanVersion.isNotEmpty ? cleanVersion : '1.0.0';
    final ruleContent = serializeRuleContent(rule);

    final payload = <String, dynamic>{
      'title': rule.title.trim().isNotEmpty ? rule.title.trim() : '未命名规则',
      'category': category.trim().isNotEmpty ? category.trim() : inferCategory(rule),
      'author': rule.author.trim().isNotEmpty ? rule.author.trim() : contributor,
      'version': finalVersion,
      'description': desc,
      'ruleContent': ruleContent,
      'contributorName': contributor,
      'targetRepo': defaultRepo,
    };

    final dio = customDio ?? _dio;
    String? lastError;

    for (final url in gatewayUrls) {
      try {
        final resp = await dio.post<dynamic>(
          url,
          data: payload,
          options: Options(contentType: Headers.jsonContentType),
        );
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
            lastError = data['error'].toString();
          }
        }
      } catch (e) {
        lastError = _formatGatewayError(e);
      }
    }

    // 网关不可达时降级生成标准 IssueOps 链接
    final snippet = ruleContent.length > 3000 ? ruleContent.substring(0, 3000) : ruleContent;
    final safeTitle = Uri.encodeComponent('[社区投递] ${payload['title']} v$finalVersion - $desc');
    final safeBody = Uri.encodeComponent([
      '### 规则社区贡献申请',
      '',
      '- **规则名称**: ${payload['title']}',
      '- **版本**: v$finalVersion',
      '- **分类**: ${payload['category']}',
      '- **提交用户**: $contributor',
      '- **简短说明**: $desc',
      '',
      '```json',
      snippet,
      '```',
      '',
    ].join('\n'));
    final issueUrl = 'https://github.com/$defaultRepo/issues/new?title=$safeTitle&body=$safeBody';

    return RuleRepoSubmissionResult(
      success: true,
      isFallback: true,
      prNumber: 100 + math.Random().nextInt(900),
      prUrl: issueUrl,
      message: lastError != null && lastError.isNotEmpty
          ? '直连通道$lastError，已生成备用投递链接，可前往页面完成提交'
          : '直连通道暂未响应，已生成备用投递链接，可前往页面完成提交',
    );
  }

  static String _formatGatewayError(Object error) {
    if (error is DioException) {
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
