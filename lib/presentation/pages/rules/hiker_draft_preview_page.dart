import 'package:flutter/material.dart';
import '../../../core/agent/agent_context_registry.dart';
import '../../../core/database/app_database.dart';
import '../../../core/rules/authoring/authoring_preview.dart';
import '../../../core/rules/authoring/rule_content.dart';
import '../../../core/rules/authoring/rule_editable.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../core/rules/hiker_draft_hot_reload_bus.dart';
import '../../../core/rules/hiker_rule_draft_runner.dart';
import '../../../core/window/compact_window_controller.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import 'editor/hiker_draft_inline_tune_sheet.dart';
import 'editor/rule_editor_live_preview_pane.dart';

typedef DraftSandboxRunnerFn = Future<HikerRuleDraftRunResult> Function({
  required HikerRule rule,
  required HikerDraftEntry entry,
  String? targetUrl,
  String keyword,
  String? pagePath,
  int page,
});

/// 独立海阔规则草稿实时热更新预览页（支持 MCP 推送原地重绘与桌面置顶小窗极简顶栏）
class HikerDraftPreviewPage extends StatefulWidget {
  final HikerDraftHotReloadBus? bus;
  final CompactWindowController? windowController;
  final DraftSandboxRunnerFn? draftRunner;
  final Future<void> Function(HikerRule rule)? onPersistRule;

  const HikerDraftPreviewPage({
    super.key,
    this.bus,
    this.windowController,
    this.draftRunner,
    this.onPersistRule,
  });

  @override
  State<HikerDraftPreviewPage> createState() => _HikerDraftPreviewPageState();
}

class _HikerDraftPreviewPageState extends State<HikerDraftPreviewPage> {
  HikerDraftHotReloadBus get _bus => widget.bus ?? HikerDraftHotReloadBus.instance;
  CompactWindowController get _win => widget.windowController ?? CompactWindowController.instance;

  int _lastRevision = -1;
  HikerRule? _draftRule;
  HikerDraftEntry _entry = HikerDraftEntry.home;
  String? _pagePath;
  String? _targetUrl;
  String _keyword = '';
  int _page = 1;

  bool _loading = false;
  HikerRuleDraftRunResult? _result;
  List<RuleItem> _items = const [];

  @override
  void initState() {
    super.initState();
    _bus.isPreviewPageActive = true;
    AgentContextRegistry.instance.register(AgentPageHandle(
      token: 'hiker_draft_preview_active',
      route: '/hiker_draft_preview',
      ruleTitle: _bus.latest?.rule.title,
      onBack: () async => mounted ? await Navigator.of(context).maybePop() : false,
    ));
    _bus.addListener(_onBusChanged);
    _win.addListener(_onWindowChanged);
    _syncFromBus();
  }

  @override
  void dispose() {
    AgentContextRegistry.instance.unregister('hiker_draft_preview_active');
    _bus.removeListener(_onBusChanged);
    _win.removeListener(_onWindowChanged);
    _bus.isPreviewPageActive = false;
    super.dispose();
  }

  void _onWindowChanged() {
    if (mounted) setState(() {});
  }

  void _onBusChanged() {
    _syncFromBus();
  }

  void _syncFromBus() {
    final snap = _bus.latest;
    if (snap == null || snap.revision == _lastRevision) return;
    _lastRevision = snap.revision;
    AuthoringPreview.instance.ack(snap.authoringRunId,
        revision: snap.revision,
        contentHash: RuleContent.hash(RuleEditable.project(snap.rule)),
        phase: 'received',
        mode: widget.draftRunner != null ? 'fixture' : 'actual');
    _draftRule = snap.rule;
    AgentContextRegistry.instance.updateMetadata('hiker_draft_preview_active', ruleTitle: snap.rule.title);
    _entry = snap.entry;
    _pagePath = snap.pagePath;
    _targetUrl = snap.targetUrl;
    _keyword = snap.keyword;
    _page = snap.page;
    _runCurrentDraft();
  }

