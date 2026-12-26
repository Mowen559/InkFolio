import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../core/device/device_profile.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/rules/secret_space_service.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../core/market/rule_share_service.dart';
import '../../domain/models/rule.dart';
import 'market_page.dart';
import 'rules/editor/deep_app_studio_guide_dialog.dart';
import 'rules/hiker_file_import_helper.dart';
import 'rules/hiker_rule_editor_page.dart';
import 'rules/local_script_discovery_sheet.dart';
import 'rules/rule_batch_views.dart';
import 'rules/rule_group_dialogs.dart';
import 'rules/rule_import_dialog.dart';
import 'rules/rule_manager_card.dart';
import 'rules/rule_manager_more_sheet.dart';
import 'rules/rule_single_share_sheet.dart';
import 'sync/cloud_share_drive_page.dart';

/// 小程序规则管理与海阔口令导入导出 (支持标准分组、自定义分组管理与批量管理)
class RulesManagerPage extends StatefulWidget {
  final ValueChanged<HikerRule>? onRuleSelected;
  final List<HikerRule>? initialRules;
  final bool embedded;
  final bool reloadAfterSeed;
  final VoidCallback? onRulesMutated;

  const RulesManagerPage({
    super.key,
    this.onRuleSelected,
    this.initialRules,
    this.embedded = false,
    this.reloadAfterSeed = false,
    this.onRulesMutated,
  });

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
    SecretSpaceService.instance.addListener(_onRulesChanged);
    CapabilityBaseRegistry.instance.addListener(_onRulesChanged);
  }

  @override
  void dispose() {
    RuleImportService.changeNotifier.removeListener(_onRulesChanged);
    SecretSpaceService.instance.removeListener(_onRulesChanged);
    CapabilityBaseRegistry.instance.removeListener(_onRulesChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onRulesChanged() {
    if (mounted) _loadRules(silent: true);
  }

  void _seedFromInitialRules() {
    final mainRules = SecretSpaceService.instance.filterVisibleRules(
      widget.initialRules!
          .where((r) =>
              r.type != 'rule_interface' &&
              r.type != 'sub_rule' &&
              !CapabilityBaseRegistry.instance.isHiddenCapabilityRule(r))
          .toList(),
    );
    final groups = mainRules.map((r) => (r.group ?? '').trim().isEmpty ? '默认' : r.group!.trim()).toSet().toList();
    _rules = mainRules;
    _activeRuleId = mainRules.isNotEmpty ? mainRules.first.id : null;
    _availableGroups = groups;
    _isLoading = false;
  }

  Future<void> _loadRules({bool silent = false}) async {
    if (widget.initialRules != null && !widget.embedded && !widget.reloadAfterSeed) {
      if (!mounted) return;
      setState(_seedFromInitialRules);
      return;
    }
    if (widget.initialRules != null && _rules.isEmpty) {
      _seedFromInitialRules();
    } else if (mounted && !silent && _rules.isEmpty) {
      setState(() => _isLoading = true);
    }
    try {
      final rules = await AppDatabase.instance.getAllRuleMetadata();
      final loadWarn = AppDatabase.lastRuleLoadWarning;
      final mainRules = SecretSpaceService.instance.filterVisibleRules(
        rules
            .where((r) =>
                r.type != 'rule_interface' &&
                r.type != 'sub_rule' &&
                !CapabilityBaseRegistry.instance.isHiddenCapabilityRule(r))
            .toList(),
      );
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
      widget.onRulesMutated?.call();
      if (!silent && loadWarn != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('⚠️ $loadWarn')));
      }
    } catch (e) {
      debugPrint('[RulesManagerPage] 加载规则失败: $e');
      if (mounted && !silent && widget.initialRules == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red.shade700, content: Text('⚠️ 加载小程序列表失败: $e')),
        );
      }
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
      final fullRule = await _hydrateFullRule(rule);
      final result = await RuleShareService.instance.generateShortCommand(fullRule);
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

  Future<HikerRule> _hydrateFullRule(HikerRule meta) async {
    if (widget.initialRules != null || (meta.sourceJson?.trim().isNotEmpty == true)) return meta;
    try { return (await AppDatabase.instance.getRuleById(meta.id)) ?? meta; } catch (_) { return meta; }
  }

  Future<void> _openRuleEditor([HikerRule? rule]) async {
    final fullRule = rule != null ? await _hydrateFullRule(rule) : null;
    if (!mounted) return;
    if (fullRule != null && fullRule.isDeepApp) {
      DeepAppStudioGuideDialog.show(
        context,
        rule: fullRule,
        onOpenShareSheet: () => RuleSingleShareSheet.show(
          context: context,
          rule: fullRule,
          onCopyCloudShortCommand: () => _copyRuleShortCommand(fullRule),
        ),
      );
      return;
    }
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => HikerRuleEditorPage(
              initialRule: fullRule,
              availableGroups: _availableGroups,
            ),
          ),
        )
        .then((_) => _loadRules(silent: true));
  }

  Future<void> _selectAndApplyRule(HikerRule rule) async {
    final fullRule = await _hydrateFullRule(rule);
    if (!mounted) return;
    try { await AppDatabase.instance.setActiveRuleId(fullRule.id); } catch (_) {}
    setState(() => _activeRuleId = fullRule.id);
    RuleImportService.changeNotifier.requestOpenRule(fullRule);
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: Theme.of(context).colorScheme.primary, content: Text('已成功切换为小程序「${fullRule.title}」'), duration: const Duration(seconds: 2)));
    if (widget.onRuleSelected != null) {
      widget.onRuleSelected!(fullRule);
    } else if (!widget.embedded && Navigator.of(context).canPop()) {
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

  void _openMoreToolsSheet() {
    RuleManagerMoreSheet.show(
      context: context,
      hasRules: _rules.isNotEmpty,
      onManageGroups: () => RuleGroupDialogs.showGroupManagementDialog(
        context: context,
        availableGroupsProvider: () => _availableGroups,
        countRulesInGroup: _countRulesInGroup,
        onReloadRules: _loadRules,
        onGroupCreated: (g) {
          if (mounted) setState(() => _selectedGroup = g);
        },
      ),
      onOpenCloudDrive: () {
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const CloudShareDrivePage()))
            .then((_) => _loadRules(silent: true));
      },
      onImportPackageFile: () => HikerFileImportHelper.pickAndImportFile(
        context: context,
        onImported: () => _loadRules(silent: true),
        onOpenRule: _selectAndApplyRule,
      ),
      onScanLocalScripts: () => LocalScriptDiscoverySheet.pickAndDiscover(
        context: context,
        onImported: () => _loadRules(silent: true),
      ),
    );
  }

  Widget _buildRuleCard(HikerRule rule) {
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
      onCopyShortCommand: () async {
        final full = await _hydrateFullRule(rule);
        if (!mounted) return;
        await RuleSingleShareSheet.show(
          context: context,
          rule: full,
          onCopyCloudShortCommand: () => _copyRuleShortCommand(full),
        );
      },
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
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredRules;
    final allFilteredSelected = filtered.isNotEmpty && _selectedRuleIds.containsAll(filtered.map((r) => r.id));
    void showImport() => RuleImportDialog.showImportDialog(context: context, onReloadRules: () => _loadRules(silent: true), onOpenRule: _selectAndApplyRule);
    final bodyContent = _isLoading
        ? const Center(child: CircularProgressIndicator())
        : _rules.isEmpty
            ? RuleEmptyStateView(onOpenRuleRepo: _openRuleRepo, onCreateRule: () => _openRuleEditor(), onShowImportDialog: showImport)
            : Column(children: [
                RuleSearchBar(
                  controller: _searchController,
                  query: _searchQuery,
                  onChanged: (v) => setState(() => _searchQuery = v),
                  onClear: () { _searchController.clear(); setState(() => _searchQuery = ''); },
                  totalCount: _rules.length,
                  availableGroups: _availableGroups,
                  selectedGroup: _selectedGroup,
                  countRulesInGroup: _countRulesInGroup,
                  onSelectGroup: (g) => setState(() => _selectedGroup = g),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? RuleEmptyGroupView(selectedGroup: _selectedGroup, searchQuery: _searchQuery, onShowAll: () => setState(() => _selectedGroup = '全部'), onClearSearch: () { _searchController.clear(); setState(() => _searchQuery = ''); })
                      : LayoutBuilder(builder: (_, constraints) {
                          final useTwoColumns = constraints.maxWidth >= DeepBreakpoints.mediumMax;
                          return Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1080),
                              child: useTwoColumns
                                  ? GridView.builder(padding: const EdgeInsets.fromLTRB(16, 8, 16, 20), gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 12, crossAxisSpacing: 12, mainAxisExtent: 82), itemCount: filtered.length, itemBuilder: (_, index) => _buildRuleCard(filtered[index]))
                                  : ListView.separated(itemCount: filtered.length, padding: const EdgeInsets.fromLTRB(10, 6, 10, 16), separatorBuilder: (_, __) => const SizedBox(height: 8), itemBuilder: (_, index) => _buildRuleCard(filtered[index])),
                            ),
                          );
                        }),
                ),
              ]);

    if (widget.embedded) {
      return Column(children: [
        RuleManagerEmbeddedHeader(
          isBatchMode: _isBatchMode,
          selectedCount: _selectedRuleIds.length,
          allFilteredSelected: allFilteredSelected,
          onExitBatch: _exitBatchMode,
          onToggleSelectAll: _toggleSelectAll,
          onDeleteSelected: _selectedRuleIds.isEmpty ? null : _deleteSelectedRules,
          onShowImportDialog: showImport,
          onEnterBatchMode: () => setState(() { _isBatchMode = true; _selectedRuleIds.clear(); }),
        ),
        Expanded(child: bodyContent),
        if (_isBatchMode) RuleBatchBottomBar(selectedCount: _selectedRuleIds.length, onCancel: _exitBatchMode, onDeleteSelected: _deleteSelectedRules),
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: _isBatchMode ? IconButton(icon: const Icon(Icons.close_rounded), tooltip: '退出批量管理', onPressed: _exitBatchMode) : null,
        title: _isBatchMode ? Text('已选择 ${_selectedRuleIds.length} 项', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)) : const Text('管理', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: _isBatchMode
            ? [
                TextButton.icon(onPressed: _toggleSelectAll, icon: Icon(allFilteredSelected ? Icons.deselect_rounded : Icons.select_all_rounded, size: 18), label: Text(allFilteredSelected ? '取消全选' : '全选')),
                IconButton(icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent), tooltip: '批量删除已选项', onPressed: _selectedRuleIds.isEmpty ? null : _deleteSelectedRules),
              ]
            : [
                IconButton(
                  icon: const Icon(Icons.checklist_rounded, size: 22),
                  tooltip: '批量管理',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  onPressed: _rules.isEmpty ? null : () => setState(() { _isBatchMode = true; _selectedRuleIds.clear(); }),
                ),
                FeatureGuideAnchor(
                  anchorId: FeatureGuideAnchors.rulesAddMenu,
                  child: PopupMenuButton<String>(
                  tooltip: '新建与导入',
                  icon: const Icon(Icons.add_rounded, size: 24),
                  onSelected: (action) {
                    if (action == 'import_cmd') {
                      showImport();
                    } else if (action == 'import_pkg') {
                      HikerFileImportHelper.pickAndImportFile(context: context, onImported: () => _loadRules(silent: true), onOpenRule: _selectAndApplyRule);
                    } else if (action == 'scan_local_scripts') {
                      LocalScriptDiscoverySheet.pickAndDiscover(
                        context: context,
                        onImported: () => _loadRules(silent: true),
                      );
                    } else if (action == 'create_group') {
                      RuleGroupDialogs.showCreateGroupDialog(context: context, availableGroups: _availableGroups, onReloadRules: _loadRules, onGroupCreated: (g) { if (mounted) setState(() => _selectedGroup = g); });
                    } else if (action == 'create_rule') {
                      _openRuleEditor();
                    }
                  },
                  itemBuilder: (ctx) {
                    final isTv = DeviceProfile.isTv(ctx);
                    return [
                      const PopupMenuItem(value: 'import_cmd', child: Row(children: [Icon(Icons.add_link_rounded, size: 18), SizedBox(width: 10), Text('导入规则口令')])),
                      if (!isTv)
                        const PopupMenuItem(value: 'import_pkg', child: Row(children: [Icon(Icons.folder_zip_outlined, size: 18), SizedBox(width: 10), Text('导入文件/备份包')])),
                      if (!isTv)
                        const PopupMenuItem(value: 'scan_local_scripts', child: Row(children: [Icon(Icons.account_tree_outlined, size: 18), SizedBox(width: 10), Text('扫描本地脚本目录')])),
                      const PopupMenuDivider(height: 8),
                      const PopupMenuItem(value: 'create_group', child: Row(children: [Icon(Icons.create_new_folder_outlined, size: 18), SizedBox(width: 10), Text('新建分组')])),
                      if (!isTv)
                        const PopupMenuItem(value: 'create_rule', child: Row(children: [Icon(Icons.edit_note_rounded, size: 18), SizedBox(width: 10), Text('新建规则')])),
                    ];
                  },
                ),
                ),
                IconButton(icon: const Icon(Icons.more_horiz_rounded, size: 22), tooltip: '更多管理与工具', onPressed: _openMoreToolsSheet),
                const SizedBox(width: 4),
              ],
      ),
      body: bodyContent,
      bottomNavigationBar: _isBatchMode ? RuleBatchBottomBar(selectedCount: _selectedRuleIds.length, onCancel: _exitBatchMode, onDeleteSelected: _deleteSelectedRules) : null,
    );
  }
}
