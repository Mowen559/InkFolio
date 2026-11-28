import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule_source.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import 'market_service.dart';

/// 探测到的规则仓库元信息
class DetectedRuleRepo {
  final String url;
  final String name;
  final int ruleCount;
  final String? description;

  const DetectedRuleRepo({
    required this.url,
    required this.name,
    this.ruleCount = 0,
    this.description,
  });
}

/// 规则仓库索引嗅探与自动入源服务
///
/// 识别 `rules-index.json` 直链及 `{"rules": [{"ruleUrl": ...}]}` 索引载荷，
/// 自动将其登记或激活到 `AppDatabase.hk_rule_sources`，避免误作为普通小程序批量导入。
class RuleRepoAutoRegistrar {
  RuleRepoAutoRegistrar._();

  @visibleForTesting
  static Future<String> Function(String url)? testTextFetcher;

  /// 判断文本是否为单条规则仓库索引 URL
  static bool looksLikeRepoIndexUrl(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty || text.contains('\n') || text.contains('\r')) return false;
    final uri = Uri.tryParse(text);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return false;
    final path = uri.path.toLowerCase();
    return path.endsWith('/rules-index.json') ||
        path.endsWith('/repo-index.json') ||
        path.endsWith('/rules_index.json') ||
        path == 'rules-index.json';
  }

  /// 从仓库地址推导默认名称（绝不硬编码特定第三方名称）
  static String deriveRepoNameFromUrl(String rawUrl) {
    final clean = rawUrl.trim();
    final jsDelivrMatch = RegExp(r'^https?://[^/]+/gh/([^/@]+)/([^/@]+)@').firstMatch(clean);
    if (jsDelivrMatch != null) {
      return '${jsDelivrMatch.group(1)}/${jsDelivrMatch.group(2)}';
    }
    final rawGhMatch = RegExp(r'^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/').firstMatch(clean);
    if (rawGhMatch != null) {
      return '${rawGhMatch.group(1)}/${rawGhMatch.group(2)}';
    }
    final uri = Uri.tryParse(clean);
    if (uri != null && uri.host.isNotEmpty) {
      return uri.host;
    }
    return '规则仓库';
  }

  /// 识别 JSON 字符串是否为规则仓库索引（非可运行 HikerRule 正文）
  static DetectedRuleRepo? detectRepoMetadataFromJson(
    String rawJson, {
    required String sourceUrl,
  }) {
    try {
      final decoded = jsonDecode(rawJson.trim());
      if (decoded is! Map) return null;
      if (decoded['find_rule'] != null ||
          decoded['findRule'] != null ||
          decoded['kind'] == 'DeepApp') {
        return null;
      }
      final rules = decoded['rules'];
      if (rules is! List) return null;

      bool hasIndexSummaryEntry = false;
      bool hasRunnableRuleFields = false;
      for (final item in rules) {
        if (item is! Map) continue;
        final ruleUrl = item['ruleUrl']?.toString().trim() ?? '';
        if (ruleUrl.isNotEmpty) {
          hasIndexSummaryEntry = true;
        }
        if (item['find_rule'] != null ||
            item['findRule'] != null ||
            item['pages'] != null ||
            item['kind'] == 'DeepApp') {
          hasRunnableRuleFields = true;
        }
      }

      final isRepoIndex = hasRunnableRuleFields
          ? false
          : (hasIndexSummaryEntry ||
              (rules.isEmpty &&
                  (decoded.containsKey('repository') || looksLikeRepoIndexUrl(sourceUrl))));
      if (!isRepoIndex) return null;

      final rawName = decoded['name']?.toString().trim() ??
          decoded['repoName']?.toString().trim() ??
          decoded['title']?.toString().trim() ??
          decoded['repository']?.toString().trim() ??
          '';
      final resolvedName = rawName.isNotEmpty ? rawName : deriveRepoNameFromUrl(sourceUrl);
      final desc = decoded['description']?.toString().trim();

      return DetectedRuleRepo(
        url: sourceUrl.trim(),
        name: resolvedName,
        ruleCount: rules.length,
        description: (desc == null || desc.isEmpty) ? null : desc,
      );
    } catch (_) {
      return null;
    }
  }

  /// 探测远程 URL 是否返回规则仓库索引（同时返回已拉取文本避免上层重复请求）
  static Future<({DetectedRuleRepo? repo, String? fetchedText})> inspectUrlAsRepoIndex(
    String rawUrl, {
    Future<String> Function(String url)? textFetcher,
  }) async {
    final cleanUrl = rawUrl.trim();
    final isKnownIndexUrl = looksLikeRepoIndexUrl(cleanUrl);
    final fetcher = textFetcher ??
        testTextFetcher ??
        ((u) => AppHttpClient.instance.fetchText(u, timeoutMs: 10000));
    final candidates = MarketService.buildMirrorUrls(cleanUrl, preferFreshOrigin: true);
    final targets = candidates.isNotEmpty ? candidates : [cleanUrl];

    String? lastBody;
    for (final candidate in targets) {
      try {
        final body = (await fetcher(candidate)).trim();
        if (body.isEmpty) continue;
        lastBody = body;
        final meta = detectRepoMetadataFromJson(body, sourceUrl: cleanUrl);
        if (meta != null) {
          return (repo: meta, fetchedText: body);
        }
        // 已拿到合法 JSON 但不是仓库索引（例如单条规则 JSON），直接中止镜像尝试
        if (body.startsWith('{') || body.startsWith('[')) {
          break;
        }
      } catch (e) {
        debugPrint('[RuleRepoAutoRegistrar] 探测仓库索引失败 ($candidate): $e');
      }
    }

    if (isKnownIndexUrl) {
      return (
        repo: DetectedRuleRepo(
          url: cleanUrl,
          name: deriveRepoNameFromUrl(cleanUrl),
          ruleCount: 0,
        ),
        fetchedText: lastBody,
      );
    }
    return (repo: null, fetchedText: lastBody);
  }

  /// 自动添加或激活规则仓库源（去重防重复写入，并同步 MarketService 订阅地址）
  static Future<({RuleSource source, bool created})> registerOrActivate({
    required String url,
    String? name,
    String? description,
  }) async {
    final cleanUrl = url.trim();
    final existingList = await AppDatabase.instance.getRuleSources();
    final targetKey = _canonicalKey(cleanUrl);

    for (final existing in existingList) {
      if (existing.url.trim() == cleanUrl || _canonicalKey(existing.url) == targetKey) {
        await AppDatabase.instance.setActiveRuleSource(existing.id);
        await MarketService.instance.setSubscriptionUrl(existing.url);
        return (
          source: RuleSource(
            id: existing.id,
            name: existing.name,
            url: existing.url,
            description: existing.description,
            isActive: true,
            createdAt: existing.createdAt,
          ),
          created: false,
        );
      }
    }

    final resolvedName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : deriveRepoNameFromUrl(cleanUrl);
    final source = RuleSource(
      id: 'src_${DateTime.now().millisecondsSinceEpoch}',
      name: resolvedName,
      url: cleanUrl,
      description: description,
      isActive: true,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await AppDatabase.instance.addRuleSource(source);
    await MarketService.instance.setSubscriptionUrl(cleanUrl);
    return (source: source, created: true);
  }

  static String _canonicalKey(String rawUrl) {
    final clean = rawUrl.trim();
    final jsd = RegExp(r'^https?://[^/]+/gh/([^/@]+)/([^/@]+)@([^/]+)/(.+)$').firstMatch(clean);
    if (jsd != null) return 'gh:${jsd.group(1)}/${jsd.group(2)}@${jsd.group(3)}/${jsd.group(4)}';
    final raw = RegExp(r'^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$').firstMatch(clean);
    if (raw != null) return 'gh:${raw.group(1)}/${raw.group(2)}@${raw.group(3)}/${raw.group(4)}';
    return clean;
  }
}
