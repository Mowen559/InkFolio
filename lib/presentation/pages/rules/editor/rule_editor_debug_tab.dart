import 'package:flutter/material.dart';
import '../../../../core/engine/hiker_debug_console.dart';
import '../../../../core/engine/hiker_isolate_runner.dart';
import '../../../../core/rules/hiker_js_formatter.dart';
import '../../../../core/rules/hiker_rule_draft_runner.dart';
import '../../../../domain/models/rule.dart';
import '../../../../domain/models/rule_item.dart';
import 'rule_editor_debug_result_views.dart';
import 'rule_editor_draft_state.dart';
import 'rule_editor_live_adjust_pane.dart';
import 'rule_editor_live_preview_pane.dart';

/// 无状态规则草稿真实交互试跑、边跑边调与实时日志面板
class RuleEditorDebugTab extends StatefulWidget {
  final HikerRule Function() buildCurrentDraft;
  final Future<HikerRuleDraftRunResult> Function({
    required HikerRule rule,
    required HikerDraftEntry entry,
    String? targetUrl,
    String keyword,
    String? pagePath,
    int page,
  })? draftRunner;
  final RuleEditorDraftState? draftState;
  final VoidCallback? onDraftMutated;

  const RuleEditorDebugTab({
    super.key,
    required this.buildCurrentDraft,
    this.draftRunner,
    this.draftState,
    this.onDraftMutated,
  });

  @override
  State<RuleEditorDebugTab> createState() => _RuleEditorDebugTabState();
}

class _RuleEditorDebugTabState extends State<RuleEditorDebugTab> {
  HikerDraftEntry _entry = HikerDraftEntry.home;
  final TextEditingController _targetUrlCtrl = TextEditingController();
  final TextEditingController _keywordCtrl = TextEditingController(text: '测试');
  final TextEditingController _pagePathCtrl = TextEditingController();
  final TextEditingController _actionCodeCtrl = TextEditingController();
  final TextEditingController _pageCtrl = TextEditingController(text: '1');

  bool _running = false;
  bool _phoneViewport = false;
  bool _keepSandboxVars = true;
  final Map<String, String> _sandboxVars = {};
  bool? _liveEditOverride;
  int _resultSubTab = 0; // 0: 交互预览, 1: 条目, 2: JSON, 3: 实时日志
  HikerRuleDraftRunResult? _lastResult;
  HikerRule? _activeDraftSnapshot;
  List<RuleItem> _liveItems = const [];
  final List<String> _liveLogs = [];
  HikerDebugLogEntry? _lastObservedConsoleEntry;

  @override
  void initState() {
    super.initState();
    HikerDebugConsole.instance.addListener(_onDebugConsoleChanged);
  }

