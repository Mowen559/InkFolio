import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/models/rule_source.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import 'market_index_cache.dart';
import 'market_service.dart';

/// 服务端下发的用户级统一仓库绑定响应
class UserRuleRepoBinding {
  final bool bound;
  final String repoUrl;
  final String repoName;
  final bool onboardingCompleted;

  const UserRuleRepoBinding({
    required this.bound,
    required this.repoUrl,
    required this.repoName,
    required this.onboardingCompleted,
  });

  factory UserRuleRepoBinding.fromJson(Map<String, dynamic> json) => UserRuleRepoBinding(
        bound: json['bound'] == true,
        repoUrl: json['repoUrl']?.toString().trim() ?? '',
        repoName: json['repoName']?.toString().trim().isNotEmpty == true
            ? json['repoName'].toString().trim()
            : '墨海官方规则库',
        onboardingCompleted: json['onboardingCompleted'] == true,
      );
}

/// 登录后自动绑定服务端统一规则仓库 + 触发应用市场式推荐服务安装引导
class UserRuleRepoBootstrapService {
  UserRuleRepoBootstrapService._();
  static final UserRuleRepoBootstrapService instance = UserRuleRepoBootstrapService._();

  static const String _localOnboardingPrefix = 'rule_onboarding_done_';
  static const String _boundUrlKey = 'bound_rule_repo_url';

  @visibleForTesting
  Future<UserRuleRepoBinding?> Function()? fetchBindingOverride;
  @visibleForTesting
  Future<void> Function()? markOnboardingRemoteOverride;

  bool _running = false;

  String _onboardingKeyFor(String? userId) => '$_localOnboardingPrefix${(userId ?? 'default').trim()}';

  Future<bool> isOnboardingCompletedLocally(String? userId) async {
    try {
      return (await AppDatabase.instance.getVar(_onboardingKeyFor(userId))) == '1';
    } catch (_) {
      return false;
    }
  }

