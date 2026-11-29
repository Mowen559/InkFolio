import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../presentation/toolkits/widget_repo_hub_page.dart';
import '../../core/database/app_database.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/market/rule_share_service.dart';
import '../../domain/models/rule.dart';
import 'market_page.dart';
import 'rules/editor/deep_app_studio_guide_dialog.dart';
import 'rules/editor/web_editor_access_dialog.dart';
import 'rules/hiker_file_import_helper.dart';
import 'rules/hiker_rule_editor_page.dart';
import 'rules/rule_batch_views.dart';
import 'rules/rule_group_dialogs.dart';
import 'rules/rule_import_dialog.dart';
import 'rules/rule_manager_card.dart';
import 'rules/rule_single_share_sheet.dart';
import 'sync/cloud_share_drive_page.dart';

/// 小程序规则管理与海阔口令导入导出 (支持标准分组、自定义分组管理与批量管理)
class RulesManagerPage extends StatefulWidget {
  final ValueChanged<HikerRule>? onRuleSelected;
  final List<HikerRule>? initialRules;
  const RulesManagerPage({super.key, this.onRuleSelected, this.initialRules});

  @override
  State<RulesManagerPage> createState() => _RulesManagerPageState();
}

class _RulesManagerPageState extends State<RulesManagerPage> {
  final TextEditingController _searchController = TextEditingController();
  List<HikerRule> _rules = [];
  String? _activeRuleId;
  bool _isLoading = true;
  String? _copyingRuleId;
  List<String> _availableGroups = [];
  String _selectedGroup = '全部';
  String _searchQuery = '';
  bool _isBatchMode = false;
  final Set<String> _selectedRuleIds = {};

  @override
  void initState() {
    super.initState();
    _loadRules();
    RuleImportService.changeNotifier.addListener(_onRulesChanged);
  }

