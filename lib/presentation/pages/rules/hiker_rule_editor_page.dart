import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/agent/agent_context_registry.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/rule_copy_service.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../core/market/rule_share_service.dart';
import '../../../core/navigation/safe_navigator.dart';
import '../../../core/rules/hiker_rule_draft_runner.dart';
import '../../../core/rules/hiker_rule_normalizer.dart';
import '../../../core/rules/hiker_rule_validator.dart';
import '../../../core/rules/rule_draft_history_store.dart';
import '../../../domain/models/rule.dart';
import 'editor/rule_code_fullscreen_editor.dart';
import 'editor/rule_dev_guide_sheet.dart';
import 'editor/rule_editor_basic_tab.dart';
import 'editor/rule_editor_debug_tab.dart';
import 'editor/rule_editor_draft_state.dart';
import 'editor/rule_editor_json_tab.dart';
import 'editor/rule_editor_pages_tab.dart';
import 'editor/rule_editor_scripts_tab.dart';

/// 仿海阔视界跨端规则编辑器主页面（支持新建/编辑、分栏脚本、子页面、JSON 源码与沙箱试跑）
class HikerRuleEditorPage extends StatefulWidget {
  final HikerRule? initialRule;
  final List<String>? availableGroups;
  final Future<HikerRule> Function(HikerRule rule)? onSaveRule;
  final Future<HikerRuleDraftRunResult> Function({
    required HikerRule rule,
    required HikerDraftEntry entry,
    String? targetUrl,
    String keyword,
    String? pagePath,
    int page,
  })? draftRunner;

  const HikerRuleEditorPage({
    super.key,
    this.initialRule,
    this.availableGroups,
    this.onSaveRule,
    this.draftRunner,
  });

  @override
  State<HikerRuleEditorPage> createState() => _HikerRuleEditorPageState();
}

