import 'package:flutter/material.dart';
import '../../../core/market/market_replaced_rule_cleanup.dart';
import '../../../core/market/market_service.dart';
import '../../../domain/models/rule.dart';
import '../market_update_banner.dart';
import 'rule_sources_subpage.dart';

/// 系统设置内的「规则仓库」入口卡片（展示当前激活仓库状态）
class RuleRepoSettingsTile extends StatefulWidget {
  final Widget Function({
    required BuildContext context,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required String badgeText,
    required Color badgeColor,
    Widget? targetPage,
  }) tileBuilder;

  const RuleRepoSettingsTile({super.key, required this.tileBuilder});

  @override
  State<RuleRepoSettingsTile> createState() => _RuleRepoSettingsTileState();
}

class _RuleRepoSettingsTileState extends State<RuleRepoSettingsTile> {
  String? _activeUrl;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final url = await MarketService.instance.getSubscriptionUrl();
    if (mounted) setState(() => _activeUrl = url?.trim());
  }

  @override
  Widget build(BuildContext context) {
    final hasRepo = _activeUrl != null && _activeUrl!.isNotEmpty;
    return widget.tileBuilder(
      context: context,
      icon: Icons.cloud_download_outlined,
      iconColor: Colors.teal,
      title: '规则仓库',
      subtitle: hasRepo ? '当前仓库：$_activeUrl' : '未配置订阅仓库 · 点击添加并管理更新策略',
      badgeText: hasRepo ? '已配置' : '未配置',
      badgeColor: hasRepo ? Colors.teal : Colors.grey,
      targetPage: const RuleRepoSettingsPage(),
    );
  }
}

/// 系统设置 → 规则仓库配置页（订阅源 + 旧规则清理策略 + 全局检查更新）
class RuleRepoSettingsPage extends StatefulWidget {
  const RuleRepoSettingsPage({super.key});

  @override
  State<RuleRepoSettingsPage> createState() => _RuleRepoSettingsPageState();
}

class _RuleRepoSettingsPageState extends State<RuleRepoSettingsPage> {
  ReplacedRuleCleanupPolicy _policy = ReplacedRuleCleanupPolicy.prompt;
  bool _checking = false;
  bool _updating = false;
  int _done = 0;
  int _total = 0;
  List<MarketRuleItem> _updatable = const [];
  String? _checkHint;

  @override
  void initState() {
    super.initState();
    _loadPolicy();
  }

  Future<void> _loadPolicy() async {
    final p = await MarketReplacedRuleCleanup.loadPolicy();
    if (mounted) setState(() => _policy = p);
  }

  Future<void> _checkAllUpdates() async {
    if (_checking || _updating) return;
    setState(() {
      _checking = true;
      _checkHint = null;
    });
    try {
      final url = await MarketService.instance.getSubscriptionUrl();
      if (url == null || url.trim().isEmpty) {
        if (mounted) setState(() => _checkHint = '请先在下方添加并启用规则仓库');
        return;
      }
      final rules = await MarketService.instance.fetchMarketRules(
        subscriptionUrl: url,
        forceRefresh: true,
      );
      final Map<String, HikerRule> installed =
          await MarketService.instance.getInstalledRuleMap();
      final interfaces =
          await MarketService.instance.getInstalledInterfaceVersions();
      final hashes = await MarketService.instance.getInstalledHashes();
      final list = rules
          .where((item) => MarketService.isRuleUpdateAvailable(
                item,
                installedMap: installed,
                installedInterfaces: interfaces,
                installedHashes: hashes,
              ))
          .toList();
      if (mounted) {
        setState(() {
          _updatable = list;
          _checkHint = list.isEmpty ? '所有已安装规则与能力底座均为最新' : null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _checkHint = '检查更新失败：$e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _runBatchUpdate() async {
    if (_updatable.isEmpty || _updating) return;
    setState(() {
      _updating = true;
      _done = 0;
      _total = _updatable.length;
    });
    await MarketUpdateBanner.runBatchUpdate(
      context,
      _updatable,
      onProgress: (done, _) {
        if (mounted) setState(() => _done = done);
      },
      onComplete: () async {
        if (mounted) {
          setState(() {
            _updating = false;
            _updatable = const [];
            _checkHint = '已完成全部更新';
          });
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('规则仓库')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<ReplacedRuleCleanupPolicy>(
                  value: _policy,
                  decoration: const InputDecoration(
                    labelText: '替换旧规则清理策略',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final p in ReplacedRuleCleanupPolicy.values)
                      DropdownMenuItem(
                        value: p,
                        child: Text(
                          p == ReplacedRuleCleanupPolicy.prompt
                              ? '${p.label}（默认）'
                              : p.label,
                        ),
                      ),
                  ],
                  onChanged: (next) async {
                    if (next == null) return;
                    await MarketReplacedRuleCleanup.savePolicy(next);
                    if (mounted) setState(() => _policy = next);
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _checkHint ?? '可统一检查「我的程序」与「能力底座」的远端更新',
                        style: TextStyle(fontSize: 12, color: theme.hintColor),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      icon: _checking
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded, size: 16),
                      label: Text(_checking ? '检查中' : '检查更新'),
                      onPressed: (_checking || _updating) ? null : _checkAllUpdates,
                    ),
                  ],
                ),
              ],
            ),
          ),
          MarketUpdateBanner(
            updatableCount: _updatable.length,
            isBatchUpdating: _updating,
            doneCount: _done,
            totalCount: _total,
            onBatchUpdate: _runBatchUpdate,
          ),
          const Divider(height: 1),
          const Expanded(child: RuleSourcesSubpage(embedded: true)),
        ],
      ),
    );
  }
}
