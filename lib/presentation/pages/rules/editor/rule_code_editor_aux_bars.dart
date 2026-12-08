import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_rule_dev_guide.dart';
import '../../../../core/rules/hiker_rule_validator.dart';
import '../../workbench/code_editor_actions.dart';
import '../../workbench/code_syntax_controller.dart';

/// 规则代码全屏编辑器的行号槽、引用的子页跳转条与输入补全辅助栏
class RuleCodeEditorAuxBars {
  RuleCodeEditorAuxBars._();

  /// 与正文滚动同步的左侧行号槽
  static Widget buildLineGutter({
    required ScrollController scrollController,
    required int lineCount,
    required Color barBg,
    required Color fg,
  }) {
    final safeCount = lineCount < 1 ? 1 : lineCount;
    final width = safeCount >= 1000 ? 52.0 : (safeCount >= 100 ? 44.0 : 36.0);
    final linesText = List.generate(safeCount, (i) => '${i + 1}').join('\n');
    return Container(
      width: width,
      color: barBg.withAlpha(180),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      child: SingleChildScrollView(
        controller: scrollController,
        physics: const NeverScrollableScrollPhysics(),
        child: Text(
          linesText,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12.5,
            height: 1.55 * (13.5 / 12.5),
            color: fg.withAlpha(135),
          ),
        ),
      ),
    );
  }

  /// 当前脚本引用的子页快捷跳转条
  static Widget buildPageRefsBar({
    required List<String> pageRefs,
    required Color barBg,
    required Color fg,
    required ValueChanged<String> onJumpToPage,
  }) {
    return Container(
      width: double.infinity,
      color: barBg.withAlpha(220),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Text('引用子页跳转: ', style: TextStyle(fontSize: 11.5, color: fg.withAlpha(170))),
            for (final p in pageRefs)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.subdirectory_arrow_right_rounded, size: 14),
                  label: Text(p, style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5)),
                  onPressed: () => onJumpToPage(p),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 光标前单词匹配的海阔 API 实时补全提示条
  static Widget buildAutocompleteBar({
    required List<({String label, String code, int? backOffset})> matches,
    required Color barBg,
    required ValueChanged<({String label, String code, int? backOffset})> onPick,
  }) {
    return Container(
      width: double.infinity,
      color: barBg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            const Icon(Icons.auto_awesome_outlined, size: 14, color: Color(0xFF4EC9B0)),
            const SizedBox(width: 6),
            for (final m in matches)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(m.label, style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5)),
                  onPressed: () => onPick(m),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static List<({String label, String code, int? backOffset})> matchSuggestions(
    TextEditingController ctrl,
  ) {
    final text = ctrl.text;
    final offset = ctrl.selection.baseOffset;
    if (offset < 2 || offset > text.length || text.length > CodeSyntaxController.maxHighlightChars) {
      return const [];
    }
    final before = text.substring(0, offset);
    final m = RegExp(r'([A-Za-z0-9_$.]{2,})$').firstMatch(before);
    if (m == null) return const [];
    final q = (m.group(1) ?? '').toLowerCase();
    final hits = <({String label, String code, int? backOffset})>[];
    for (final snip in HikerRuleDevGuide.scriptSnippets) {
      if (snip.label.toLowerCase().contains(q) || snip.code.toLowerCase().startsWith(q)) {
        hits.add((label: snip.label, code: snip.code, backOffset: snip.cursorBackOffset));
      }
      if (hits.length >= 6) break;
    }
    return hits;
  }

  static Widget buildFindBar({
    required TextEditingController findController,
    required TextEditingController replaceController,
    required CodeSyntaxController codeController,
    required List<({int start, int end})> matches,
    required int matchIdx,
    required Color barBg,
    required Color fg,
    required void Function(String query, {int? forceIndex}) onUpdateFind,
  }) {
    return Container(
      color: barBg,
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: findController,
                  style: TextStyle(color: fg, fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '查找关键字...',
                    hintStyle: TextStyle(color: fg.withAlpha(120)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (q) => onUpdateFind(q),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                matches.isEmpty ? '0/0' : '${matchIdx + 1}/${matches.length}',
                style: TextStyle(color: fg.withAlpha(180), fontSize: 12),
              ),
              IconButton(
                icon: Icon(Icons.keyboard_arrow_up, color: fg),
                onPressed: matches.isEmpty ? null : () => onUpdateFind(findController.text, forceIndex: matchIdx - 1),
              ),
              IconButton(
                icon: Icon(Icons.keyboard_arrow_down, color: fg),
                onPressed: matches.isEmpty ? null : () => onUpdateFind(findController.text, forceIndex: matchIdx + 1),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: replaceController,
                  style: TextStyle(color: fg, fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '替换为...',
                    hintStyle: TextStyle(color: fg.withAlpha(120)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: matches.isEmpty
                    ? null
                    : () {
                        CodeEditorActions.replaceCurrent(codeController, findController.text, replaceController.text, matchIdx);
                        onUpdateFind(findController.text, forceIndex: matchIdx);
                      },
                child: const Text('替换'),
              ),
              TextButton(
                onPressed: matches.isEmpty
                    ? null
                    : () {
                        CodeEditorActions.replaceAll(codeController, findController.text, replaceController.text);
                        onUpdateFind(findController.text);
                      },
                child: const Text('全部'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Widget buildIssuesBanner({
    required List<HikerValidationIssue> issues,
    required VoidCallback onDismiss,
  }) {
    final first = issues.first;
    final isErr = first.severity == 'error';
    return Container(
      width: double.infinity,
      color: isErr ? Colors.red.withAlpha(38) : Colors.amber.withAlpha(38),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(
            isErr ? Icons.error_outline : Icons.warning_amber_rounded,
            size: 16,
            color: isErr ? Colors.redAccent : Colors.amber,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${first.message}${issues.length > 1 ? '（共 ${issues.length} 项）' : ''}',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}