class _HikerRuleEditorPageState extends State<HikerRuleEditorPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final RuleEditorDraftState _draft;

  List<String> _groups = const [];
  bool _dirty = false;
  bool _saving = false;
  Timer? _historyTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _tabController.addListener(_onTabChanged);
    _draft = RuleEditorDraftState(widget.initialRule);
    AgentContextRegistry.instance.register(AgentPageHandle(
      token: 'rule_editor_active',
      route: '/rule_editor',
      ruleTitle: widget.initialRule?.title,
      onBack: () async => mounted ? await Navigator.of(context).maybePop() : false,
    ));
    _loadGroups();
  }

  Future<void> _loadGroups() async {
    if (widget.availableGroups != null) {
      _groups = widget.availableGroups!;
      return;
    }
    try {
      final groups = await AppDatabase.instance.getAllRuleGroups();
      if (mounted) setState(() => _groups = groups);
    } catch (_) {}
  }

  @override
  void dispose() {
    AgentContextRegistry.instance.unregister('rule_editor_active');
    _historyTimer?.cancel();
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _draft.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (_tabController.indexIsChanging) return;
    if (_tabController.index == 3) _draft.syncJsonFromForm();
  }

  String get _historyScopeKey => RuleDraftHistoryStore.scopeKey(
        ruleId: _draft.baseRule.id,
        title: _draft.basic.title.text,
      );

  void _scheduleSnapshot() {
    _historyTimer?.cancel();
    _historyTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      final draft = _draft.buildDraftRule();
      final jsonText = jsonEncode(HikerRuleNormalizer.toEditableJsonMap(draft, includeId: true));
      RuleDraftHistoryStore.record(_historyScopeKey, title: draft.title, jsonText: jsonText);
    });
  }

  void _markDirty() {
    final changed = _draft.computeIsDirty();
    setState(() => _dirty = changed);
    if (changed) _scheduleSnapshot();
  }

  Future<void> _jumpToSubPage(String pagePath) async {
    _tabController.animateTo(2);
    final idx = _draft.pages.indexWhere((p) => p.path.trim() == pagePath.trim());
    if (idx < 0 || !mounted) return;
    final page = _draft.pages[idx];
    final availablePaths = _draft.pages.map((p) => p.path.trim()).where((p) => p.isNotEmpty).toList();
    final updated = await RuleCodeFullscreenEditor.open(
      context,
      fieldName: 'pages[${page.path}].rule',
      fieldLabel: '子页面: ${page.name} (${page.path})',
      initialCode: page.rule,
      availablePagePaths: availablePaths,
      onJumpToPage: _jumpToSubPage,
    );
    if (updated != null && mounted) {
      setState(() {
        final next = List<HikerSubPageDraft>.from(_draft.pages);
        next[idx] = page.copyWith(rule: updated);
        _draft.pages = next;
      });
      _draft.syncJsonFromForm();
      _markDirty();
    }
  }

  Future<void> _showHistoryDialog() async {
    final list = RuleDraftHistoryStore.load(_historyScopeKey);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('本地草稿历史快照 (${list.length})'),
        content: SizedBox(
          width: 420,
          child: list.isEmpty
              ? const Text('暂无自动暂存快照（修改内容 3 秒后自动暂存，最多保留 10 份）')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final snap = list[i];
                    final dt = DateTime.fromMillisecondsSinceEpoch(snap.savedAtMs);
                    final timeStr = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
                    return ListTile(
                      dense: true,
                      title: Text('$timeStr · ${snap.title}'),
                      subtitle: Text('${snap.json.length} 字符'),
                      trailing: TextButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          if (_draft.applyJsonToForm(snap.json)) {
                            _markDirty();
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已恢复选定草稿快照')),
                            );
                          }
                        },
                        child: const Text('恢复'),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          if (list.isNotEmpty)
            TextButton(
              onPressed: () {
                RuleDraftHistoryStore.clear(_historyScopeKey);
                Navigator.of(ctx).pop();
              },
              child: const Text('清空快照'),
            ),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<void> _saveRule() async {
    if (_saving) return;
    final draft = _draft.buildDraftRule(generateId: true);
    final result = HikerRuleValidator.validateRule(draft);

    if (!result.valid) {
      final msgs = result.errors.map((e) => '• ${e.field}: ${e.message}').join('\n');
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('校验未通过'),
          content: SelectableText(msgs),
          actions: [
            FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('去修改')),
          ],
        ),
      );
      return;
    }

    if (result.warnings.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('发现 ${result.warnings.length} 条提示，仍要保存吗？'),
          content: SelectableText(result.warnings.map((w) => '• ${w.message}').join('\n')),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('返回修改')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('仍要保存')),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }

    setState(() => _saving = true);
    try {
      final saved = widget.onSaveRule != null
          ? await widget.onSaveRule!(draft)
          : await _defaultSaveRule(draft);
      if (!mounted) return;
      _draft.markSavedSnapshot(saved);
      setState(() {
        _dirty = false;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存规则「${saved.title}」')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败: $e')),
      );
    }
  }

  Future<HikerRule> _defaultSaveRule(HikerRule rule) async {
    await AppDatabase.instance.insertOrUpdateRule(rule);
    RuleImportService.changeNotifier.notifyRuleChanged();
    return rule;
  }

  Future<String?> _promptCopyRuleTitle(String initialTitle) async {
    final ctrl = TextEditingController(text: initialTitle);
    String? errorText;
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> submit() async {
            final title = ctrl.text.trim();
            final err = await RuleImportService.validateNewRuleTitle(title);
            if (!ctx.mounted) return;
            if (err != null) {
              setDialogState(() => errorText = err);
              return;
            }
            Navigator.of(ctx).pop(title);
          }

          return AlertDialog(
            title: const Text('另存为新规则'),
            content: SizedBox(
              width: 420,
              child: TextField(
                controller: ctrl,
                autofocus: true,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: '新规则名称',
                  helperText: '将按新名称重新生成规则 ID，原规则保持不变',
                  errorText: errorText,
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
                onSubmitted: (_) => submit(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(null),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: submit,
                child: const Text('另存为'),
              ),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
    return result;
  }

  Future<void> _saveAsNewRule() async {
    if (_saving) return;
    final source = _draft.buildDraftRule();
    final result = HikerRuleValidator.validateRule(source);
    if (!result.valid) {
      final msgs = result.errors.map((e) => '• ${e.field}: ${e.message}').join('\n');
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('校验未通过'),
          content: SelectableText(msgs),
          actions: [
            FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('去修改')),
          ],
        ),
      );
      return;
    }
    if (result.warnings.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('发现 ${result.warnings.length} 条提示，仍要另存吗？'),
          content: SelectableText(result.warnings.map((w) => '• ${w.message}').join('\n')),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('返回修改')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('仍要另存')),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    final suggested = await RuleCopyService.suggestCopyTitle(
      source.title.trim().isEmpty ? _draft.baseRule.title : source.title,
    );
    if (!mounted) return;
    final newTitle = await _promptCopyRuleTitle(suggested);
    if (newTitle == null || !mounted) return;
    setState(() => _saving = true);
    try {
      final copyDraft = await RuleCopyService.buildCopy(
        source: source,
        newTitle: newTitle,
      );
      if (!mounted) return;
      final saved = widget.onSaveRule != null
          ? await widget.onSaveRule!(copyDraft)
          : await RuleCopyService.saveAsNewCopy(
              source: source,
              newTitle: newTitle,
            );
      if (!mounted) return;
      _draft.applyRule(saved);
      _draft.markSavedSnapshot(saved);
      setState(() {
        _dirty = false;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已另存为新规则「${saved.title}」')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('另存失败: $e')),
      );
    }
  }

  Future<void> _showImportIntoEditorDialog() async {
    final inputCtrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入规则口令或 JSON 到编辑器'),
        content: TextField(
          controller: inputCtrl,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: '粘贴标准规则 JSON 或规则分享口令...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(inputCtrl.text),
            child: const Text('解析填入'),
          ),
        ],
      ),
    );
    inputCtrl.dispose();
    if (raw == null || raw.trim().isEmpty || !mounted) return;

    final resolved = await RuleImportService.instance.resolveRulesFromText(raw);
    if (!mounted) return;
    if (resolved.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未能从输入内容解析出有效规则')),
      );
      return;
    }
    final imported = resolved.first;
    final preservedId = _draft.isEditing ? _draft.baseRule.id : '';
    setState(() {
      _draft.applyRule(imported.copyWith(id: preservedId));
      _dirty = _draft.computeIsDirty();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已回填规则「${imported.title}」，确认无误后点击保存生效')),
    );
  }

  Future<void> _confirmDiscardAndPop() async {
    if (!_dirty) {
      SafeNavigator.safePop(context);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('放弃未保存的修改？'),
        content: const Text('当前规则有尚未保存的更改，离开后将丢失。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('继续编辑')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('放弃并离开')),
        ],
      ),
    );
    if (discard == true && mounted) {
      SafeNavigator.safePop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draftTitle = _draft.basic.title.text.trim();
    final pageTitle = _draft.isEditing
        ? '编辑：${draftTitle.isEmpty ? _draft.baseRule.title : draftTitle}'
        : (draftTitle.isEmpty ? '新建小程序规则' : '新建：$draftTitle');

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscardAndPop();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: const ValueKey('rule_editor_back_btn'),
            icon: const Icon(Icons.arrow_back),
            onPressed: _confirmDiscardAndPop,
          ),
          title: Text(pageTitle, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          actions: [
            IconButton(
              key: const ValueKey('rule_editor_history_btn'),
              icon: const Icon(Icons.history_rounded),
              tooltip: '草稿历史快照',
              onPressed: _showHistoryDialog,
            ),
            IconButton(
              icon: const Icon(Icons.play_circle_outline_rounded),
              tooltip: '跳转到试跑面板',
              onPressed: () => _tabController.animateTo(4),
            ),
            IconButton(
              icon: const Icon(Icons.menu_book_outlined),
              tooltip: '开发手册',
              onPressed: () => RuleDevGuideSheet.show(context),
            ),
            PopupMenuButton<String>(
              tooltip: '导入与导出',
              onSelected: (v) {
                if (v == 'import') {
                  _showImportIntoEditorDialog();
                } else if (v == 'copy_json') {
                  final map = HikerRuleNormalizer.toEditableJsonMap(_draft.buildDraftRule(), includeId: false);
                  Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(map)));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制规则 JSON')));
                } else if (v == 'copy_cmd') {
                  final cmd = RuleShareService.instance.buildStandardRuleCommand(_draft.buildDraftRule());
                  Clipboard.setData(ClipboardData(text: cmd));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制标准规则口令')));
                } else if (v == 'save_as_new') {
                  _saveAsNewRule();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'import', child: Text('从口令 / JSON 导入回填')),
                const PopupMenuItem(value: 'copy_json', child: Text('复制规则 JSON')),
                const PopupMenuItem(value: 'copy_cmd', child: Text('导出标准分享口令')),
                if (_draft.isEditing)
                  const PopupMenuItem(
                    value: 'save_as_new',
                    child: Text('另存为新规则（生成新 ID）'),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: FilledButton.icon(
                key: const ValueKey('rule_editor_save_btn'),
                onPressed: _saving ? null : _saveRule,
                icon: const Icon(Icons.save_outlined, size: 17),
                label: Text(_dirty ? '保存*' : '保存'),
              ),
            ),
          ],
          bottom: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(text: '基本信息'),
              Tab(text: '脚本规则'),
              Tab(text: '子页面'),
              Tab(text: 'JSON 源码'),
              Tab(text: '试跑与日志'),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            RuleEditorBasicTab(
              c: _draft.basic,
              availableGroups: _groups,
              onChanged: _markDirty,
            ),
            RuleEditorScriptsTab(
              fields: _draft.buildScriptSpecs(),
              availablePagePaths: _draft.pages.map((p) => p.path.trim()).where((p) => p.isNotEmpty).toList(),
              onJumpToPage: _jumpToSubPage,
              onChanged: _markDirty,
            ),
            RuleEditorPagesTab(
              pages: _draft.pages,
              onJumpToPage: _jumpToSubPage,
              onPagesChanged: (next) {
                setState(() => _draft.pages = next);
                _draft.syncJsonFromForm();
                _markDirty();
              },
            ),
            RuleEditorJsonTab(
              jsonController: _draft.jsonCtrl,
              onSyncFromForm: _draft.syncJsonFromForm,
              onApplyToForm: (raw) {
                final ok = _draft.applyJsonToForm(raw);
                if (ok) _markDirty();
                return ok;
              },
            ),
            RuleEditorDebugTab(
              buildCurrentDraft: () => _draft.buildDraftRule(),
              draftState: _draft,
              onDraftMutated: _markDirty,
              draftRunner: widget.draftRunner,
            ),
          ],
        ),
      ),
    );
  }
}
