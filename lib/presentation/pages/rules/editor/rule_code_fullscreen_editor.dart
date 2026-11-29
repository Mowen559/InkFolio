import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_rule_dev_guide.dart';
import '../../../../core/rules/hiker_rule_validator.dart';
import '../../../../core/workbench/code_language.dart';
import '../../workbench/code_editor_actions.dart';
import '../../workbench/code_syntax_controller.dart';
import 'rule_dev_guide_sheet.dart';

/// 仿海阔视界全屏高亮规则脚本编辑器弹窗
class RuleCodeFullscreenEditor extends StatefulWidget {
  final String fieldName;
  final String fieldLabel;
  final String initialCode;
  final bool warnMissingResult;

  const RuleCodeFullscreenEditor({
    super.key,
    required this.fieldName,
    required this.fieldLabel,
    required this.initialCode,
    this.warnMissingResult = false,
  });

  static Future<String?> open(
    BuildContext context, {
    required String fieldName,
    required String fieldLabel,
    required String initialCode,
    bool warnMissingResult = false,
  }) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => RuleCodeFullscreenEditor(
          fieldName: fieldName,
          fieldLabel: fieldLabel,
          initialCode: initialCode,
          warnMissingResult: warnMissingResult,
        ),
      ),
    );
  }

  @override
  State<RuleCodeFullscreenEditor> createState() => _RuleCodeFullscreenEditorState();
}

class _RuleCodeFullscreenEditorState extends State<RuleCodeFullscreenEditor> {
  late final CodeSyntaxController _codeController;
  final UndoHistoryController _undoController = UndoHistoryController();
  final TextEditingController _findController = TextEditingController();
  final TextEditingController _replaceController = TextEditingController();
  final ScrollController _editorScroll = ScrollController();

  bool _darkTheme = true;
  bool _showFindBar = false;
  bool _showSnippets = false;
  List<HikerValidationIssue> _issues = const [];
  List<({int start, int end})> _matches = const [];
  int _matchIdx = -1;

  bool get _isDirty => _codeController.text != widget.initialCode;

  @override
  void initState() {
    super.initState();
    _codeController = CodeSyntaxController(
      language: CodeLanguage.javascript,
      text: widget.initialCode,
    );
  }

  @override
  void dispose() {
    _codeController.dispose();
    _undoController.dispose();
    _findController.dispose();
    _replaceController.dispose();
    _editorScroll.dispose();
    super.dispose();
  }

  void _insertText(String snippet, {int? cursorBackOffset}) {
    final text = _codeController.text;
    final sel = _codeController.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final nextText = text.replaceRange(start, end, snippet);
    var nextOffset = start + snippet.length;
    if (cursorBackOffset != null && cursorBackOffset > 0 && nextOffset >= cursorBackOffset) {
      nextOffset -= cursorBackOffset;
    }
    _codeController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
  }