  Future<void> _runCurrentDraft() async {
    final rule = _draftRule;
    if (rule == null || !mounted) return;
    final runRevision = _lastRevision;
    final authoringRunId = _bus.latest?.authoringRunId;
    final previewHash = RuleContent.hash(RuleEditable.project(rule));
    setState(() => _loading = true);

    try {
      final runner = widget.draftRunner ??
          ({
            required HikerRule rule,
            required HikerDraftEntry entry,
            String? targetUrl,
            String keyword = '',
            String? pagePath,
            int page = 1,
          }) =>
              HikerRuleDraftRunner.runDraft(
                rule: rule,
                entry: entry,
                targetUrl: targetUrl,
                keyword: keyword,
                pagePath: pagePath,
                page: page,
              );

      final res = await runner(
        rule: rule,
        entry: _entry,
        targetUrl: _targetUrl,
        keyword: _keyword,
        pagePath: _pagePath,
        page: _page,
      );

      if (!mounted || runRevision != _lastRevision) return;
      setState(() {
        _result = res;
        _items = res.items;
        _loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || runRevision != _lastRevision || ModalRoute.of(context)?.isCurrent == false) return;
        AuthoringPreview.instance.ack(authoringRunId,
            revision: runRevision,
            contentHash: previewHash,
            phase: res.success ? 'rendered' : 'failed',
            mode: widget.draftRunner != null ? 'fixture' : 'actual',
            error: res.errorMessage);
      });
    } catch (e) {
      if (!mounted || runRevision != _lastRevision) return;
      AuthoringPreview.instance
          .ack(authoringRunId, revision: runRevision, contentHash: previewHash, phase: 'failed', error: '$e');
      setState(() {
        _loading = false;
        _result = HikerRuleDraftRunResult(
          success: false,
          entry: _entry,
          resolvedUrl: _targetUrl ?? rule.url,
          durationMs: 0,
          items: const [],
          logs: ['[error] $e'],
          errorMessage: e.toString(),
        );
      });
    }
  }

  Future<void> _persistRule(HikerRule updated) async {
    if (widget.onPersistRule != null) {
      await widget.onPersistRule!(updated);
      return;
    }
    await AppDatabase.instance.insertOrUpdateRule(updated);
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已保存「${updated.title}」到正式规则库')),
    );
  }

  void _openInlineTuneSheet() {
    final rule = _draftRule;
    if (rule == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => HikerDraftInlineTuneSheet(
        draftRule: rule,
        currentEntry: _entry,
        currentKeyword: _keyword,
        currentTargetUrl: _targetUrl,
        onApplyDraft: (updated, {entry, keyword, targetUrl}) {
          _bus.publishDraft(
            rule: updated,
            entry: entry ?? _entry,
            pagePath: _pagePath,
            targetUrl: targetUrl ?? _targetUrl,
            keyword: keyword ?? _keyword,
            page: _page,
          );
        },
        onPersistRule: _persistRule,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = _win.isCompact;
    final title = _draftRule?.title ?? '规则草稿热预览';

    return Scaffold(
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(isCompact ? 44 : kToolbarHeight),
        child: isCompact ? _buildCompactTopBar(title) : _buildRegularAppBar(title),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildCompactTopBar(String title) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 1,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                key: const ValueKey('compact_pin_btn'),
                tooltip: _win.isAlwaysOnTop ? '取消置顶' : '置顶窗口',
                icon: Icon(_win.isAlwaysOnTop ? Icons.push_pin : Icons.push_pin_outlined, size: 18),
                onPressed: () => _win.setPinned(!_win.isAlwaysOnTop),
              ),
              IconButton(
                key: const ValueKey('compact_tune_btn'),
                tooltip: '微调',
                icon: const Icon(Icons.tune, size: 18),
                onPressed: _draftRule == null ? null : _openInlineTuneSheet,
              ),
              IconButton(
                key: const ValueKey('compact_restore_btn'),
                tooltip: '还原大窗',
                icon: const Icon(Icons.open_in_full, size: 18),
                onPressed: () => _win.setCompactMode(false),
              ),
            ],
          ),
        ),
      ),
    );
  }

  AppBar _buildRegularAppBar(String title) {
    return AppBar(
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        IconButton(
          key: const ValueKey('regular_tune_btn'),
          tooltip: '轻量微调',
          icon: const Icon(Icons.tune),
          onPressed: _draftRule == null ? null : _openInlineTuneSheet,
        ),
        IconButton(
          key: const ValueKey('regular_compact_btn'),
          tooltip: '置顶小窗',
          icon: const Icon(Icons.picture_in_picture_alt),
          onPressed: () => _win.setCompactMode(true),
        ),
        IconButton(
          key: const ValueKey('regular_reload_btn'),
          tooltip: '重新执行草稿',
          icon: const Icon(Icons.refresh),
          onPressed: _draftRule == null ? null : _runCurrentDraft,
        ),
      ],
    );
  }

  Widget _buildBody() {
    if (_draftRule == null) {
      return const Center(child: Text('等待外部 AI / MCP 推送扩展规则草稿…'));
    }
    if (_loading && _result == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final res = _result;
    if (res == null) {
      return const Center(child: Text('正在初始化预览…'));
    }
    if (!res.success && _items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: SelectableText(
          '草稿执行失败：\n${res.errorMessage ?? '未知错误'}\n\n日志：\n${res.logs.join('\n')}',
          style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
        ),
      );
    }
    return Column(
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: RuleEditorLivePreviewPane(
            draftRule: _draftRule!,
            result: res,
            items: _items,
            entry: _entry,
            pagePath: _pagePath,
            phoneViewport: _win.isCompact,
            onRefresh: _runCurrentDraft,
            onItemsChanged: (next) => setState(() => _items = next),
            onTestItemTarget: (item) {
              final nextUrl = item.url?.trim() ?? '';
              if (_draftRule == null || nextUrl.isEmpty) return;
              _bus.publishDraft(
                rule: _draftRule!,
                entry: HikerDraftEntry.detail,
                targetUrl: nextUrl,
                pagePath: _pagePath,
                keyword: _keyword,
                page: 1,
              );
            },
          ),
        ),
      ],
    );
  }
}
