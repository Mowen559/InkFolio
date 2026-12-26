import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/deep_breakpoints.dart';
import '../../../core/workbench/code_environment_config.dart';
import '../../../core/workbench/code_language.dart';
import '../../../core/workbench/code_sandbox_runner.dart';
import 'code_editor_actions.dart';
import 'code_editor_pane.dart';
import 'code_env_config_dialog.dart';
import 'code_ide_console_panel.dart';
import 'code_ide_panels.dart';
import 'code_ide_toolbar.dart';
import 'code_syntax_controller.dart';

/// 真实多语言代码编译与调试工作台（IntelliJ IDEA New UI + 移动端响应式适配）
class CodeWorkbenchPage extends StatefulWidget {
  final VoidCallback? onOpenImport;
  final VoidCallback? onOpenMarket;
  final CodeEnvironmentConfig? initialConfig;
  final Map<CodeLanguage, ToolchainProbeResult>? initialProbes;

  const CodeWorkbenchPage({
    super.key,
    this.onOpenImport,
    this.onOpenMarket,
    this.initialConfig,
    this.initialProbes,
  });

  @override
  State<CodeWorkbenchPage> createState() => _CodeWorkbenchPageState();
}

class _CodeWorkbenchPageState extends State<CodeWorkbenchPage> {
  CodeLanguage _selected = CodeLanguage.javascript;
  late final Map<CodeLanguage, CodeSyntaxController> _controllers;
  late final Map<CodeLanguage, UndoHistoryController> _undoControllers;
  final Map<CodeLanguage, CodeExecutionResult> _results = {};
  final List<String> _htmlConsoleLines = [];
  final ScrollController _editorScroll = ScrollController();
  final ScrollController _gutterScroll = ScrollController();
  final TextEditingController _findCtrl = TextEditingController();
  final TextEditingController _replaceCtrl = TextEditingController();
  Timer? _draftTimer;

  CodeEnvironmentConfig _config = const CodeEnvironmentConfig();
  Map<CodeLanguage, ToolchainProbeResult> _probes = {};
  bool _running = false;
  int _htmlRunRevision = 0;

  bool _desktopSidebarVisible = true;
  bool _mobileDrawerOpen = false;
  bool _dockRight = false;
  bool _consoleCollapsed = false;
  bool _forceConsoleInTightHeight = false;
  bool _showFindReplace = false;
  int _matchCount = 0;
  int _activeMatchIdx = -1;

