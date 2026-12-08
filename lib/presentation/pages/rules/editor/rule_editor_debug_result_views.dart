import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/rules/hiker_rule_draft_runner.dart';
import '../../../../core/rules/hiker_rule_normalizer.dart';
import '../../../../domain/models/rule_item.dart';

/// 规则试跑顶部控制栏、状态条与辅助检视视图（原始条目清单、JSON、实时日志）
class RuleEditorDebugResultViews {
  RuleEditorDebugResultViews._();

  static String entryLabel(HikerDraftEntry e) => switch (e) {
        HikerDraftEntry.home => '首页 home',
        HikerDraftEntry.search => '搜索 search',
        HikerDraftEntry.detail => '详情 detail',
        HikerDraftEntry.page => '子页 page',
        HikerDraftEntry.action => '懒解析 action',
      };

  static Widget buildControlHeader({
    required HikerDraftEntry entry,
    required bool running,
    required bool canEditLive,
    required bool liveEditOpen,
    required bool showViewportToggle,
    required bool phoneViewport,
    required bool keepSandboxVars,
    required int sandboxVarCount,
    required List<HikerSubPageDraft> pages,
    required TextEditingController keywordCtrl,
    required TextEditingController pagePathCtrl,
    required TextEditingController targetUrlCtrl,
    required TextEditingController actionCodeCtrl,
    required TextEditingController pageCtrl,
    required ValueChanged<HikerDraftEntry> onSelectEntry,
    required VoidCallback onRun,
    required ValueChanged<bool> onToggleLiveEdit,
    required ValueChanged<bool> onTogglePhoneViewport,
    required ValueChanged<bool> onToggleKeepVars,
    required VoidCallback onClearSandboxVars,
    required ValueChanged<String> onSelectPagePath,
    required ValueChanged<int> onStepPage,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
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
                  label: Text(entryLabel(e)),
                  selected: entry == e,
                  onSelected: (_) => onSelectEntry(e),
                ),
              FilledButton.icon(
                key: const ValueKey('rule_debug_run_btn'),
                onPressed: running ? null : onRun,
                icon: running
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(running ? '试跑中...' : '试跑预览'),
              ),
              if (canEditLive)
                FilterChip(
                  key: const ValueKey('rule_debug_live_edit_toggle'),
                  avatar: const Icon(Icons.tune_rounded, size: 16),
                  label: const Text('边跑边调'),
                  selected: liveEditOpen,
                  onSelected: onToggleLiveEdit,
                ),
              if (showViewportToggle)
                ChoiceChip(
                  avatar: Icon(
                    phoneViewport
                        ? Icons.smartphone_rounded
                        : Icons.aspect_ratio_rounded,
                    size: 16,
                  ),
                  label: Text(phoneViewport ? '手机视口' : '自适应'),
                  selected: phoneViewport,
                  onSelected: onTogglePhoneViewport,
                ),
              FilterChip(
                key: const ValueKey('rule_debug_keep_vars_toggle'),
                avatar: const Icon(Icons.memory_rounded, size: 16),
                label: Text('记忆变量 ($sandboxVarCount)'),
                selected: keepSandboxVars,
                onSelected: onToggleKeepVars,
              ),
              if (sandboxVarCount > 0)
                TextButton.icon(
                  key: const ValueKey('rule_debug_clear_vars_btn'),
                  onPressed: onClearSandboxVars,
                  icon: const Icon(Icons.layers_clear_outlined, size: 16),
                  label: const Text('清空变量'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (entry == HikerDraftEntry.search)
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: keywordCtrl,
                    decoration: InputDecoration(
                      labelText: '搜索词 (keyword)',
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                )
              else if (entry == HikerDraftEntry.page)
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: pagePathCtrl,
                    decoration: InputDecoration(
                      labelText: '子页面标识 (pagePath)',
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      suffixIcon: pages.isEmpty
                          ? null
                          : PopupMenuButton<String>(
                              tooltip: '选择已有子页面',
                              icon: const Icon(Icons.arrow_drop_down_rounded),
                              onSelected: onSelectPagePath,
                              itemBuilder: (_) => [
                                for (final p in pages)
                                  if (p.path.trim().isNotEmpty)
                                    PopupMenuItem(
                                      value: p.path.trim(),
                                      child: Text(
                                        '${p.name.isEmpty ? p.path : p.name} (${p.path})',
                                      ),
                                    ),
                              ],
                            ),
                    ),
                  ),
                )
              else
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: targetUrlCtrl,
                    decoration: InputDecoration(
                      labelText: '覆盖测试链接 (可选 MY_URL)',
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: '上一页',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.remove_circle_outline, size: 18),
                onPressed: () => onStepPage(-1),
              ),
              SizedBox(
                width: 60,
                child: TextField(
                  controller: pageCtrl,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  decoration: InputDecoration(
                    labelText: '页码',
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '下一页',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.add_circle_outline, size: 18),
                onPressed: () => onStepPage(1),
              ),
            ],
          ),
          if (entry == HikerDraftEntry.action) ...[
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('rule_debug_action_code_input'),
              controller: actionCodeCtrl,
              maxLines: 3,
              minLines: 2,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: InputDecoration(
                labelText: '懒解析 / 点击动作脚本 (@lazyRule= 或 js:)',
                hintText: '例如：@lazyRule=.js:return input;',
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static Widget buildStatusBar(
    ThemeData theme, {
    required HikerRuleDraftRunResult result,
    required int itemCount,
    required int logCount,
    required int selectedTab,
    required ValueChanged<int> onTabChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                result.success ? Icons.check_circle_outline : Icons.error_outline,
                size: 16,
                color: result.success ? Colors.green : Colors.redAccent,
              ),
              const SizedBox(width: 6),
              Text(
                '耗时 ${result.durationMs}ms · 共 $itemCount 项 · $logCount 条日志',
                style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurface),
              ),
            ],
          ),
          SegmentedButton<int>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: 0, label: Text('预览')),
              ButtonSegment(value: 1, label: Text('条目')),
              ButtonSegment(value: 2, label: Text('JSON')),
              ButtonSegment(value: 3, label: Text('日志')),
            ],
            selected: {selectedTab},
            onSelectionChanged: (s) => onTabChanged(s.first),
          ),
        ],
      ),
    );
  }

  static Widget buildErrorBanner(String message) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.red.withAlpha(24),
        borderRadius: BorderRadius.circular(10),
      ),
      child: SelectableText(
        message,
        style: const TextStyle(
          color: Colors.redAccent,
          fontSize: 12,
          fontFamily: 'monospace',
        ),
      ),
    );
  }

  static Widget buildJsonView(
    BuildContext context,
    List<RuleItem> items,
  ) {
    final rawJson = const JsonEncoder.withIndent('  ')
        .convert(items.map((e) => e.toJson()).toList());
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

  static Widget buildLogsView(
    ThemeData theme, {
    required List<String> logs,
    required VoidCallback onClearLogs,
  }) {
    if (logs.isEmpty) {
      return Center(
        child: Text('本轮试跑及交互暂无控制台日志输出', style: TextStyle(color: theme.hintColor)),
      );
    }
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: logs.length,
          itemBuilder: (_, idx) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: SelectableText(
              logs[idx],
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        Positioned(
          right: 12,
          top: 8,
          child: IconButton.filledTonal(
            tooltip: '清空当前日志视图',
            icon: const Icon(Icons.delete_sweep_outlined, size: 16),
            onPressed: onClearLogs,
          ),
        ),
      ],
    );
  }

  static Widget buildRawItemsView(
    ThemeData theme, {
    required List<RuleItem> items,
    required ValueChanged<RuleItem> onTestItemTarget,
  }) {
    if (items.isEmpty) {
      return Center(
        child: Text('返回条目为空 ([])', style: TextStyle(color: theme.hintColor)),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, idx) {
        final it = items[idx];
        final url = (it.url ?? '').trim();
        final testable = url.isNotEmpty && url != 'hiker://empty';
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
            trailing: testable
                ? IconButton(
                    tooltip: '以此链接试跑',
                    icon: const Icon(Icons.play_circle_outline_rounded, size: 20),
                    onPressed: () => onTestItemTarget(it),
                  )
                : null,
          ),
        );
      },
    );
  }
}