  Future<void> markOnboardingCompleted(String? userId) async {
    try {
      await AppDatabase.instance.putVar(_onboardingKeyFor(userId), '1');
    } catch (_) {}
    if (markOnboardingRemoteOverride != null) {
      await markOnboardingRemoteOverride!();
      return;
    }
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn || (auth.token?.isEmpty ?? true)) return;
    try {
      await auth.executeAuthorizedRequest('POST', '/api/v1/user/rule-repository/onboarding-complete');
    } catch (e) {
      debugPrint('[RepoBootstrap] 同步完成引导状态失败（保留本地完成标记）: $e');
    }
  }

  Future<UserRuleRepoBinding?> fetchUserBinding() async {
    if (fetchBindingOverride != null) return fetchBindingOverride!();
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn || (auth.token?.isEmpty ?? true)) return null;
    try {
      final res = await auth.executeAuthorizedRequest('GET', '/api/v1/user/rule-repository');
      final body = res?.data;
      if (body is Map) {
        final rawData = body['data'] is Map ? Map<String, dynamic>.from(body['data'] as Map) : Map<String, dynamic>.from(body);
        final binding = UserRuleRepoBinding.fromJson(rawData);
        if (binding.repoUrl.isNotEmpty) return binding;
      }
    } catch (e) {
      debugPrint('[RepoBootstrap] 拉取用户绑定仓库失败: $e');
    }
    return null;
  }

  /// 将服务端统一下发仓库绑定写入本地 `hk_rule_sources` 并激活（保留用户其余自建仓库源）
  Future<String?> bindUnifiedSourceLocally(UserRuleRepoBinding binding) async {
    final targetUrl = binding.repoUrl.trim();
    if (targetUrl.isEmpty) return null;
    try {
      final existingSources = await AppDatabase.instance.getRuleSources();
      RuleSource? matched;
      for (final s in existingSources) {
        if (s.url.trim() == targetUrl) {
          matched = s;
          break;
        }
      }
      if (matched == null) {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final src = RuleSource(
          id: 'bound_$nowMs',
          name: binding.repoName,
          url: targetUrl,
          isActive: true,
          createdAt: nowMs,
        );
        await AppDatabase.instance.addRuleSource(src);
        await AppDatabase.instance.setActiveRuleSource(src.id);
      } else if (!matched.isActive && existingSources.every((s) => !s.isActive)) {
        await AppDatabase.instance.setActiveRuleSource(matched.id);
      }
      await AppDatabase.instance.putVar(_boundUrlKey, targetUrl);
      await MarketService.instance.setSubscriptionUrl(targetUrl);
      return targetUrl;
    } catch (e) {
      debugPrint('[RepoBootstrap] 写入本地仓库源失败: $e');
      return null;
    }
  }

  /// 执行登录后统一仓库绑定，并在未引导过时返回待展示的推荐安装清单
  Future<({String? repoUrl, List<MarketRuleItem> candidates})> prepareOnboardingIfNeeded() async {
    if (_running) return (repoUrl: null, candidates: const <MarketRuleItem>[]);
    _running = true;
    try {
      final userId = CloudAuthService.instance.userId;
      final binding = await fetchUserBinding();
      if (binding != null && binding.onboardingCompleted) {
        await AppDatabase.instance.putVar(_onboardingKeyFor(userId), '1');
      }
      String? targetUrl;
      if (binding != null) {
        targetUrl = await bindUnifiedSourceLocally(binding);
      } else {
        targetUrl = await MarketService.instance.getSubscriptionUrl();
      }
      if (await isOnboardingCompletedLocally(userId)) {
        return (repoUrl: targetUrl, candidates: const <MarketRuleItem>[]);
      }
      if (targetUrl == null || targetUrl.isEmpty) {
        return (repoUrl: null, candidates: const <MarketRuleItem>[]);
      }
      final rules = await MarketService.instance.fetchMarketRules(subscriptionUrl: targetUrl, forceRefresh: true);
      int tierRank(MarketRuleItem item) =>
          item.isCoreRecommended ? 0 : (item.isOptionalRecommended ? 1 : 2);
      final candidates = List<MarketRuleItem>.from(rules)
        ..sort((a, b) {
          final tr = tierRank(a).compareTo(tierRank(b));
          return tr != 0 ? tr : a.sortOrder.compareTo(b.sortOrder);
        });
      if (candidates.isEmpty) {
        return (repoUrl: targetUrl, candidates: const <MarketRuleItem>[]);
      }
      return (repoUrl: targetUrl, candidates: candidates);
    } finally {
      _running = false;
    }
  }

  static List<MarketRuleItem> filterInstallable(
    List<MarketRuleItem> candidates,
    Map<String, dynamic> installedMap,
  ) {
    return candidates.where((c) => !installedMap.containsKey(c.title)).toList();
  }

  static Future<void> clearCloudBoundRepoBindings() async {
    if (!AppDatabase.instance.isDatabaseOpen) return;
    try {
      final boundUrl = (await AppDatabase.instance.getVar(_boundUrlKey))?.trim() ?? '';
      final sources = await AppDatabase.instance.getRuleSources();
      final hasBoundSource = sources.any((s) =>
          s.id.startsWith('bound_') ||
          (boundUrl.isNotEmpty && s.url.trim() == boundUrl && s.name == '墨海官方规则库'));
      if (boundUrl.isEmpty && !hasBoundSource) return;

      for (final s in sources) {
        if (s.id.startsWith('bound_') ||
            (boundUrl.isNotEmpty && s.url.trim() == boundUrl && s.name == '墨海官方规则库')) {
          await AppDatabase.instance.deleteRuleSource(s.id);
        }
      }
      if (boundUrl.isNotEmpty) {
        await AppDatabase.instance.clearVar(_boundUrlKey);
        await MarketIndexCache.removeSnapshot(boundUrl);
      }
      final customSub = (await AppDatabase.instance.getVar('market_custom_subscription_url'))?.trim() ?? '';
      final remaining = await AppDatabase.instance.getRuleSources();
      if (customSub.isNotEmpty && (remaining.isEmpty || (boundUrl.isNotEmpty && customSub == boundUrl))) {
        await MarketService.instance.setSubscriptionUrl(null);
      } else {
        MarketService.instance.invalidateCache();
      }
    } catch (e) {
      debugPrint('[RepoBootstrap] 清理云端绑定仓库失败: $e');
    }
  }

  static String encodeBindingForTest(UserRuleRepoBinding b) => jsonEncode({
        'bound': b.bound,
        'repoUrl': b.repoUrl,
        'repoName': b.repoName,
        'onboardingCompleted': b.onboardingCompleted,
      });
}
