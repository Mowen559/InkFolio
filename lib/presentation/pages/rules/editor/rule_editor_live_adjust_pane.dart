import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/rules/hiker_rule_draft_runner.dart';
import '../../../../core/rules/hiker_rule_validator.dart';
import '../../../../core/workbench/code_language.dart';
import '../../workbench/code_syntax_controller.dart';
import 'rule_code_fullscreen_editor.dart';
import 'rule_col_type_picker.dart';
import 'rule_editor_draft_state.dart';

/// 试跑「边跑边调」快速编辑槽位面板
///
/// 与 [RuleEditorDraftState] 双向同步，支持在不离开「试跑与日志」标签页的情况下，
/// 按当前试跑入口自动锁定（或手动切换）`find_rule` / `preRule` / `searchFind` /
/// `detail_find_rule` / 子页面脚本 / 完整 JSON 与 `col_type`，并一键「应用并重跑」。
class RuleEditorLiveAdjustPane extends StatefulWidget {
  final RuleEditorDraftState draftState;
  final HikerDraftEntry currentEntry;
  final String? activePagePath;
  final bool running;
  final VoidCallback onDraftMutated;
  final Future<void> Function() onApplyAndRerun;

  const RuleEditorLiveAdjustPane({
    super.key,
    required this.draftState,
    required this.currentEntry,
    required this.running,
    required this.onDraftMutated,
    required this.onApplyAndRerun,
    this.activePagePath,
  });

  @override
  State<RuleEditorLiveAdjustPane> createState() =>
      _RuleEditorLiveAdjustPaneState();
}

class _RuleEditorLiveAdjustPaneState extends State<RuleEditorLiveAdjustPane> {
  static const String _slotFind = 'find_rule';
  static const String _slotPre = 'preRule';
  static const String _slotSearch = 'searchFind';
  static const String _slotDetail = 'detail_find_rule';
  static const String _slotSdetail = 'sdetail_find_rule';
  static const String _slotJson = 'json';
  static const String _pagePrefix = 'page:';