  int _cursorLine = 1;
  int _cursorCol = 1;
  int _lineCount = 1;

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final lang in CodeLanguage.values)
        lang: CodeSyntaxController(language: lang, text: lang.defaultTemplate)
          ..addListener(() => _onEditorChanged(lang)),
    };
    _undoControllers = {for (final lang in CodeLanguage.values) lang: UndoHistoryController()};
    _editorScroll.addListener(_syncGutterScroll);
    _recomputeStatsFor(_selected);

    if (widget.initialConfig != null) _config = widget.initialConfig!;
    if (widget.initialProbes != null) _probes = widget.initialProbes!;
    _bootstrapEnvironment();
  }

  Future<void> _bootstrapEnvironment() async {
    await _loadSavedDrafts();
    if (widget.initialConfig == null) {
      final loaded = await CodeEnvironmentConfig.load();
      if (!mounted) return;
      setState(() => _config = loaded);
    }
    if (widget.initialProbes == null) {
      await _refreshProbes();
    }
  }

  Future<void> _loadSavedDrafts() async {
    try {
      for (final lang in CodeLanguage.values) {
        final saved = await AppDatabase.instance.getVar('code_workbench_draft_${lang.name}');
        if (!mounted) return;
        if (saved != null && saved.isNotEmpty && _controllers[lang]!.text == lang.defaultTemplate) {
          _controllers[lang]!.text = saved;
          if (lang == _selected) _recomputeStatsFor(lang);
        }
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  void _onEditorChanged(CodeLanguage lang) {
    if (lang == _selected) {
      _syncEditorStats();
      if (_showFindReplace) _refreshFindMatches(moveCursor: false);
    }
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 500), () async {
      try {
        final text = _controllers[lang]?.text ?? '';
        await AppDatabase.instance.putVar('code_workbench_draft_${lang.name}', text);
      } catch (_) {}
    });
  }

  Future<void> _refreshProbes() async {
    final probes = await CodeEnvironmentProbe.probeAll(_config);
    if (!mounted) return;
    setState(() => _probes = probes);
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _editorScroll.removeListener(_syncGutterScroll);
    _editorScroll.dispose();
    _gutterScroll.dispose();
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    for (final c in _controllers.values) c.dispose();
    for (final u in _undoControllers.values) u.dispose();
    super.dispose();
  }

  void _refreshFindMatches({int? forceIndex, bool moveCursor = true}) {
    final ctrl = _controllers[_selected]!;
    final query = _findCtrl.text;
    final matches = ctrl.findMatches(query);
    var nextIdx = forceIndex ?? (matches.isEmpty ? -1 : 0);
    if (matches.isNotEmpty) {
      nextIdx = ((nextIdx % matches.length) + matches.length) % matches.length;
      if (moveCursor) {
        final hit = matches[nextIdx];
        ctrl.selection = TextSelection(baseOffset: hit.start, extentOffset: hit.end);
      }
    } else {
      nextIdx = -1;
    }
    ctrl.searchHighlightQuery = _showFindReplace ? query : '';
    ctrl.activeSearchMatchIndex = nextIdx;
    setState(() {
      _matchCount = matches.length;
      _activeMatchIdx = nextIdx;
    });
  }

  void _formatCurrentCode() {
    final ctrl = _controllers[_selected]!;
    final formatted = CodeEditorActions.formatCode(ctrl.text, _selected);
    if (formatted != ctrl.text) {
      ctrl.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已格式化当前代码'), duration: Duration(seconds: 1)),
    );
  }

  void _copyCurrentCode() {
    final text = _controllers[_selected]!.text;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 ${_selected.fileName} (${text.length} 字符)'), duration: const Duration(seconds: 1)),
    );
  }

  void _syncGutterScroll() {
    if (!_gutterScroll.hasClients || !_editorScroll.hasClients) return;
    final target = _editorScroll.offset.clamp(0.0, _gutterScroll.position.maxScrollExtent);
    if ((_gutterScroll.offset - target).abs() > 0.5) {
      _gutterScroll.jumpTo(target);
    }
  }

  void _syncEditorStats() {
    if (!mounted) return;
    final (line, col, total) = CodeEditorActions.calcCursorStats(_controllers[_selected]!);
    if (line != _cursorLine || col != _cursorCol || total != _lineCount) {
      setState(() {
        _cursorLine = line;
        _cursorCol = col;
        _lineCount = total;
      });
    }
  }

  void _recomputeStatsFor(CodeLanguage lang) {
    final (line, col, total) = CodeEditorActions.calcCursorStats(_controllers[lang]!);
    _cursorLine = line;
    _cursorCol = col;
    _lineCount = total;
  }

  void _selectLanguage(CodeLanguage lang, {bool closeMobileDrawer = false}) {
    setState(() {
      _selected = lang;
      if (closeMobileDrawer) _mobileDrawerOpen = false;
      _recomputeStatsFor(lang);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_editorScroll.hasClients) _editorScroll.jumpTo(0);
      if (_gutterScroll.hasClients) _gutterScroll.jumpTo(0);
    });
  }

  Future<void> _openEnvConfig() async {
    final updated = await CodeEnvConfigDialog.show(
      context,
      current: _config,
      probes: _probes,
    );
    if (updated == null) return;
    await CodeEnvironmentConfig.save(updated);
    if (!mounted) return;
    setState(() => _config = updated);
    await _refreshProbes();
  }

  Future<void> _runCurrentCode() async {
    final lang = _selected;
    final code = _controllers[lang]!.text;
    setState(() {
      _running = true;
      _consoleCollapsed = false;
      _forceConsoleInTightHeight = true;
      if (lang == CodeLanguage.html) {
        _htmlConsoleLines.clear();
        _htmlRunRevision += 1;
      }
    });

    final result = await CodeSandboxRunner.execute(
      language: lang,
      code: code,
      config: _config,
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _results[lang] = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: IdeaPalette.frameBg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, rootConstraints) {
            final isCompactToolbar = rootConstraints.maxWidth < DeepBreakpoints.mediumMax;
            final isWide = rootConstraints.maxWidth >= DeepBreakpoints.mediumMax;

            return Column(
              children: [
                IdeaTopMainToolbar(
                  selectedLang: _selected,
                  probe: _probes[_selected],
                  running: _running,
                  sidebarOpen: isWide ? _desktopSidebarVisible : _mobileDrawerOpen,
                  isCompact: isCompactToolbar,
                  onToggleSidebar: () {
                    setState(() {
                      if (isWide) {
                        _desktopSidebarVisible = !_desktopSidebarVisible;
                      } else {
                        _mobileDrawerOpen = !_mobileDrawerOpen;
                      }
                    });
                  },
                  onSelectLanguage: _selectLanguage,
                  onRun: _runCurrentCode,
                  onOpenEnvConfig: _openEnvConfig,
                  onOpenImport: widget.onOpenImport,
                  onOpenMarket: widget.onOpenMarket,
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, bodyConstraints) {
                      final isPhone = bodyConstraints.maxWidth < 600;
                      final isTightHeight = bodyConstraints.maxHeight < 340;
                      final effectiveCollapsed =
                          _consoleCollapsed || (isTightHeight && !_forceConsoleInTightHeight);
                      final consoleHeight = effectiveCollapsed
                          ? 34.0
                          : (bodyConstraints.maxHeight * (isPhone ? 0.36 : 0.34))
                              .clamp(120.0, 240.0);

                      final centerAndConsole = _buildMainSplit(
                        isWide: isWide,
                        isPhone: isPhone,
                        isTightHeight: isTightHeight,
                        effectiveCollapsed: effectiveCollapsed,
                        consoleHeight: consoleHeight,
                      );

                      if (isWide) {
                        return Row(
                          children: [
                            if (_desktopSidebarVisible)
                              IdeaProjectSidebar(
                                selectedLang: _selected,
                                probes: _probes,
                                onSelectLanguage: _selectLanguage,
                              ),
                            Expanded(child: centerAndConsole),
                          ],
                        );
                      }

                      return Stack(
                        children: [
                          Positioned.fill(child: centerAndConsole),
                          if (_mobileDrawerOpen) ...[
                            Positioned.fill(
                              child: GestureDetector(
                                onTap: () => setState(() => _mobileDrawerOpen = false),
                                child: Container(color: Colors.black54),
                              ),
                            ),
                            Positioned(
                              top: 0,
                              bottom: 0,
                              left: 0,
                              width: math.min(260.0, bodyConstraints.maxWidth * 0.78),
                              child: Material(
                                color: IdeaPalette.panelBg,
                                elevation: 12,
                                child: IdeaProjectSidebar(
                                  selectedLang: _selected,
                                  probes: _probes,
                                  onSelectLanguage: (lang) =>
                                      _selectLanguage(lang, closeMobileDrawer: true),
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
                IdeaStatusBar(
                  selectedLang: _selected,
                  probe: _probes[_selected],
                  lastResult: _results[_selected],
                  line: _cursorLine,
                  column: _cursorCol,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildMainSplit({
    required bool isWide,
    required bool isPhone,
    required bool isTightHeight,
    required bool effectiveCollapsed,
    required double consoleHeight,
  }) {
    final editorArea = _buildEditorPane(isPhone: isPhone, isTightHeight: isTightHeight);
    final consolePane = IdeaRunConsolePanel(
      selectedLang: _selected,
      running: _running,
      result: _results[_selected],
      htmlConsoleLines: _htmlConsoleLines,
      htmlRunRevision: _htmlRunRevision,
      htmlCode: _controllers[CodeLanguage.html]!.text,
      dockRight: isWide && _dockRight,
      collapsed: isWide && _dockRight ? false : effectiveCollapsed,
      isCompact: !isWide,
      onClearConsole: () {
        setState(() {
          _results.remove(_selected);
          _htmlConsoleLines.clear();
        });
      },
      onToggleDockRight: isWide
          ? () => setState(() {
                _dockRight = !_dockRight;
                _consoleCollapsed = false;
              })
          : null,
      onToggleCollapsed: () {
        setState(() {
          final next = !effectiveCollapsed;
          _consoleCollapsed = next;
          _forceConsoleInTightHeight = !next;
        });
      },
      onOpenEnvConfig: _openEnvConfig,
      onHtmlConsoleLog: (level, message) {
        if (!mounted) return;
        setState(() {
          _htmlConsoleLines.add('[$level] $message');
          if (_htmlConsoleLines.length > 200) _htmlConsoleLines.removeAt(0);
        });
      },
    );

    if (isWide && _dockRight) {
      return Row(
        children: [
          Expanded(flex: 6, child: editorArea),
          Expanded(flex: 4, child: consolePane),
        ],
      );
    }

    return Column(
      children: [
        Expanded(child: editorArea),
        SizedBox(height: consoleHeight, child: consolePane),
      ],
    );
  }

  Widget _buildEditorPane({required bool isPhone, required bool isTightHeight}) {
    final controller = _controllers[_selected]!;
    return CodeEditorPane(
      selectedLang: _selected,
      controller: controller,
      undoController: _undoControllers[_selected]!,
      editorScroll: _editorScroll,
      gutterScroll: _gutterScroll,
      findController: _findCtrl,
      replaceController: _replaceCtrl,
      lineCount: _lineCount,
      isPhone: isPhone,
      showQuickBar: !isTightHeight,
      showFindReplace: _showFindReplace,
      matchCount: _matchCount,
      activeMatchIdx: _activeMatchIdx,
      onSelectLanguage: _selectLanguage,
      onToggleFindBar: () {
        setState(() => _showFindReplace = !_showFindReplace);
        _refreshFindMatches(moveCursor: _showFindReplace);
      },
      onFormatCode: _formatCurrentCode,
      onCopyCode: _copyCurrentCode,
      onResetTemplate: () async {
        setState(() {
          controller.text = _selected.defaultTemplate;
          _recomputeStatsFor(_selected);
        });
        try {
          await AppDatabase.instance.clearVar('code_workbench_draft_${_selected.name}');
        } catch (_) {}
      },
      onQueryChanged: (_) => _refreshFindMatches(),
      onPrevMatch: () => _refreshFindMatches(forceIndex: _activeMatchIdx - 1),
      onNextMatch: () => _refreshFindMatches(forceIndex: _activeMatchIdx + 1),
      onReplace: () {
        CodeEditorActions.replaceCurrent(controller, _findCtrl.text, _replaceCtrl.text, _activeMatchIdx);
        _refreshFindMatches(forceIndex: _activeMatchIdx);
      },
      onReplaceAll: () {
        final count = CodeEditorActions.replaceAll(controller, _findCtrl.text, _replaceCtrl.text);
        _refreshFindMatches(moveCursor: false);
        if (count > 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已替换 $count 处匹配'), duration: const Duration(seconds: 1)),
          );
        }
      },
      onCloseFind: () {
        setState(() => _showFindReplace = false);
        _refreshFindMatches(moveCursor: false);
      },
    );
  }
}
