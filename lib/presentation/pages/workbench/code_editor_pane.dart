import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/workbench/code_language.dart';
import 'code_editor_actions.dart';
import 'code_find_replace_bar.dart';
import 'code_ide_panels.dart';
import 'code_syntax_controller.dart';

/// 代码工作台核心编辑区（Tab + 面包屑操作 + 查找替换 + 行号槽 + 高亮编辑 + 快捷符号条）
class CodeEditorPane extends StatelessWidget {
  final CodeLanguage selectedLang;
  final CodeSyntaxController controller;
  final UndoHistoryController undoController;
  final ScrollController editorScroll;
  final ScrollController gutterScroll;
  final TextEditingController findController;
  final TextEditingController replaceController;
  final int lineCount;
  final bool isPhone;
  final bool showQuickBar;
  final bool showFindReplace;
  final int matchCount;
  final int activeMatchIdx;
  final ValueChanged<CodeLanguage> onSelectLanguage;
  final VoidCallback onToggleFindBar;
  final VoidCallback onFormatCode;
  final VoidCallback onCopyCode;
  final VoidCallback onResetTemplate;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onPrevMatch;
  final VoidCallback onNextMatch;
  final VoidCallback onReplace;
  final VoidCallback onReplaceAll;
  final VoidCallback onCloseFind;

  const CodeEditorPane({
    super.key,
    required this.selectedLang,
    required this.controller,
    required this.undoController,
    required this.editorScroll,
    required this.gutterScroll,
    required this.findController,
    required this.replaceController,
    required this.lineCount,
    required this.isPhone,
    this.showQuickBar = true,
    required this.showFindReplace,
    required this.matchCount,
    required this.activeMatchIdx,
    required this.onSelectLanguage,
    required this.onToggleFindBar,
    required this.onFormatCode,
    required this.onCopyCode,
    required this.onResetTemplate,
    required this.onQueryChanged,
    required this.onPrevMatch,
    required this.onNextMatch,
    required this.onReplace,
    required this.onReplaceAll,
    required this.onCloseFind,
  });

  @override
  Widget build(BuildContext context) {
    final fontSize = isPhone ? 12.5 : 13.5;
    const lineHeight = 1.55;
    final gutterWidth = isPhone ? 34.0 : 44.0;
    final lineNumbers = List.generate(lineCount, (i) => '${i + 1}').join('\n');

    return Column(
      children: [
        IdeaEditorTabAndBreadcrumb(
          selectedLang: selectedLang,
          onSelectLanguage: onSelectLanguage,
          undoController: undoController,
          findBarVisible: showFindReplace,
          onToggleFindBar: onToggleFindBar,
          onFormatCode: onFormatCode,
          onCopyCode: onCopyCode,
          onResetTemplate: onResetTemplate,
        ),
        if (showFindReplace)
          CodeFindReplaceBar(
            findController: findController,
            replaceController: replaceController,
            matchCount: matchCount,
            activeIndex: activeMatchIdx,
            onQueryChanged: onQueryChanged,
            onPrev: onPrevMatch,
            onNext: onNextMatch,
            onReplace: onReplace,
            onReplaceAll: onReplaceAll,
            onClose: onCloseFind,
          ),
        Expanded(
          child: Container(
            color: IdeaPalette.frameBg,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: gutterWidth,
                  decoration: const BoxDecoration(
                    color: IdeaPalette.frameBg,
                    border: Border(right: BorderSide(color: IdeaPalette.divider, width: 1)),
                  ),
                  child: SingleChildScrollView(
                    controller: gutterScroll,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                    child: Text(
                      lineNumbers,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: fontSize,
                        height: lineHeight,
                        color: IdeaPalette.textMuted.withOpacity(0.75),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, edConstraints) {
                      final minW = math.max(edConstraints.maxWidth, isPhone ? 620.0 : 760.0);
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: minW,
                          height: edConstraints.maxHeight,
                          child: TextField(
                            controller: controller,
                            undoController: undoController,
                            scrollController: editorScroll,
                            expands: true,
                            maxLines: null,
                            textAlignVertical: TextAlignVertical.top,
                            keyboardType: TextInputType.multiline,
                            cursorColor: IdeaPalette.accentBlue,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: fontSize,
                              height: lineHeight,
                              color: IdeaPalette.textPrimary,
                            ),
                            decoration: const InputDecoration(
                              filled: true,
                              fillColor: IdeaPalette.frameBg,
                              hoverColor: Colors.transparent,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        if (showQuickBar)
          CodeQuickSymbolBar(
            onIndent: () => CodeEditorActions.indentAtCursor(controller),
            onInsert: (snippet, {int cursorBack = 0}) => CodeEditorActions.insertSnippet(
              controller,
              snippet,
              cursorBackOffset: cursorBack,
            ),
          ),
      ],
    );
  }
}