  late final CodeSyntaxController _codeCtrl;
  String _selectedSlot = _slotFind;
  String _baselineText = '';
  String? _inlineError;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _selectedSlot = _slotForEntry(widget.currentEntry, widget.activePagePath);
    _codeCtrl = CodeSyntaxController(
      language: CodeLanguage.javascript,
      text: _readSlotText(_selectedSlot),
    );
    _baselineText = _codeCtrl.text;
    _codeCtrl.addListener(_onEditorChanged);
  }

  @override
  void didUpdateWidget(covariant RuleEditorLiveAdjustPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentEntry != widget.currentEntry ||
        oldWidget.activePagePath != widget.activePagePath) {
      final target = _slotForEntry(widget.currentEntry, widget.activePagePath);
      if (target != _selectedSlot && _hasSlot(target)) {
        _switchSlot(target);
        return;
      }
    }
    if (!_hasSlot(_selectedSlot)) {
      _switchSlot(_slotFind);
      return;
    }
    // 外部从其他标签页或 JSON 回填更新了草稿时同步刷新
    if (_selectedSlot != _slotJson) {
      final latest = _readSlotText(_selectedSlot);
      if (latest != _codeCtrl.text) {
        _setEditorText(latest, updateBaseline: false);
      }
    }
  }

  @override
  void dispose() {
    _codeCtrl.removeListener(_onEditorChanged);
    _codeCtrl.dispose();
    super.dispose();
  }

  List<({String id, String label})> _buildSlots() {
    final slots = <({String id, String label})>[
      (id: _slotFind, label: '首页 find_rule'),
      (id: _slotPre, label: '预处理 preRule'),
      (id: _slotSearch, label: '搜索 searchFind'),
      (id: _slotDetail, label: '详情 detail_find_rule'),
      (id: _slotSdetail, label: '搜详情 sdetail'),
      for (final p in widget.draftState.pages)
        if (p.path.trim().isNotEmpty)
          (
            id: '$_pagePrefix${p.path.trim()}',
            label: '子页 ${p.name.trim().isEmpty ? p.path.trim() : '${p.name.trim()} (${p.path.trim()})'}',
          ),
      (id: _slotJson, label: '规则 JSON'),
    ];
    return slots;
  }

  bool _hasSlot(String id) => _buildSlots().any((s) => s.id == id);

  String _slotForEntry(HikerDraftEntry entry, String? pagePath) {
    switch (entry) {
      case HikerDraftEntry.home:
        return _slotFind;
      case HikerDraftEntry.search:
        return _slotSearch;
      case HikerDraftEntry.detail:
        return _slotDetail;
      case HikerDraftEntry.page:
        final clean = (pagePath ?? '')
            .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
            .split('?')
            .first
            .split('#')
            .first
            .trim();
        if (clean.isNotEmpty && _hasSlot('$_pagePrefix$clean')) {
          return '$_pagePrefix$clean';
        }
        return _slotDetail;
      case HikerDraftEntry.action:
        return _slotDetail;
    }
  }

  TextEditingController? _controllerForSlot(String id) {
    final d = widget.draftState;
    switch (id) {
      case _slotFind:
        return d.findRuleCtrl;
      case _slotPre:
        return d.preRuleCtrl;
      case _slotSearch:
        return d.searchFindCtrl;
      case _slotDetail:
        return d.detailFindCtrl;
      case _slotSdetail:
        return d.sdetailFindCtrl;
      default:
        return null;
    }
  }

  String _readSlotText(String id) {
    if (id == _slotJson) {
      widget.draftState.syncJsonFromForm();
      return widget.draftState.jsonCtrl.text;
    }
    if (id.startsWith(_pagePrefix)) {
      final path = id.substring(_pagePrefix.length);
      for (final p in widget.draftState.pages) {
        if (p.path.trim() == path) return p.rule;
      }
      return '';
    }
    return _controllerForSlot(id)?.text ?? '';
  }

  void _switchSlot(String nextId) {
    _syncing = true;
    _selectedSlot = nextId;
    _inlineError = null;
    _codeCtrl.language = CodeLanguage.javascript;
    final nextText = _readSlotText(nextId);
    _codeCtrl.text = nextText;
    _baselineText = nextText;
    _syncing = false;
    if (mounted) setState(() {});
  }

  void _setEditorText(String text, {bool updateBaseline = true}) {
    _syncing = true;
    _codeCtrl.text = text;
    if (updateBaseline) _baselineText = text;
    _syncing = false;
  }

  void _onEditorChanged() {
    if (_syncing) return;
    _syncTextToDraft();
  }

  void _syncTextToDraft() {
    if (_selectedSlot == _slotJson) return;
    if (_selectedSlot.startsWith(_pagePrefix)) {
      final path = _selectedSlot.substring(_pagePrefix.length);
      final idx = widget.draftState.pages.indexWhere((p) => p.path.trim() == path);
      if (idx >= 0 && widget.draftState.pages[idx].rule != _codeCtrl.text) {
        final nextPages = List.of(widget.draftState.pages);
        nextPages[idx] = nextPages[idx].copyWith(rule: _codeCtrl.text);
        widget.draftState.pages = nextPages;
        widget.draftState.syncJsonFromForm();
        widget.onDraftMutated();
      }
      return;
    }
    final ctrl = _controllerForSlot(_selectedSlot);
    if (ctrl != null && ctrl.text != _codeCtrl.text) {
      ctrl.text = _codeCtrl.text;
      widget.onDraftMutated();
    }
  }

  Future<void> _handleApplyAndRerun() async {
    if (_selectedSlot == _slotJson) {
      final ok = widget.draftState.applyJsonToForm(_codeCtrl.text);
      if (!ok) {
        setState(() => _inlineError = 'JSON 语法或结构无效，请修正后再试跑');
        return;
      }
      setState(() => _inlineError = null);
      widget.onDraftMutated();
    } else {
      _syncTextToDraft();
      setState(() => _inlineError = null);
    }
    await widget.onApplyAndRerun();
  }

  Future<void> _openFullscreen() async {
    if (_selectedSlot == _slotJson) return;
    final updated = await RuleCodeFullscreenEditor.open(
      context,
      fieldName: _selectedSlot,
      fieldLabel: _buildSlots()
          .firstWhere((s) => s.id == _selectedSlot,
              orElse: () => (id: _selectedSlot, label: _selectedSlot))
          .label,
      initialCode: _codeCtrl.text,
      warnMissingResult: _selectedSlot != _slotPre,
    );
    if (updated != null && mounted) {
      _setEditorText(updated, updateBaseline: false);
      _syncTextToDraft();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final slots = _buildSlots();
    final issues = _selectedSlot == _slotJson
        ? const <HikerValidationIssue>[]
        : HikerRuleValidator.validateScriptSnippet(
            _selectedSlot,
            _codeCtrl.text,
            warnMissingResult: _selectedSlot != _slotPre,
          );
    final errIssue = issues.cast<HikerValidationIssue?>().firstWhere(
          (i) => i?.severity == 'error',
          orElse: () => null,
        );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (!widget.running) _handleApplyAndRerun();
        },
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () {
          if (!widget.running) _handleApplyAndRerun();
        },
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              border: Border(
                bottom: BorderSide(color: theme.dividerColor.withAlpha(80)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.edit_note_rounded, size: 17),
                    const SizedBox(width: 4),
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          key: const ValueKey('rule_live_slot_dropdown'),
                          isDense: true,
                          isExpanded: true,
                          value: slots.any((s) => s.id == _selectedSlot)
                              ? _selectedSlot
                              : _slotFind,
                          items: [
                            for (final s in slots)
                              DropdownMenuItem(
                                value: s.id,
                                child: Text(
                                  s.label,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                          onChanged: (val) {
                            if (val != null) _switchSlot(val);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 112,
                      child: TextField(
                        controller: widget.draftState.basic.colType,
                        onChanged: (_) => widget.onDraftMutated(),
                        style: const TextStyle(fontSize: 11.5),
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 6),
                          hintText: 'col_type',
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8)),
                          suffixIconConstraints:
                              const BoxConstraints(maxWidth: 28, maxHeight: 28),
                          suffixIcon: IconButton(
                            padding: EdgeInsets.zero,
                            iconSize: 15,
                            tooltip: '选择样式 col_type',
                            icon: const Icon(Icons.grid_view_rounded),
                            onPressed: () async {
                              final picked = await RuleColTypePicker.show(
                                context,
                                currentColType:
                                    widget.draftState.basic.colType.text.trim(),
                              );
                              if (picked != null && mounted) {
                                widget.draftState.basic.colType.text = picked;
                                widget.onDraftMutated();
                                setState(() {});
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_selectedSlot != _slotJson)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: _openFullscreen,
                        icon: const Icon(Icons.open_in_full_rounded, size: 14),
                        label: const Text('全屏', style: TextStyle(fontSize: 12)),
                      ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: _codeCtrl.text == _baselineText
                          ? null
                          : () {
                              _setEditorText(_baselineText, updateBaseline: false);
                              if (_selectedSlot != _slotJson) {
                                _syncTextToDraft();
                              }
                              setState(() => _inlineError = null);
                            },
                      icon: const Icon(Icons.undo_rounded, size: 14),
                      label: const Text('还原', style: TextStyle(fontSize: 12)),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('rule_live_apply_rerun_btn'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: widget.running ? null : _handleApplyAndRerun,
                      icon: const Icon(Icons.bolt_rounded, size: 16),
                      label: Text(
                        widget.running ? '运行中...' : '应用并重跑',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_inlineError != null || errIssue != null)
            Container(
              color: Colors.red.withAlpha(24),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                _inlineError ?? errIssue!.message,
                style: const TextStyle(fontSize: 11.5, color: Colors.redAccent),
              ),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: TextField(
                key: const ValueKey('rule_live_adjust_textfield'),
                controller: _codeCtrl,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  height: 1.45,
                ),
                decoration: InputDecoration(
                  hintText: '直接修改脚本或 JSON，按 Ctrl+Enter 或点「应用并重跑」实时看效果...',
                  isDense: true,
                  contentPadding: const EdgeInsets.all(10),
                  filled: true,
                  fillColor: theme.colorScheme.surfaceContainerLowest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
