import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/market/rule_share_service.dart';
import '../../domain/models/rule.dart';
import 'market_page.dart';
import 'rules/rule_group_dialogs.dart';
import 'rules/rule_import_dialog.dart';
import 'rules/rule_manager_card.dart';

/// 小程序规则管理与口令导入导出 (支持标准分组、自定义分组管理与调整)
///
/// 弹窗与原子组件已解耦至 [RuleGroupDialogs]、[RuleImportDialog] 与 [RuleManagerCard]。
class RulesManagerPage extends StatefulWidget {
  final ValueChanged<HikerRule>? onRuleSelected;
  const RulesManagerPage({super.key, this.onRuleSelected});

  @override
  State<RulesManagerPage> createState() => _RulesManagerPageState();
}

class _RulesManagerPageState extends State<RulesManagerPage> {
  List<HikerRule> _rules = [];
  String? _activeRuleId;
  bool _isLoading = true;
  String? _copyingRuleId;
  List<String> _availableGroups = [];
  String _selectedGroup = '全部';

  @override
  void initState() {
    super.initState();
    _loadRules();
    RuleImportService.changeNotifier.addListener(_onRulesChanged);
  }

  @override
  void dispose() {
    RuleImportService.changeNotifier.removeListener(_onRulesChanged);
    super.dispose();
  }

  void _onRulesChanged() {
    if (mounted) _loadRules();
  }

  Future<void> _loadRules() async {
    setState(() => _isLoading = true);
    final rules = await AppDatabase.instance.getAllRules();
    final activeId = await AppDatabase.instance.getActiveRuleId();
    final groups = await AppDatabase.instance.getAllRuleGroups();
    if (!mounted) return;
    setState(() {
      _rules = rules;
      _activeRuleId = activeId ?? (rules.isNotEmpty ? rules.first.id : null);
      _availableGroups = groups;
      if (_selectedGroup != '全部' && !groups.contains(_selectedGroup)) {
        _selectedGroup = '全部';
      }
      _isLoading = false;
    });
  }

  int _countRulesInGroup(String group) {
    if (group == '全部') return _rules.length;
    return _rules.where((r) {
      final g = (r.group ?? '').trim();
      return (g.isEmpty ? '默认' : g) == group;
    }).length;
  }

  List<HikerRule> get _filteredRules {
    if (_selectedGroup == '全部') return _rules;
    return _rules.where((r) {
      final g = (r.group ?? '').trim();
      return (g.isEmpty ? '默认' : g) == _selectedGroup;
    }).toList();
  }

  Future<void> _copyRuleShortCommand(HikerRule rule) async {
    if (_copyingRuleId == rule.id) return;
    setState(() => _copyingRuleId = rule.id);
    try {
      final result = await RuleShareService.instance.generateShortCommand(rule);
      RuleClipboardDetector.instance.markAsExported(result.command);
      await Clipboard.setData(ClipboardData(text: result.command));
      if (!mounted) return;
      final tip = result.isCloudShort
          ? '已复制标准短口令: ${rule.title}'
          : '云剪贴板暂不可用，已复制离线标准口令: ${rule.title}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tip)));
    } finally {
      if (mounted) setState(() => _copyingRuleId = null);
    }
  }

  Future<void> _selectAndApplyRule(HikerRule rule) async {
    await AppDatabase.instance.setActiveRuleId(rule.id);
    setState(() => _activeRuleId = rule.id);
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Theme.of(context).colorScheme.primary,
        content: Text('已成功切换为小程序「${rule.title}」'),
        duration: const Duration(seconds: 2),
      ),
    );
    widget.onRuleSelected?.call(rule);
  }

  Future<void> _openRuleRepo() async {
    final result = await Navigator.of(context).push<HikerRule?>(
      MaterialPageRoute(builder: (_) => const MarketPage()),
    );
    await _loadRules();
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (result != null && mounted) {
      widget.onRuleSelected?.call(result);
    }
  }

  void _openImportDialog() => RuleImportDialog.showImportDialog(
        context: context,
        onReloadRules: _loadRules,
      );

  void _openCreateGroupDialog() => RuleGroupDialogs.showCreateGroupDialog(
        context: context,
        availableGroups: _availableGroups,
        onReloadRules: _loadRules,
        onGroupCreated: (g) {
          if (mounted) setState(() => _selectedGroup = g);
        },
      );

  void _openGroupManagementDialog() => RuleGroupDialogs.showGroupManagementDialog(
        context: context,
        availableGroupsProvider: () => _availableGroups,
        countRulesInGroup: _countRulesInGroup,
        onReloadRules: _loadRules,
        onGroupCreated: (g) {
          if (mounted) setState(() => _selectedGroup = g);
        },
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('小程序与规则管理'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune_rounded),
            tooltip: '管理分组',
            onPressed: _openGroupManagementDialog,
          ),
          TextButton.icon(
            onPressed: _openRuleRepo,
            icon: const Icon(Icons.cloud_download_outlined, size: 18),
            label: const Text('规则仓库'),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: '导入规则口令',
            onPressed: _openImportDialog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _rules.isEmpty
              ? RuleEmptyStateView(
                  onOpenRuleRepo: _openRuleRepo,
                  onShowImportDialog: _openImportDialog,
                )
              : Column(
                  children: [
                    RuleGroupFilterBar(
                      totalCount: _rules.length,
                      availableGroups: _availableGroups,
                      selectedGroup: _selectedGroup,
                      countRulesInGroup: _countRulesInGroup,
                      onSelectGroup: (g) => setState(() => _selectedGroup = g),
                      onCreateGroup: _openCreateGroupDialog,
                    ),
                    const Divider(height: 1, thickness: 0.5),
                    Expanded(
                      child: _filteredRules.isEmpty
                          ? _buildEmptyGroupView(context)
                          : _buildRuleListView(),
                    ),
                  ],
                ),
    );
  }

  Widget _buildEmptyGroupView(BuildContext context) => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.folder_open_outlined, size: 56, color: Theme.of(context).hintColor.withOpacity(0.4)),
            const SizedBox(height: 12),
            Text('分组「$_selectedGroup」下暂无小程序', style: TextStyle(fontSize: 15, color: Theme.of(context).hintColor)),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => setState(() => _selectedGroup = '全部'),
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              label: const Text('查看全部小程序'),
            ),
          ],
        ),
      );

  Widget _buildRuleListView() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: ListView.separated(
            itemCount: _filteredRules.length,
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
            separatorBuilder: (ctx, idx) => const SizedBox(height: 10),
            itemBuilder: (ctx, index) {
              final rule = _filteredRules[index];
              return RuleManagerCard(
                rule: rule,
                isActive: rule.id == _activeRuleId,
                isCopying: _copyingRuleId == rule.id,
                onSelect: () => _selectAndApplyRule(rule),
                onChangeGroup: () => RuleGroupDialogs.showChangeGroupSheet(
                  context: context,
                  rule: rule,
                  availableGroups: _availableGroups,
                  onReloadRules: _loadRules,
                  onSelectGroup: (g) {
                    if (mounted) setState(() => _selectedGroup = g);
                  },
                ),
                onCopyShortCommand: () => _copyRuleShortCommand(rule),
                onDelete: () => RuleImportDialog.confirmAndDeleteRule(
                  context: context,
                  rule: rule,
                  onReloadRules: _loadRules,
                ),
              );
            },
          ),
        ),
      );
}