  void _runValidate() {
    final issues = HikerRuleValidator.validateScriptSnippet(
      widget.fieldName,
      _codeController.text,
      warnMissingResult: widget.warnMissingResult,
    );
    setState(() => _issues = issues);
    if (issues.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('语法与结构检查通过，未发现报错')),
      );
    }
  }

  void _updateFind(String query, {int? forceIndex}) {
    final matches = _codeController.findMatches(query);
    var nextIdx = forceIndex ?? (matches.isEmpty ? -1 : 0);
    if (matches.isNotEmpty) {
      nextIdx = nextIdx % matches.length;
      if (nextIdx < 0) nextIdx += matches.length;
      final hit = matches[nextIdx];
      _codeController.selection = TextSelection(baseOffset: hit.start, extentOffset: hit.end);
    }
    _codeController.searchHighlightQuery = query;
    _codeController.activeSearchMatchIndex = nextIdx;
    setState(() {
      _matches = matches;
      _matchIdx = nextIdx;
    });
  }

  Future<void> _handleBackPressed() async {
    if (!_isDirty) {
      Navigator.of(context).pop();
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('脚本尚未应用'),
        content: const Text('当前脚本有未应用修改，是否先应用后返回？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop('discard'), child: const Text('放弃修改')),
          TextButton(onPressed: () => Navigator.of(ctx).pop('stay'), child: const Text('继续编辑')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop('apply'), child: const Text('应用并返回')),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'apply') {
      Navigator.of(context).pop(_codeController.text);
    } else if (action == 'discard') {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = _darkTheme ? const Color(0xFF1E1F22) : const Color(0xFFFAFAFA);
    final fg = _darkTheme ? const Color(0xFFBCBEC4) : const Color(0xFF1F2328);
    final barBg = _darkTheme ? const Color(0xFF2B2D30) : const Color(0xFFF0F2F5);

    return PopScope(
      canPop: !_isDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBackPressed();
      },
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          backgroundColor: barBg,
          foregroundColor: fg,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: '返回',
            onPressed: _handleBackPressed,
          ),
          title: Text(
            widget.fieldLabel,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          actions: [
            ValueListenableBuilder<UndoHistoryValue>(
              valueListenable: _undoController,
              builder: (_, val, __) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.undo_rounded, size: 20),
                    tooltip: '撤销',
                    onPressed: val.canUndo ? _undoController.undo : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.redo_rounded, size: 20),
                    tooltip: '重做',
                    onPressed: val.canRedo ? _undoController.redo : null,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(_showFindBar ? Icons.search_off : Icons.find_in_page_outlined, size: 20),
              tooltip: '查找与替换',
              onPressed: () => setState(() => _showFindBar = !_showFindBar),
            ),
            IconButton(
              icon: const Icon(Icons.auto_fix_high_rounded, size: 20),
              tooltip: '格式化缩进',
              onPressed: () {
                final formatted = CodeEditorActions.formatCode(_codeController.text, CodeLanguage.javascript);
                if (formatted != _codeController.text) {
                  _codeController.value = TextEditingValue(
                    text: formatted,
                    selection: TextSelection.collapsed(offset: formatted.length),
                  );
                }
              },
            ),
            IconButton(
              icon: const Icon(Icons.verified_outlined, size: 20),
              tooltip: '检查语法',
              onPressed: _runValidate,
            ),
            IconButton(
              icon: const Icon(Icons.menu_book_outlined, size: 20),
              tooltip: '开发手册',
              onPressed: () => RuleDevGuideSheet.show(
                context,
                onInsertSnippet: (snippet) => _insertText(snippet),
              ),
            ),
            IconButton(
              icon: Icon(_darkTheme ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 20),
              tooltip: '切换亮/暗背景',
              onPressed: () => setState(() => _darkTheme = !_darkTheme),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(_codeController.text),
                child: const Text('应用'),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            if (_showFindBar) _buildFindBar(barBg, fg),
            if (_issues.isNotEmpty) _buildIssuesBanner(),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: TextField(
                  key: const ValueKey('rule_code_fullscreen_textfield'),
                  controller: _codeController,
                  undoController: _undoController,
                  scrollController: _editorScroll,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13.5,
                    height: 1.55,
                    color: fg,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: '以 js: 开头编写脚本，完成后调用 setResult(d); ...',
                    hintStyle: TextStyle(color: fg.withAlpha(110)),
                  ),
                ),
              ),
            ),
            _buildBottomQuickBar(barBg, fg),
          ],
        ),
      ),
    );
  }

  Widget _buildFindBar(Color barBg, Color fg) {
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
                  controller: _findController,
                  style: TextStyle(color: fg, fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '查找关键字...',
                    hintStyle: TextStyle(color: fg.withAlpha(120)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (q) => _updateFind(q),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _matches.isEmpty ? '0/0' : '${_matchIdx + 1}/${_matches.length}',
                style: TextStyle(color: fg.withAlpha(180), fontSize: 12),
              ),
              IconButton(
                icon: Icon(Icons.keyboard_arrow_up, color: fg),
                onPressed: _matches.isEmpty
                    ? null
                    : () => _updateFind(_findController.text, forceIndex: _matchIdx - 1),
              ),
              IconButton(
                icon: Icon(Icons.keyboard_arrow_down, color: fg),
                onPressed: _matches.isEmpty
                    ? null
                    : () => _updateFind(_findController.text, forceIndex: _matchIdx + 1),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _replaceController,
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
                onPressed: _matches.isEmpty
                    ? null
                    : () {
                        CodeEditorActions.replaceCurrent(_codeController, _findController.text, _replaceController.text, _matchIdx);
                        _updateFind(_findController.text, forceIndex: _matchIdx);
                      },
                child: const Text('替换'),
              ),
              TextButton(
                onPressed: _matches.isEmpty
                    ? null
                    : () {
                        CodeEditorActions.replaceAll(_codeController, _findController.text, _replaceController.text);
                        _updateFind(_findController.text);
                      },
                child: const Text('全部'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildIssuesBanner() {
    final first = _issues.first;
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
              '${first.message}${_issues.length > 1 ? '（共 ${_issues.length} 项）' : ''}',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: () => setState(() => _issues = const []),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomQuickBar(Color barBg, Color fg) {
    return Container(
      color: barBg,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            TextButton(
              onPressed: () => setState(() => _showSnippets = !_showSnippets),
              child: Text(_showSnippets ? '符号' : 'API', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            const VerticalDivider(width: 8),
            Expanded(
              child: SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: _showSnippets
                      ? HikerRuleDevGuide.scriptSnippets
                          .map((snip) => Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 3),
                                child: ActionChip(
                                  label: Text(snip.label, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                                  onPressed: () => _insertText(snip.code, cursorBackOffset: snip.cursorBackOffset),
                                ),
                              ))
                          .toList()
                      : HikerRuleDevGuide.quickSymbols
                          .map((sym) => Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2),
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(34, 34),
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    foregroundColor: fg,
                                  ),
                                  onPressed: () => _insertText(sym),
                                  child: Text(sym, style: const TextStyle(fontFamily: 'monospace', fontSize: 14)),
                                ),
                              ))
                          .toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
