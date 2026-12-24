import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../engine/isolate/isolate_warm_pool.dart';
import '../kernel/contribution_registry.dart';
import '../toolkits/capability_base_registry.dart';
import 'market_index_cache.dart';
import 'market_rule_item.dart';
import 'rule_import_service.dart';

/// 规则仓库更新时对被 `replaces` 收敛/替代旧规则的处理策略（默认 `prompt`）
enum ReplacedRuleCleanupPolicy {
  prompt('prompt', '询问我'),
  auto('auto', '自动清理'),
  keep('keep', '保留旧规则');

  final String key;
  final String label;
  const ReplacedRuleCleanupPolicy(this.key, this.label);

  static ReplacedRuleCleanupPolicy fromKey(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final p in values) {
      if (p.key == clean) return p;
    }
    return ReplacedRuleCleanupPolicy.prompt;
  }
}

class ReplacedRuleCandidate {
  final HikerRule rule;
  final String appId;
  final String replacedKey;

  const ReplacedRuleCandidate({
    required this.rule,
    required this.appId,
    required this.replacedKey,
  });
}

/// 纯 DSL `replaces` 声明驱动的旧规则安全清理协调器。
///
/// 安全铁律：
/// 1. 仅在新规则已成功落库后调用；
/// 2. 只删除旧规则定义（`hk_rules` / `sys_deep_dsl_apps_v1` / 哈希与注册表元数据）；
/// 3. **绝不**删除用户网盘凭据、收藏、历史记录及 `dsl_toolkit_resources_v1` 订阅源数据；
/// 4. 若被删除规则恰为当前激活规则，自动迁移 `activeRuleId` 至新规则。
class MarketReplacedRuleCleanup {
  MarketReplacedRuleCleanup._();

  static const String policyStorageKey = 'market_replaced_rule_cleanup_policy_v1';
  static const String _dslAppsStorageKey = 'sys_deep_dsl_apps_v1';

  static Future<ReplacedRuleCleanupPolicy> loadPolicy() async {
    try {
      final raw = await AppDatabase.instance.getVar(policyStorageKey);
      return ReplacedRuleCleanupPolicy.fromKey(raw);
    } catch (_) {
      return ReplacedRuleCleanupPolicy.prompt;
    }
  }

  static Future<void> savePolicy(ReplacedRuleCleanupPolicy policy) async {
    await AppDatabase.instance.putVar(policyStorageKey, policy.key);
  }