  @override
  void dispose() {
    RuleImportService.changeNotifier.removeListener(_onRulesChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onRulesChanged() {
    if (mounted) _loadRules(silent: true);
  }

  Future<void> _loadRules({bool silent = false}) async {
    if (widget.initialRules != null) {
      final mainRules = widget.initialRules!.where((r) => r.type != 'rule_interface' && r.type != 'sub_rule').toList();
      final groups = mainRules
          .map((r) => (r.group ?? '').trim().isEmpty ? '默认' : r.group!.trim())
          .toSet()
          .toList();
      if (!mounted) return;
      setState(() {
        _rules = mainRules;
        _activeRuleId = mainRules.isNotEmpty ? mainRules.first.id : null;
        _availableGroups = groups;
        _isLoading = false;
      });
      return;
    }
    if (mounted && !silent && _rules.isEmpty) {
      setState(() => _isLoading = true);
    }
    try {
      final rules = await AppDatabase.instance.getAllRules();
      final mainRules = rules.where((r) => r.type != 'rule_interface' && r.type != 'sub_rule').toList();
      final activeId = await AppDatabase.instance.getActiveRuleId();
      final groups = await AppDatabase.instance.getAllRuleGroups();
      if (!mounted) return;
      setState(() {
        _rules = mainRules;
        _activeRuleId = activeId ?? (mainRules.isNotEmpty ? mainRules.first.id : null);
        _availableGroups = groups;
        if (_selectedGroup != '全部' && !groups.contains(_selectedGroup)) {
          _selectedGroup = '全部';
        }
      });
    } catch (e) {
      debugPrint('[RulesManagerPage] 加载规则失败: $e');
    } finally {
      if (mounted && _isLoading) {
        setState(() => _isLoading = false);
      }
    }
  }

  int _countRulesInGroup(String group) {
    if (group == '全部') return _rules.length;
    return _rules.where((r) {
      final g = (r.group ?? '').trim();
      return (g.isEmpty ? '默认' : g) == group;
    }).length;
  }

  List<HikerRule> get _filteredRules {
    final q = _searchQuery.trim().toLowerCase();
    return _rules.where((r) {
      final g = (r.group ?? '').trim();
      final normGroup = g.isEmpty ? '默认' : g;
      if (_selectedGroup != '全部' && normGroup != _selectedGroup) return false;
      if (q.isNotEmpty) {
        final haystack = '${r.title.toLowerCase()} ${r.author.toLowerCase()} ${normGroup.toLowerCase()}';
        if (!haystack.contains(q)) return false;
      }
      return true;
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
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade700,
          content: Text(e.toString().replaceFirst('Exception: ', '')),
        ),
      );
    } finally {
      if (mounted) setState(() => _copyingRuleId = null);
    }
  }

  Future<void> _deleteSelectedRules() async {
    final deleted = await RuleImportDialog.confirmAndDeleteSelectedRules(
      context: context,
      selectedRuleIds: _selectedRuleIds,
      onReloadRules: _loadRules,
    );
    if (deleted && mounted) {
      setState(() {
        _isBatchMode = false;
        _selectedRuleIds.clear();
      });
    }
  }

  void _toggleSelectAll() {
    setState(() {
      final filteredIds = _filteredRules.map((r) => r.id).toSet();
      if (_selectedRuleIds.containsAll(filteredIds)) {
        _selectedRuleIds.removeAll(filteredIds);
      } else {
        _selectedRuleIds.addAll(filteredIds);
      }
    });
  }

  void _openRuleEditor([HikerRule? rule]) {
    if (rule != null && rule.isDeepApp) {
      DeepAppStudioGuideDialog.show(
        context,
        rule: rule,
        onOpenShareSheet: () => RuleSingleShareSheet.show(
          context: context,
          rule: rule,
          onCopyCloudShortCommand: () => _copyRuleShortCommand(rule),
        ),
      );
      return;
    }
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => HikerRuleEditorPage(
              initialRule: rule,
              availableGroups: _availableGroups,
            ),
          ),
        )
        .then((_) => _loadRules(silent: true));
  }

  Future<void> _selectAndApplyRule(HikerRule rule) async {
    await AppDatabase.instance.setActiveRuleId(rule.id);
    setState(() => _activeRuleId = rule.id);
    RuleImportService.changeNotifier.requestOpenRule(rule);
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Theme.of(context).colorScheme.primary,
        content: Text('已成功切换为小程序「${rule.title}」'),
        duration: const Duration(seconds: 2),
      ),
    );
    if (widget.onRuleSelected != null) {
      widget.onRuleSelected!(rule);
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  Future<void> _openRuleRepo() async {
    final result = await Navigator.of(context).push<HikerRule?>(
      MaterialPageRoute(builder: (_) => const MarketPage()),
    );
    await _loadRules();
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (result != null && mounted) widget.onRuleSelected?.call(result);
  }

  void _exitBatchMode() {
    setState(() {
      _isBatchMode = false;
      _selectedRuleIds.clear();
    });
  }

  void _toggleRuleSelection(String ruleId, bool? selected) {
    setState(() {
      if (selected ?? !_selectedRuleIds.contains(ruleId)) {
        _selectedRuleIds.add(ruleId);
      } else {
        _selectedRuleIds.remove(ruleId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredRules;
    final allFilteredSelected = filtered.isNotEmpty && _selectedRuleIds.containsAll(filtered.map((r) => r.id));

    return Scaffold(
      appBar: AppBar(
        leading: _isBatchMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: '退出批量管理',
                onPressed: _exitBatchMode,
              )
            : null,
        title: _isBatchMode
            ? Text('已选择 ${_selectedRuleIds.length} 项', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))
            : const Text('小程序与规则管理'),
        actions: _isBatchMode
            ? [
                TextButton.icon(
                  onPressed: _toggleSelectAll,
                  icon: Icon(allFilteredSelected ? Icons.deselect_rounded : Icons.select_all_rounded, size: 18),
                  label: Text(allFilteredSelected ? '取消全选' : '全选'),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent),
                  tooltip: '批量删除已选项',
                  onPressed: _selectedRuleIds.isEmpty ? null : _deleteSelectedRules,
                ),
              ]
            : [
                IconButton(
                  icon: const Icon(Icons.checklist_rounded),
                  tooltip: '批量管理',
                  onPressed: () => setState(() {
                    _isBatchMode = true;
                    _selectedRuleIds.clear();
                  }),
                ),
                IconButton(
                  icon: const Icon(Icons.tune_rounded),
                  tooltip: '管理分组',
                  onPressed: () => RuleGroupDialogs.showGroupManagementDialog(
                    context: context,
                    availableGroupsProvider: () => _availableGroups,
                    countRulesInGroup: _countRulesInGroup,
                    onReloadRules: _loadRules,
                    onGroupCreated: (g) {
                      if (mounted) setState(() => _selectedGroup = g);
                    },
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.cloud_done_outlined),
                  tooltip: '我的规则云空间 (dccloud://)',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const CloudShareDrivePage()),
                    ).then((_) => _loadRules(silent: true));
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.cloud_download_outlined),
                  tooltip: '规则仓库',
                  onPressed: _openRuleRepo,
                ),
                IconButton(
                  icon: const Icon(Icons.folder_zip_outlined),
                  tooltip: '导入小程序包 / 海阔备份压缩包',
                  onPressed: () => HikerFileImportHelper.pickAndImportFile(
                    context: context,
                    onImported: () => _loadRules(silent: true),
                    onOpenRule: _selectAndApplyRule,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.widgets_rounded),
                  tooltip: '组件仓库与自定义页面',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const WidgetRepoHubPage()),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.language_rounded),
                  tooltip: '网页规则编辑器 (Web IDE)',
                  onPressed: () => WebEditorAccessDialog.show(context),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_note_rounded),
                  tooltip: '新建规则',
                  onPressed: () => _openRuleEditor(),
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: '导入规则口令',
                  onPressed: () => RuleImportDialog.showImportDialog(
                    context: context,
                    onReloadRules: () => _loadRules(silent: true),
                    onOpenRule: _selectAndApplyRule,
                  ),
                ),
              ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _rules.isEmpty
              ? RuleEmptyStateView(
                  onOpenRuleRepo: _openRuleRepo,
                  onCreateRule: () => _openRuleEditor(),
                  onShowImportDialog: () => RuleImportDialog.showImportDialog(
                    context: context,
                    onReloadRules: () => _loadRules(silent: true),
                    onOpenRule: _selectAndApplyRule,
                  ),
                )
              : Column(
                  children: [
                    RuleGroupFilterBar(
                      totalCount: _rules.length,
                      availableGroups: _availableGroups,
                      selectedGroup: _selectedGroup,
                      countRulesInGroup: _countRulesInGroup,
                      onSelectGroup: (g) => setState(() => _selectedGroup = g),
                      onCreateGroup: () => RuleGroupDialogs.showCreateGroupDialog(
                        context: context,
                        availableGroups: _availableGroups,
                        onReloadRules: _loadRules,
                        onGroupCreated: (g) {
                          if (mounted) setState(() => _selectedGroup = g);
                        },
                      ),
                    ),
                    RuleSearchBar(
                      controller: _searchController,
                      query: _searchQuery,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      onClear: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    ),
                    const Divider(height: 1, thickness: 0.5),
                    Expanded(
                      child: filtered.isEmpty
                          ? RuleEmptyGroupView(
                              selectedGroup: _selectedGroup,
                              searchQuery: _searchQuery,
                              onShowAll: () => setState(() => _selectedGroup = '全部'),
                              onClearSearch: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 920),
                                child: ListView.separated(
                                  itemCount: filtered.length,
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                                  itemBuilder: (_, index) {
                                    final rule = filtered[index];
                                    return RuleManagerCard(
                                      rule: rule,
                                      isActive: rule.id == _activeRuleId,
                                      isCopying: _copyingRuleId == rule.id,
                                      isBatchMode: _isBatchMode,
                                      isSelected: _selectedRuleIds.contains(rule.id),
                                      onSelect: _isBatchMode
                                          ? () => _toggleRuleSelection(rule.id, null)
                                          : () => _selectAndApplyRule(rule),
                                      onLongPress: () {
                                        if (!_isBatchMode) {
                                          setState(() {
                                            _isBatchMode = true;
                                            _selectedRuleIds.add(rule.id);
                                          });
                                        }
                                      },
                                      onSelectionChanged: (val) => _toggleRuleSelection(rule.id, val),
                                      onChangeGroup: () => RuleGroupDialogs.showChangeGroupSheet(
                                        context: context,
                                        rule: rule,
                                        availableGroups: _availableGroups,
                                        onReloadRules: _loadRules,
                                        onSelectGroup: (g) {
                                          if (mounted) setState(() => _selectedGroup = g);
                                        },
                                      ),
                                      onCopyShortCommand: () => RuleSingleShareSheet.show(
                                        context: context,
                                        rule: rule,
                                        onCopyCloudShortCommand: () => _copyRuleShortCommand(rule),
                                      ),
                                      onEdit: () => _openRuleEditor(rule),
                                      onDelete: () => RuleImportDialog.confirmAndDeleteRule(
                                        context: context,
                                        rule: rule,
                                        onReloadRules: _loadRules,
                                        onRemovedRuleId: (id) {
                                          if (_selectedRuleIds.contains(id)) {
                                            setState(() => _selectedRuleIds.remove(id));
                                          }
                                        },
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
      bottomNavigationBar: _isBatchMode
          ? RuleBatchBottomBar(
              selectedCount: _selectedRuleIds.length,
              onCancel: _exitBatchMode,
              onDeleteSelected: _deleteSelectedRules,
            )
          : null,
    );
  }
}
