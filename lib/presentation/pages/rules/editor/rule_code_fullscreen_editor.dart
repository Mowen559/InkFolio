import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_js_formatter.dart';
import '../../../../core/rules/hiker_rule_dev_guide.dart';
import '../../../../core/rules/hiker_rule_validator.dart';
import '../../../../core/workbench/code_language.dart';
import '../../workbench/code_editor_actions.dart';
import '../../workbench/code_syntax_controller.dart';
import 'rule_code_editor_aux_bars.dart';
import 'rule_dev_guide_sheet.dart';

/// 仿海阔视界全屏高亮规则脚本编辑器弹窗
class RuleCodeFullscreenEditor extends StatefulWidget {
  final String fieldName;
  final String fieldLabel;
  final String initialCode;
  final bool warnMissingResult;
  final List<String> availablePagePaths;
  final ValueChanged<String>? onJumpToPage;

  const RuleCodeFullscreenEditor({
    super.key,
    required this.fieldName,
    required this.fieldLabel,
    required this.initialCode,
    this.warnMissingResult = false,
    this.availablePagePaths = const [],
    this.onJumpToPage,
  });

  static Future<String?> open(
    BuildContext context, {
    required String fieldName,
    required String fieldLabel,
    required String initialCode,
    bool warnMissingResult = false,
    List<String> availablePagePaths = const [],
    ValueChanged<String>? onJumpToPage,
  }) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => RuleCodeFullscreenEditor(
          fieldName: fieldName,
          fieldLabel: fieldLabel,
          initialCode: initialCode,
          warnMissingResult: warnMissingResult,
          availablePagePaths: availablePagePaths,
          onJumpToPage: onJumpToPage,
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
  final ScrollController _gutterScroll = ScrollController();

  bool _darkTheme = true;
  bool _showFindBar = false;
  bool _showSnippets = false;
  int _lineCount = 1;
  List<String> _pageRefs = const [];
  List<({String label, String code, int? backOffset})> _autoSuggestions = const [];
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
    _editorScroll.addListener(_syncGutterScroll);
    _codeController.addListener(_onCodeOrCursorChanged);
    _refreshCodeMetadata();
  }

  @override
  void dispose() {
    _editorScroll.removeListener(_syncGutterScroll);
    _codeController.removeListener(_onCodeOrCursorChanged);
    _codeController.dispose();
    _undoController.dispose();
    _findController.dispose();
    _replaceController.dispose();
    _editorScroll.dispose();
    _gutterScroll.dispose();
    super.dispose();
  }

  void _syncGutterScroll() {
    if (_gutterScroll.hasClients && _editorScroll.hasClients) {
      _gutterScroll.jumpTo(_editorScroll.offset.clamp(0.0, _gutterScroll.position.maxScrollExtent));
    }
  }

  void _onCodeOrCursorChanged() {
    _refreshCodeMetadata();
  }

  void _refreshCodeMetadata() {
    final text = _codeController.text;
    final nextLines = text.isEmpty ? 1 : '\n'.allMatches(text).length + 1;
    final allowed = widget.availablePagePaths.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    final nextRefs = allowed.isEmpty || widget.onJumpToPage == null
        ? const <String>[]
        : HikerJsFormatter.extractPageRefs(text).where(allowed.contains).toList();
    final nextSug = RuleCodeEditorAuxBars.matchSuggestions(_codeController);
    if (!mounted) return;
    if (nextLines != _lineCount ||
        nextRefs.length != _pageRefs.length ||
        nextSug.length != _autoSuggestions.length) {
      setState(() {
        _lineCount = nextLines;
        _pageRefs = nextRefs;
        _autoSuggestions = nextSug;
      });
    }
  }

  void _insertText(String snippet, {int? cursorBackOffset}) {
    CodeEditorActions.insertSnippet(_codeController, snippet, cursorBackOffset: cursorBackOffset);
  }

  void _applySuggestion(({String label, String code, int? backOffset}) picked) {
    final text = _codeController.text;
    final offset = _codeController.selection.baseOffset;
    if (offset < 0 || offset > text.length) {
      _insertText(picked.code, cursorBackOffset: picked.backOffset);
      return;
    }
    final before = text.substring(0, offset);
    final m = RegExp(r'([A-Za-z0-9_$.]{2,})$').firstMatch(before);
    final replaceStart = m?.start ?? offset;
    final nextText = text.replaceRange(replaceStart, offset, picked.code);
    var nextOffset = replaceStart + picked.code.length;
    if (picked.backOffset != null && picked.backOffset! > 0 && nextOffset >= picked.backOffset!) {
      nextOffset -= picked.backOffset!;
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
    final isLarge = _codeController.text.length > CodeSyntaxController.maxHighlightChars;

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
            '${widget.fieldLabel} (${_lineCount}行${isLarge ? ' · 轻量' : ''})',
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
              tooltip: '美化格式化 JS',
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
            if (_showFindBar)
              RuleCodeEditorAuxBars.buildFindBar(
                findController: _findController,
                replaceController: _replaceController,
                codeController: _codeController,
                matches: _matches,
                matchIdx: _matchIdx,
                barBg: barBg,
                fg: fg,
                onUpdateFind: _updateFind,
              ),
            if (_pageRefs.isNotEmpty)
              RuleCodeEditorAuxBars.buildPageRefsBar(
                pageRefs: _pageRefs,
                barBg: barBg,
                fg: fg,
                onJumpToPage: (path) {
                  final text = _codeController.text;
                  Navigator.of(context).pop(text);
                  widget.onJumpToPage?.call(path);
                },
              ),
            if (_issues.isNotEmpty)
              RuleCodeEditorAuxBars.buildIssuesBanner(
                issues: _issues,
                onDismiss: () => setState(() => _issues = const []),
              ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RuleCodeEditorAuxBars.buildLineGutter(
                    scrollController: _gutterScroll,
                    lineCount: _lineCount,
                    barBg: barBg,
                    fg: fg,
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
                ],
              ),
            ),
            if (_autoSuggestions.isNotEmpty)
              RuleCodeEditorAuxBars.buildAutocompleteBar(
                matches: _autoSuggestions,
                barBg: barBg,
                onPick: _applySuggestion,
              ),
            _buildBottomQuickBar(barBg, fg),
          ],
        ),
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