  @override
  void dispose() {
    HikerDebugConsole.instance.removeListener(_onDebugConsoleChanged);
    _targetUrlCtrl.dispose();
    _keywordCtrl.dispose();
    _pagePathCtrl.dispose();
    _actionCodeCtrl.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  void _onDebugConsoleChanged() {
    final res = _lastResult;
    if (res == null || !mounted) return;
    final entries = HikerDebugConsole.instance.entries;
    if (entries.isEmpty) return;

    int startIdx = 0;
    if (_lastObservedConsoleEntry != null) {
      final idx = entries.lastIndexWhere(
        (e) => identical(e, _lastObservedConsoleEntry),
      );
      if (idx >= 0) startIdx = idx + 1;
    }
    if (startIdx >= entries.length) return;

    final draftTitle = (_activeDraftSnapshot?.title ?? '').trim();
    final appended = <String>[];
    for (var i = startIdx; i < entries.length; i++) {
      final e = entries[i];
      final matchTitle = draftTitle.isEmpty ||
          e.ruleTitle == draftTitle ||
          e.ruleTitle == '草稿试跑' ||
          e.ruleTitle.isEmpty;
      if (matchTitle) appended.add(e.formatLine());
    }
    _lastObservedConsoleEntry = entries.last;
    if (appended.isNotEmpty) {
      setState(() => _liveLogs.addAll(appended));
    }
  }

  Future<void> _executeRun() async {
    if (_running) return;
    final draft = widget.buildCurrentDraft();
    HikerIsolateRunner.invalidateRulePool(draft.title);
    setState(() => _running = true);

    try {
      final pageNum = int.tryParse(_pageCtrl.text.trim()) ?? 1;
      final customRunner = widget.draftRunner;
      final res = (_entry == HikerDraftEntry.action || customRunner == null)
          ? await HikerRuleDraftRunner.runDraft(
              rule: draft,
              entry: _entry,
              targetUrl: _targetUrlCtrl.text.trim().isEmpty ? null : _targetUrlCtrl.text.trim(),
              keyword: _keywordCtrl.text,
              pagePath: _pagePathCtrl.text.trim().isEmpty ? null : _pagePathCtrl.text.trim(),
              actionCode: _entry == HikerDraftEntry.action ? _actionCodeCtrl.text : null,
              page: pageNum > 0 ? pageNum : 1,
              sandboxVariables: _keepSandboxVars ? _sandboxVars : null,
            )
          : await customRunner(
              rule: draft,
              entry: _entry,
              targetUrl: _targetUrlCtrl.text.trim().isEmpty ? null : _targetUrlCtrl.text.trim(),
              keyword: _keywordCtrl.text,
              pagePath: _pagePathCtrl.text.trim().isEmpty ? null : _pagePathCtrl.text.trim(),
              page: pageNum > 0 ? pageNum : 1,
            );
      if (!mounted) return;
      if (_keepSandboxVars && res.capturedVars.isNotEmpty) {
        _sandboxVars
          ..clear()
          ..addAll(res.capturedVars);
      }
      final entries = HikerDebugConsole.instance.entries;
      _lastObservedConsoleEntry = entries.isNotEmpty ? entries.last : null;
      setState(() {
        _activeDraftSnapshot = draft;
        _lastResult = res;
        _liveItems = List<RuleItem>.from(res.items);
        _liveLogs
          ..clear()
          ..addAll(res.logs);
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      final entries = HikerDebugConsole.instance.entries;
      _lastObservedConsoleEntry = entries.isNotEmpty ? entries.last : null;
      setState(() {
        _activeDraftSnapshot = draft;
        _lastResult = HikerRuleDraftRunResult(
          success: false,
          entry: _entry,
          resolvedUrl: _targetUrlCtrl.text.trim(),
          durationMs: 0,
          errorMessage: e.toString(),
        );
        _liveItems = const [];
        _liveLogs.clear();
        _running = false;
      });
    }
  }

  void _stepPage(int delta) {
    final current = int.tryParse(_pageCtrl.text.trim()) ?? 1;
    final next = (current + delta).clamp(1, 9999);
    if (next == current) return;
    setState(() => _pageCtrl.text = next.toString());
    if (_lastResult != null && !_running) {
      _executeRun();
    }
  }

  void _testItemTarget(RuleItem item) {
    final raw = (item.url ?? '').trim();
    if (raw.isEmpty || raw == 'hiker://empty') return;
    final lazy = HikerJsFormatter.extractLazyAction(raw);
    setState(() {
      if (lazy != null) {
        _entry = HikerDraftEntry.action;
        _actionCodeCtrl.text = lazy.actionCode;
        _targetUrlCtrl.text = lazy.inputUrl;
      } else if (raw.startsWith('hiker://page/')) {
        _entry = HikerDraftEntry.page;
        _pagePathCtrl.text = raw
            .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
            .split('?')
            .first
            .split('#')
            .first
            .trim();
        _targetUrlCtrl.text = raw;
      } else {
        _entry = HikerDraftEntry.detail;
        _targetUrlCtrl.text = raw;
      }
      _pageCtrl.text = '1';
      _resultSubTab = 0;
    });
    _executeRun();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final canEditLive = widget.draftState != null;
        final isWide = constraints.maxWidth >= 880;
        final liveEditOpen =
            canEditLive && (_liveEditOverride ?? isWide);

        return Column(
          children: [
            RuleEditorDebugResultViews.buildControlHeader(
              entry: _entry,
              running: _running,
              canEditLive: canEditLive,
              liveEditOpen: liveEditOpen,
              showViewportToggle: _lastResult != null && _resultSubTab == 0,
              phoneViewport: _phoneViewport,
              keepSandboxVars: _keepSandboxVars,
              sandboxVarCount: _sandboxVars.length,
              pages: widget.draftState?.pages ?? const [],
              keywordCtrl: _keywordCtrl,
              pagePathCtrl: _pagePathCtrl,
              targetUrlCtrl: _targetUrlCtrl,
              actionCodeCtrl: _actionCodeCtrl,
              pageCtrl: _pageCtrl,
              onSelectEntry: (e) => setState(() => _entry = e),
              onRun: _executeRun,
              onToggleLiveEdit: (v) => setState(() => _liveEditOverride = v),
              onTogglePhoneViewport: (v) => setState(() => _phoneViewport = v),
              onToggleKeepVars: (v) => setState(() => _keepSandboxVars = v),
              onClearSandboxVars: () => setState(() => _sandboxVars.clear()),
              onSelectPagePath: (p) => setState(() => _pagePathCtrl.text = p),
              onStepPage: _stepPage,
            ),
            if (_lastResult != null)
              RuleEditorDebugResultViews.buildStatusBar(
                theme,
                result: _lastResult!,
                itemCount: _liveItems.length,
                logCount: _liveLogs.length,
                selectedTab: _resultSubTab,
                onTabChanged: (t) => setState(() => _resultSubTab = t),
              ),
            if (_lastResult?.errorMessage != null)
              RuleEditorDebugResultViews.buildErrorBanner(_lastResult!.errorMessage!),
            const SizedBox(height: 4),
            Expanded(
              child: _buildWorkspaceBody(
                theme,
                isWide: isWide,
                liveEditOpen: liveEditOpen,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildWorkspaceBody(
    ThemeData theme, {
    required bool isWide,
    required bool liveEditOpen,
  }) {
    final resultView = _buildResultBody(theme);
    if (!liveEditOpen || widget.draftState == null) {
      return resultView;
    }

    final adjustPane = RuleEditorLiveAdjustPane(
      draftState: widget.draftState!,
      currentEntry: _entry,
      activePagePath: _pagePathCtrl.text.trim(),
      running: _running,
      onDraftMutated: widget.onDraftMutated ?? () {},
      onApplyAndRerun: _executeRun,
    );

    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 44, child: adjustPane),
          const VerticalDivider(width: 1),
          Expanded(flex: 56, child: resultView),
        ],
      );
    }

    return Column(
      children: [
        Expanded(flex: 42, child: adjustPane),
        const Divider(height: 1),
        Expanded(flex: 58, child: resultView),
      ],
    );
  }

  Widget _buildResultBody(ThemeData theme) {
    final res = _lastResult;
    if (res == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            '点击「试跑预览」直接在隔离沙箱中按真实规则渲染并交互试跑当前草稿\n支持边跑边改、实时重跑，绝不覆盖本地规则库',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: theme.hintColor),
          ),
        ),
      );
    }

    if (_resultSubTab == 0) {
      final activeDraft = _activeDraftSnapshot ?? widget.buildCurrentDraft();
      return RuleEditorLivePreviewPane(
        draftRule: activeDraft,
        result: res,
        items: _liveItems,
        entry: _entry,
        pagePath: _pagePathCtrl.text.trim(),
        phoneViewport: _phoneViewport,
        onRefresh: _executeRun,
        onItemsChanged: (next) => setState(() => _liveItems = next),
        onTestItemTarget: _testItemTarget,
      );
    }

    if (_resultSubTab == 2) {
      return RuleEditorDebugResultViews.buildJsonView(context, _liveItems);
    }

    if (_resultSubTab == 3) {
      return RuleEditorDebugResultViews.buildLogsView(
        theme,
        logs: _liveLogs,
        onClearLogs: () => setState(() => _liveLogs.clear()),
      );
    }

    return RuleEditorDebugResultViews.buildRawItemsView(
      theme,
      items: _liveItems,
      onTestItemTarget: _testItemTarget,
    );
  }
}
