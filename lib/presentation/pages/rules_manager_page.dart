import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../../core/database/app_database.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/market/rule_share_service.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../components/tv_focusable_card.dart';
import 'market_page.dart';

/// 小程序规则管理与海阔口令导入导出 (支持硬性标准分组、原有分组保留、调整分组、新建与删除分组)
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
    super.dispose();
  }

  void _onRulesChanged() {
    if (mounted) _loadRules();
  }

  Future<void> _loadRules() async {
    setState(() => _isLoading = true);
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

  void _showImportDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.add_link_rounded, color: Theme.of(context).colorScheme.primary),
              ),
              const SizedBox(width: 12),
              const Text('导入小程序口令', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: controller,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: '粘贴海阔云口令 (云60000le...)、￥口令、base64:// 或 JSON 规则...',
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null && data!.text!.isNotEmpty) {
                        controller.text = data.text!;
                      }
                    },
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: const Text('粘贴剪贴板'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final text = controller.text.trim();
                if (text.isEmpty) return;
                Navigator.of(ctx).pop();
                await _importRuleFromText(text);
              },
              child: const Text('确认导入'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _importRuleFromText(String rawText) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            ),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                '正在解析并下载口令规则，请稍候...',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        duration: Duration(seconds: 15),
      ),
    );

    try {
      final result = await RuleImportService.instance.parseAndImport(rawText);
      messenger.hideCurrentSnackBar();
      if (!mounted) return;

      if (result.success) {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Text('✅ ${result.message}'),
          ),
        );
        _loadRules();
        RuleImportService.changeNotifier.notifyRuleChanged();
      } else {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text('⚠️ ${result.message}'),
          ),
        );
      }
    } catch (e) {
      messenger.hideCurrentSnackBar();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade700,
          content: Text('⚠️ 规则导入失败: $e'),
        ),
      );
    }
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
      if (mounted) {
        setState(() => _copyingRuleId = null);
      }
    }
  }

  Future<void> _deleteRule(HikerRule rule) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除小程序「${rule.title}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final targetId = rule.id.trim().isNotEmpty ? rule.id : rule.title;
      final deleted = await AppDatabase.instance.deleteRule(targetId);
      if (_selectedRuleIds.contains(rule.id)) {
        setState(() => _selectedRuleIds.remove(rule.id));
      }
      await _loadRules();
      RuleImportService.changeNotifier.notifyRuleChanged();
      if (mounted) {
        if (deleted > 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.teal.shade700,
              content: Text('已删除小程序「${rule.title}」'),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.red.shade700,
              content: Text('未找到对应规则记录「${rule.title}」'),
            ),
          );
        }
      }
    }
  }

  /// 批量删除选中的小程序
  Future<void> _deleteSelectedRules() async {
    if (_selectedRuleIds.isEmpty) return;

    final count = _selectedRuleIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('批量删除确认'),
        content: Text('确定要彻底删除已选中的 $count 个小程序吗？此操作无法撤销。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认删除 ($count)', style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final toDeleteIds = Set<String>.from(_selectedRuleIds);
      final deleted = await AppDatabase.instance.deleteRules(toDeleteIds);
      setState(() {
        _isBatchMode = false;
        _selectedRuleIds.clear();
      });
      await _loadRules();
      RuleImportService.changeNotifier.notifyRuleChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.teal.shade700,
            content: Text('已成功批量删除 $deleted 个小程序'),
          ),
        );
      }
    }
  }

  /// 全选 / 取消全选当前分组小程序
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

  Future<void> _selectAndApplyRule(HikerRule rule) async {
    await AppDatabase.instance.setActiveRuleId(rule.id);
    setState(() {
      _activeRuleId = rule.id;
    });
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

  /// 调整小程序分组对话框
  Future<void> _showChangeGroupDialog(HikerRule rule) async {
    final currentGroup = (rule.group ?? '').trim().isEmpty ? '默认' : rule.group!.trim();
    final allGroups = await AppDatabase.instance.getAllRuleGroups();

    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.drive_file_move_rounded, color: Theme.of(context).colorScheme.primary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '调整小程序分组',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            rule.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await _showCreateGroupDialog(initialRuleToMove: rule);
                      },
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('新建分组'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  '选择目标分组：',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).hintColor),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: allGroups.map((g) {
                    final isCurrent = g == currentGroup;
                    return ChoiceChip(
                      avatar: isCurrent ? const Icon(Icons.check, size: 16) : null,
                      label: Text(g),
                      selected: isCurrent,
                      onSelected: (selected) async {
                        if (selected && !isCurrent) {
                          Navigator.of(ctx).pop();
                          await _updateRuleGroup(rule, g);
                        }
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _updateRuleGroup(HikerRule rule, String newGroup) async {
    await AppDatabase.instance.updateRuleGroup(rule.id, newGroup);
    await _loadRules();
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已将「${rule.title}」移动到分组「$newGroup」'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// 新建小程序分组对话框
  Future<void> _showCreateGroupDialog({HikerRule? initialRuleToMove}) async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    await showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.create_new_folder_outlined, color: Theme.of(context).colorScheme.primary),
              ),
              const SizedBox(width: 12),
              const Text('新建小程序分组', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: controller,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '分组名称',
                    hintText: '如：精选、学习、备用影视等',
                  ),
                  validator: (val) {
                    final text = val?.trim() ?? '';
                    if (text.isEmpty) return '分组名称不能为空';
                    if (text == '全部') return '「全部」为系统保留名称';
                    if (AppDatabase.builtinStandardGroups.contains(text)) {
                      return '与内置标准分组重名';
                    }
                    if (_availableGroups.contains(text)) {
                      return '该分组已存在';
                    }
                    return null;
                  },
                ),
                if (initialRuleToMove != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    '新建后将自动把「${initialRuleToMove.title}」移动至该分组',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                if (formKey.currentState?.validate() != true) return;
                final groupName = controller.text.trim();
                Navigator.of(ctx).pop();

                final success = await AppDatabase.instance.addCustomRuleGroup(groupName);
                if (success) {
                  if (initialRuleToMove != null) {
                    await AppDatabase.instance.updateRuleGroup(initialRuleToMove.id, groupName);
                  }
                  await _loadRules();
                  if (mounted) {
                    setState(() {
                      _selectedGroup = groupName;
                    });
                  }
                  RuleImportService.changeNotifier.notifyRuleChanged();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        initialRuleToMove != null
                            ? '已新建分组「$groupName」并移动「${initialRuleToMove.title}」'
                            : '已新建分组「$groupName」',
                      ),
                    ),
                  );
                }
              },
              child: const Text('创建'),
            ),
          ],
        );
      },
    );
  }

  /// 管理小程序分组面板 (查看各分组计数、不可删除内置硬性标准分组、删除自定义分组)
  Future<void> _showGroupManagementDialog() async {
    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.tune_rounded, color: Theme.of(context).colorScheme.primary),
                  ),
                  const SizedBox(width: 12),
                  const Text('管理小程序分组', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary.withOpacity(0.06),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '内置硬性标准分组（影视、小说、漫画、听书、工具、默认）受保护不可删除；删除自定义分组时，其关联小程序会自动迁移至「默认」分组，绝不丢失数据。',
                          style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor, height: 1.4),
                        ),
                      ),
                      const SizedBox(height: 14),
                      ..._availableGroups.map((group) {
                        final isBuiltin = AppDatabase.builtinStandardGroups.contains(group);
                        final count = _countRulesInGroup(group);

                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.35),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isBuiltin ? Icons.lock_outline_rounded : Icons.folder_outlined,
                                size: 18,
                                color: isBuiltin ? Theme.of(context).hintColor : Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  group,
                                  style: TextStyle(
                                    fontWeight: isBuiltin ? FontWeight.bold : FontWeight.w500,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).dividerColor.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '$count 个小程序',
                                  style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (isBuiltin)
                                Tooltip(
                                  message: '内置标准分组不可删除',
                                  child: Icon(Icons.shield_outlined, size: 16, color: Theme.of(context).hintColor.withOpacity(0.5)),
                                )
                              else
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                                  tooltip: '删除此自定义分组',
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                  onPressed: () async {
                                    bool deleteWithRules = false;
                                    final confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (subCtx) => StatefulBuilder(
                                        builder: (dialogCtx, setSubState) => AlertDialog(
                                          title: const Text('删除分组确认'),
                                          content: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text('确定要删除分组「$group」吗？'),
                                              const SizedBox(height: 12),
                                              CheckboxListTile(
                                                contentPadding: EdgeInsets.zero,
                                                value: deleteWithRules,
                                                title: Text(
                                                  '同时彻底删除该分组下的所有 $count 个小程序',
                                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.redAccent),
                                                ),
                                                subtitle: Text(
                                                  deleteWithRules ? '⚠️ 选中的 $count 个小程序将被物理删除，无法恢复！' : '未勾选时，小程序将自动转移至「默认」分组保留。',
                                                  style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
                                                ),
                                                onChanged: (val) {
                                                  setSubState(() => deleteWithRules = val ?? false);
                                                },
                                              ),
                                            ],
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.of(subCtx).pop(false),
                                              child: const Text('取消'),
                                            ),
                                            FilledButton(
                                              style: FilledButton.styleFrom(backgroundColor: Colors.red),
                                              onPressed: () => Navigator.of(subCtx).pop(true),
                                              child: const Text('确认删除', style: TextStyle(color: Colors.white)),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                    if (confirm == true) {
                                      await AppDatabase.instance.deleteCustomRuleGroup(group, deleteRules: deleteWithRules);
                                      await _loadRules();
                                      RuleImportService.changeNotifier.notifyRuleChanged();
                                      setDialogState(() {});
                                      if (mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            backgroundColor: deleteWithRules ? Colors.red.shade700 : null,
                                            content: Text(
                                              deleteWithRules
                                                  ? '已删除分组「$group」并彻底清除了其下的 $count 个小程序'
                                                  : '已删除分组「$group」，关联小程序已安全移至「默认」',
                                            ),
                                          ),
                                        );
                                      }
                                    }
                                  },
                                ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          Navigator.of(ctx).pop();
                          await _showCreateGroupDialog();
                        },
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('新建自定义分组'),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('完成'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: _isBatchMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: '退出批量管理',
                onPressed: () => setState(() {
                  _isBatchMode = false;
                  _selectedRuleIds.clear();
                }),
              )
            : null,
        title: _isBatchMode
            ? Text(
                '已选择 ${_selectedRuleIds.length} 项',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              )
            : const Text('小程序与规则管理'),
        actions: _isBatchMode
            ? [
                TextButton.icon(
                  onPressed: _toggleSelectAll,
                  icon: Icon(
                    _filteredRules.isNotEmpty && _selectedRuleIds.containsAll(_filteredRules.map((r) => r.id))
                        ? Icons.deselect_rounded
                        : Icons.select_all_rounded,
                    size: 18,
                  ),
                  label: Text(
                    _filteredRules.isNotEmpty && _selectedRuleIds.containsAll(_filteredRules.map((r) => r.id))
                        ? '取消全选'
                        : '全选',
                  ),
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
                  onPressed: _showGroupManagementDialog,
                ),
                IconButton(
                  icon: const Icon(Icons.cloud_download_outlined),
                  tooltip: '规则仓库',
                  onPressed: _openRuleRepo,
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: '导入规则口令',
                  onPressed: _showImportDialog,
                ),
              ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _rules.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 80,
                          height: 80,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                          ),
                          child: Icon(Icons.layers_clear_outlined, size: 40, color: Theme.of(context).colorScheme.primary),
                        ),
                        const SizedBox(height: 16),
                        const Text('暂无小程序规则', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        Text('您可以从规则仓库一键导入，或粘贴海阔规则口令', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: _openRuleRepo,
                              icon: const Icon(Icons.cloud_download_outlined, size: 18),
                              label: const Text('规则仓库一键导入'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _showImportDialog,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('导入口令'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    // 1. 顶部分组筛选胶囊条 (支持硬性标准分组与自定义分组切换)
                    Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        children: [
                          ChoiceChip(
                            label: Text('全部 (${_rules.length})'),
                            selected: _selectedGroup == '全部',
                            onSelected: (selected) {
                              if (selected) setState(() => _selectedGroup = '全部');
                            },
                          ),
                          const SizedBox(width: 8),
                          ..._availableGroups.map((g) {
                            final count = _countRulesInGroup(g);
                            final isSelected = _selectedGroup == g;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text('$g ($count)'),
                                selected: isSelected,
                                onSelected: (selected) {
                                  if (selected) setState(() => _selectedGroup = g);
                                },
                              ),
                            );
                          }),
                          ActionChip(
                            avatar: const Icon(Icons.add_rounded, size: 16),
                            label: const Text('新建分组'),
                            onPressed: () => _showCreateGroupDialog(),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, thickness: 0.5),

                    // 2. 规则列表主体
                    Expanded(
                      child: _filteredRules.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.folder_open_outlined,
                                    size: 56,
                                    color: Theme.of(context).hintColor.withOpacity(0.4),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    '分组「$_selectedGroup」下暂无小程序',
                                    style: TextStyle(fontSize: 15, color: Theme.of(context).hintColor),
                                  ),
                                  const SizedBox(height: 16),
                                  OutlinedButton.icon(
                                    onPressed: () => setState(() => _selectedGroup = '全部'),
                                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                                    label: const Text('查看全部小程序'),
                                  ),
                                ],
                              ),
                            )
                          : Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 920),
                                child: ListView.separated(
                                  itemCount: _filteredRules.length,
                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                                  separatorBuilder: (ctx, idx) => const SizedBox(height: 10),
                                  itemBuilder: (ctx, index) {
                                    final rule = _filteredRules[index];
                                    final isActive = rule.id == _activeRuleId;
                                    final groupLabel = (rule.group != null && rule.group!.trim().isNotEmpty)
                                        ? rule.group!.trim()
                                        : '默认';

                                    final isSelected = _selectedRuleIds.contains(rule.id);

                                    return TvFocusable(
                                      onTap: _isBatchMode
                                          ? () {
                                              setState(() {
                                                if (isSelected) {
                                                  _selectedRuleIds.remove(rule.id);
                                                } else {
                                                  _selectedRuleIds.add(rule.id);
                                                }
                                              });
                                            }
                                          : () => _selectAndApplyRule(rule),
                                      onLongPress: () {
                                        if (!_isBatchMode) {
                                          setState(() {
                                            _isBatchMode = true;
                                            _selectedRuleIds.add(rule.id);
                                          });
                                        }
                                      },
                                      borderRadius: BorderRadius.circular(16),
                                      scaleMultiplier: 1.02,
                                      child: Card(
                                        margin: EdgeInsets.zero,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(16),
                                          side: BorderSide(
                                            color: (_isBatchMode && isSelected)
                                                ? Theme.of(context).colorScheme.primary
                                                : (isActive
                                                    ? Theme.of(context).colorScheme.primary
                                                    : Theme.of(context).dividerColor.withOpacity(0.08)),
                                            width: (_isBatchMode && isSelected) || isActive ? 1.5 : 0.8,
                                          ),
                                        ),
                                        color: (_isBatchMode && isSelected)
                                            ? Theme.of(context).colorScheme.primary.withOpacity(0.12)
                                            : (isActive
                                                ? Theme.of(context).colorScheme.primary.withOpacity(0.06)
                                                : null),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                          child: Row(
                                            children: [
                                              if (_isBatchMode) ...[
                                                Checkbox(
                                                  value: isSelected,
                                                  activeColor: Theme.of(context).colorScheme.primary,
                                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                                  onChanged: (val) {
                                                    setState(() {
                                                      if (val == true) {
                                                        _selectedRuleIds.add(rule.id);
                                                      } else {
                                                        _selectedRuleIds.remove(rule.id);
                                                      }
                                                    });
                                                  },
                                                ),
                                                const SizedBox(width: 4),
                                              ],
                                              Container(
                                                width: 42,
                                                height: 42,
                                                decoration: BoxDecoration(
                                                  color: isActive
                                                      ? Theme.of(context).colorScheme.primary
                                                      : Theme.of(context).colorScheme.primary.withOpacity(0.1),
                                                  borderRadius: BorderRadius.circular(12),
                                                ),
                                                child: Icon(
                                                  Icons.extension_rounded,
                                                  size: 21,
                                                  color: isActive ? Colors.white : Theme.of(context).colorScheme.primary,
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Flexible(
                                                          child: Text(
                                                            rule.title,
                                                            style: TextStyle(
                                                              fontWeight: FontWeight.bold,
                                                              fontSize: 15,
                                                              color: isActive
                                                                  ? Theme.of(context).colorScheme.primary
                                                                  : null,
                                                            ),
                                                            overflow: TextOverflow.ellipsis,
                                                          ),
                                                        ),
                                                        if (isActive) ...[
                                                          const SizedBox(width: 6),
                                                          Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                            decoration: BoxDecoration(
                                                              color: Theme.of(context).colorScheme.primary,
                                                              borderRadius: BorderRadius.circular(4),
                                                            ),
                                                            child: const Text(
                                                              '使用中',
                                                              style: TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold),
                                                            ),
                                                          ),
                                                        ],
                                                      ],
                                                    ),
                                                    const SizedBox(height: 4),
                                                    Row(
                                                      children: [
                                                        // 分组微标 (点击可快速调整分组)
                                                        InkWell(
                                                          onTap: () => _showChangeGroupDialog(rule),
                                                          borderRadius: BorderRadius.circular(6),
                                                          child: Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                            decoration: BoxDecoration(
                                                              color: Theme.of(context).colorScheme.primary.withOpacity(0.08),
                                                              borderRadius: BorderRadius.circular(6),
                                                            ),
                                                            child: Row(
                                                              mainAxisSize: MainAxisSize.min,
                                                              children: [
                                                                Icon(
                                                                  Icons.folder_outlined,
                                                                  size: 11,
                                                                  color: Theme.of(context).colorScheme.primary,
                                                                ),
                                                                const SizedBox(width: 3),
                                                                Text(
                                                                  groupLabel,
                                                                  style: TextStyle(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w600,
                                                                    color: Theme.of(context).colorScheme.primary,
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(width: 6),
                                                        Flexible(
                                                          child: Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                            decoration: BoxDecoration(
                                                              color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                                              borderRadius: BorderRadius.circular(6),
                                                            ),
                                                            child: Text(
                                                              rule.author.isNotEmpty ? rule.author : '官方内置',
                                                              style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
                                                              overflow: TextOverflow.ellipsis,
                                                              maxLines: 1,
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(width: 6),
                                                        Text('v${rule.version}', style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              if (!_isBatchMode) ...[
                                                // 调整分组按钮
                                                IconButton(
                                                  icon: const Icon(Icons.drive_file_move_outlined, size: 19),
                                                  tooltip: '调整分组',
                                                  visualDensity: VisualDensity.compact,
                                                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                                  padding: EdgeInsets.zero,
                                                  onPressed: () => _showChangeGroupDialog(rule),
                                                ),
                                                // 复制短口令按钮
                                                IconButton(
                                                  icon: _copyingRuleId == rule.id
                                                      ? const SizedBox(
                                                          width: 16,
                                                          height: 16,
                                                          child: CircularProgressIndicator(strokeWidth: 2),
                                                        )
                                                      : const Icon(Icons.copy_rounded, size: 18),
                                                  tooltip: '复制短口令',
                                                  visualDensity: VisualDensity.compact,
                                                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                                  padding: EdgeInsets.zero,
                                                  onPressed: _copyingRuleId == rule.id
                                                      ? null
                                                      : () => _copyRuleShortCommand(rule),
                                                ),
                                                // 删除规则按钮
                                                IconButton(
                                                  icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 19),
                                                  tooltip: '删除规则',
                                                  visualDensity: VisualDensity.compact,
                                                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                                  padding: EdgeInsets.zero,
                                                  onPressed: () => _deleteRule(rule),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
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
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.08),
                      blurRadius: 10,
                      offset: const Offset(0, -3),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Text(
                      '已选择 ${_selectedRuleIds.length} 个小程序',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        _isBatchMode = false;
                        _selectedRuleIds.clear();
                      }),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                      onPressed: _selectedRuleIds.isEmpty ? null : _deleteSelectedRules,
                      icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                      label: Text('彻底删除 (${_selectedRuleIds.length})'),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}
