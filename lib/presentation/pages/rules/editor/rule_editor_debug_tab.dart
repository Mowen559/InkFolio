import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/rules/hiker_rule_draft_runner.dart';
import '../../../../domain/models/rule.dart';

/// 无状态规则草稿试跑与控制台实时日志面板
class RuleEditorDebugTab extends StatefulWidget {
  final HikerRule Function() buildCurrentDraft;
  final Future<HikerRuleDraftRunResult> Function({
    required HikerRule rule,
    required HikerDraftEntry entry,
    String? targetUrl,
    String keyword,
    String? pagePath,
    int page,
  }) draftRunner;

  const RuleEditorDebugTab({
    super.key,
    required this.buildCurrentDraft,
    required this.draftRunner,
  });

  @override
  State<RuleEditorDebugTab> createState() => _RuleEditorDebugTabState();
}

class _RuleEditorDebugTabState extends State<RuleEditorDebugTab> {
  HikerDraftEntry _entry = HikerDraftEntry.home;
  final TextEditingController _targetUrlCtrl = TextEditingController();
  final TextEditingController _keywordCtrl = TextEditingController(text: '测试');
  final TextEditingController _pagePathCtrl = TextEditingController();
  final TextEditingController _pageCtrl = TextEditingController(text: '1');

  bool _running = false;
  HikerRuleDraftRunResult? _lastResult;
  int _resultSubTab = 0; // 0: 条目, 1: JSON, 2: 日志

  @override
  void dispose() {
    _targetUrlCtrl.dispose();
    _keywordCtrl.dispose();
    _pagePathCtrl.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _executeRun() async {
    if (_running) return;
    setState(() => _running = true);
    try {
      final draft = widget.buildCurrentDraft();
      final pageNum = int.tryParse(_pageCtrl.text.trim()) ?? 1;
      final res = await widget.draftRunner(
        rule: draft,
        entry: _entry,
        targetUrl: _targetUrlCtrl.text.trim().isEmpty ? null : _targetUrlCtrl.text.trim(),
        keyword: _keywordCtrl.text,
        pagePath: _pagePathCtrl.text.trim().isEmpty ? null : _pagePathCtrl.text.trim(),
        page: pageNum > 0 ? pageNum : 1,
      );
      if (!mounted) return;
      setState(() {
        _lastResult = res;
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lastResult = HikerRuleDraftRunResult(
          success: false,
          entry: _entry,
          resolvedUrl: _targetUrlCtrl.text.trim(),
          durationMs: 0,
          errorMessage: e.toString(),
        );
        _running = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final e in HikerDraftEntry.values)
                    ChoiceChip(
                      label: Text(_entryLabel(e)),
                      selected: _entry == e,
                      onSelected: (_) => setState(() => _entry = e),
                    ),
                  const SizedBox(width: 4),
                  FilledButton.icon(
                    key: const ValueKey('rule_debug_run_btn'),
                    onPressed: _running ? null : _executeRun,
                    icon: _running
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(_running ? '试跑中...' : '试跑预览'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (_entry == HikerDraftEntry.search)
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _keywordCtrl,
                        decoration: InputDecoration(
                          labelText: '搜索词 (keyword)',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    )
                  else if (_entry == HikerDraftEntry.page)
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _pagePathCtrl,
                        decoration: InputDecoration(
                          labelText: '子页面标识 (pagePath)',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    )
                  else
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _targetUrlCtrl,
                        decoration: InputDecoration(
                          labelText: '覆盖测试链接 (可选 MY_URL)',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 84,
                    child: TextField(
                      controller: _pageCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '页码',
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_lastResult != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(
                  _lastResult!.success ? Icons.check_circle_outline : Icons.error_outline,
                  size: 16,
                  color: _lastResult!.success ? Colors.green : Colors.redAccent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '耗时 ${_lastResult!.durationMs}ms · 共 ${_lastResult!.items.length} 项 · ${_lastResult!.logs.length} 条日志',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('条目')),
                    ButtonSegment(value: 1, label: Text('JSON')),
                    ButtonSegment(value: 2, label: Text('日志')),
                  ],
                  selected: {_resultSubTab},
                  onSelectionChanged: (s) => setState(() => _resultSubTab = s.first),
                ),
              ],
            ),
          ),
          if (_lastResult!.errorMessage != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.red.withAlpha(24),
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(
                _lastResult!.errorMessage!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12, fontFamily: 'monospace'),
              ),
            ),
        ],
        const SizedBox(height: 6),
        Expanded(child: _buildResultBody(theme)),
      ],
    );
  }

  Widget _buildResultBody(ThemeData theme) {
    final res = _lastResult;
    if (res == null) {
      return Center(
        child: Text(
          '点击「试跑预览」直接在隔离沙箱中测试当前未保存草稿\n不会覆盖本地规则库中的已有规则',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: theme.hintColor),
        ),
      );
    }

    if (_resultSubTab == 1) {
      final rawJson = const JsonEncoder.withIndent('  ')
          .convert(res.items.map((e) => e.toJson()).toList());
      return Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              rawJson,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
          Positioned(
            right: 12,
            top: 8,
            child: IconButton.filledTonal(
              icon: const Icon(Icons.copy, size: 16),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: rawJson));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已复制试跑输出 JSON')),
                );
              },
            ),
          ),
        ],
      );
    }

    if (_resultSubTab == 2) {
      if (res.logs.isEmpty) {
        return Center(child: Text('本轮试跑暂无控制台日志输出', style: TextStyle(color: theme.hintColor)));
      }
      return ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: res.logs.length,
        itemBuilder: (_, idx) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: SelectableText(
            res.logs[idx],
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
      );
    }

    if (res.items.isEmpty) {
      return Center(child: Text('返回条目为空 ([])', style: TextStyle(color: theme.hintColor)));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: res.items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, idx) {
        final it = res.items[idx];
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            dense: true,
            title: Text(it.title.isEmpty ? '(无标题)' : it.title),
            subtitle: Text(
              'col_type=${it.colType.code}${it.url != null ? '  ·  ${it.url}' : ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
        );
      },
    );
  }

  static String _entryLabel(HikerDraftEntry e) {
    switch (e) {
      case HikerDraftEntry.home:
        return '首页 home';
      case HikerDraftEntry.search:
        return '搜索 search';
      case HikerDraftEntry.detail:
        return '详情 detail';
      case HikerDraftEntry.page:
        return '子页 page';
    }
  }
}