  /// 从市场索引条目或已下载规则 `sourceJson` 动态提取 `replaces` 旧 ID 列表
  static List<String> extractReplacedIds({
    MarketRuleItem? item,
    HikerRule? rule,
  }) {
    final ids = <String>{};
    if (item != null) {
      for (final id in item.replaces) {
        final clean = id.trim();
        if (clean.isNotEmpty) ids.add(clean);
      }
    }
    final raw = (rule?.sourceJson ?? '').trim();
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final rep = decoded['replaces'];
          if (rep is List) {
            for (final e in rep) {
              final clean = '$e'.trim();
              if (clean.isNotEmpty) ids.add(clean);
            }
          } else if (rep is Map) {
            for (final k in rep.keys) {
              final clean = '$k'.trim();
              if (clean.isNotEmpty) ids.add(clean);
            }
          }
        }
      } catch (_) {}
    }
    return ids.toList();
  }

  static String _extractAppId(HikerRule rule) {
    final raw = (rule.sourceJson ?? '').trim();
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['app'] is Map) {
          final id = '${(decoded['app'] as Map)['id'] ?? ''}'.trim();
          if (id.isNotEmpty) return id;
        }
      } catch (_) {}
    }
    final u = rule.url.trim();
    if (u.startsWith('deepapp://')) {
      return u.substring('deepapp://'.length).split('?').first.trim();
    }
    return rule.id.trim();
  }

  /// 匹配本地已安装、可被 [replacedIds] 替代的旧规则
  static Future<List<ReplacedRuleCandidate>> findInstalledReplacedRules(
    List<String> replacedIds, {
    required String excludeRuleId,
    String excludeAppId = '',
  }) async {
    final cleanTargets = replacedIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    if (cleanTargets.isEmpty) return const [];

    final rules = await AppDatabase.instance.getAllRules();
    final found = <ReplacedRuleCandidate>[];
    final seenRuleIds = <String>{};

    for (final rule in rules) {
      if (rule.id == excludeRuleId) continue;
      final appId = _extractAppId(rule);
      if (excludeAppId.isNotEmpty && appId == excludeAppId) continue;

      String? matchedKey;
      for (final target in cleanTargets) {
        if (rule.id == target ||
            rule.id == 'deepapp_$target' ||
            rule.id == 'tool:$target' ||
            rule.id.endsWith(':$target') ||
            rule.url.trim() == 'deepapp://$target' ||
            appId == target) {
          matchedKey = target;
          break;
        }
      }
      if (matchedKey != null && seenRuleIds.add(rule.id)) {
        found.add(ReplacedRuleCandidate(rule: rule, appId: appId, replacedKey: matchedKey));
      }
    }
    return found;
  }

  /// 安全删除旧规则定义（绝不触碰用户凭据、收藏、历史与已导入订阅源）
  static Future<int> cleanupReplacedRules(
    List<ReplacedRuleCandidate> candidates, {
    required String replacementRuleId,
  }) async {
    if (candidates.isEmpty) return 0;

    final activeRuleId = await AppDatabase.instance.getActiveRuleId();
    final removedRuleIds = candidates.map((c) => c.rule.id).toSet();
    final removedAppIds = candidates
        .expand((c) => [c.appId, c.replacedKey])
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();

    // 若当前激活规则被替代，先平滑迁移至新规则
    if (activeRuleId != null && removedRuleIds.contains(activeRuleId) && replacementRuleId.isNotEmpty) {
      await AppDatabase.instance.setActiveRuleId(replacementRuleId);
    }

    for (final c in candidates) {
      await AppDatabase.instance.deleteRule(c.rule.id);
      HikerIsolateWarmPool.instance.invalidateRule(c.rule.title);
      DslIsolateExecutor().evictPipelineCache(c.rule.id);
      if (c.appId.isNotEmpty) DslIsolateExecutor().evictPipelineCache(c.appId);
    }

    // 仅从 sys_deep_dsl_apps_v1 移除旧包定义，保留 dsl_toolkit_resources_v1 与账号凭据
    try {
      final raw = await AppDatabase.instance.getVar(_dslAppsStorageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final list = decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          final before = list.length;
          list.removeWhere((item) {
            final appId = item['app'] is Map ? '${(item['app'] as Map)['id'] ?? ''}'.trim() : '';
            return removedAppIds.contains(appId);
          });
          if (list.length != before) {
            await AppDatabase.instance.putVar(_dslAppsStorageKey, jsonEncode(list));
          }
        }
      }
    } catch (_) {}

    await CapabilityBaseRegistry.instance.forgetEntryKeys([
      ...removedRuleIds,
      ...removedAppIds,
    ]);
    for (final appId in removedAppIds) {
      ContributionRegistry.instance.unregisterPackage(appId);
    }
    await MarketIndexCache.removeInstalledHashes([
      ...removedRuleIds,
      ...removedAppIds,
      ...removedAppIds.map((id) => 'tool:$id'),
    ]);
    RuleImportService.changeNotifier.notifyRuleChanged();
    return candidates.length;
  }

  /// 在新规则安装/更新成功后按用户策略询问或自动清理被替代的旧规则
  static Future<int> handleAfterInstall(
    BuildContext context, {
    required String newRuleTitle,
    required String newRuleId,
    required List<String> replacedIds,
    String newAppId = '',
  }) async {
    if (replacedIds.isEmpty) return 0;
    final policy = await loadPolicy();
    if (policy == ReplacedRuleCleanupPolicy.keep) return 0;

    final candidates = await findInstalledReplacedRules(
      replacedIds,
      excludeRuleId: newRuleId,
      excludeAppId: newAppId,
    );
    if (candidates.isEmpty) return 0;

    if (policy == ReplacedRuleCleanupPolicy.auto) {
      final count = await cleanupReplacedRules(candidates, replacementRuleId: newRuleId);
      if (count > 0 && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已自动清理 $count 个被「$newRuleTitle」替代的旧规则')),
        );
      }
      return count;
    }

    if (!context.mounted) return 0;
    final result = await _showConfirmDialog(
      context,
      newRuleTitle: newRuleTitle,
      candidates: candidates,
    );
    if (result == null || !result.confirmed) return 0;
    if (result.alwaysAuto) {
      await savePolicy(ReplacedRuleCleanupPolicy.auto);
    }
    final count = await cleanupReplacedRules(candidates, replacementRuleId: newRuleId);
    if (count > 0 && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已移除 $count 个旧规则（账号凭据、收藏与订阅源已保留）')),
      );
    }
    return count;
  }

  @visibleForTesting
  static Future<({bool confirmed, bool alwaysAuto})?> showConfirmDialogForTest(
    BuildContext context, {
    required String newRuleTitle,
    required List<ReplacedRuleCandidate> candidates,
  }) =>
      _showConfirmDialog(context, newRuleTitle: newRuleTitle, candidates: candidates);

  static Future<({bool confirmed, bool alwaysAuto})?> _showConfirmDialog(
    BuildContext context, {
    required String newRuleTitle,
    required List<ReplacedRuleCandidate> candidates,
  }) {
    var alwaysAuto = false;
    return showDialog<({bool confirmed, bool alwaysAuto})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('清理已被替代的旧规则？'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('「$newRuleTitle」已安装完成，并包含以下旧规则的能力：'),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: candidates
                          .map((c) => Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Text('• ${c.rule.title} (${c.replacedKey})'),
                              ))
                          .toList(),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '仅移除旧规则本身，不会删除账号凭据、收藏、历史与已导入订阅源。',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
                CheckboxListTile(
                  value: alwaysAuto,
                  onChanged: (v) => setState(() => alwaysAuto = v ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('以后自动清理已被替代的旧规则'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop((confirmed: false, alwaysAuto: false)),
              child: const Text('保留旧规则'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop((confirmed: true, alwaysAuto: alwaysAuto)),
              child: const Text('移除旧规则'),
            ),
          ],
        ),
      ),
    );
  }
}
