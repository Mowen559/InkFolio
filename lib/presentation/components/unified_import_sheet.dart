import 'dart:async';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../core/import/desktop_file_drop_bridge.dart';
import '../../core/import/unified_import_detector.dart';
import '../../core/import/unified_import_models.dart';
import '../../core/import/unified_import_router.dart';
import '../../core/import/unified_url_probe.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../../domain/models/rule.dart';
import '../theme/deep_ui_primitives.dart';
import '../theme/deep_ui_tokens.dart';
import 'unified_import_preview_card.dart';

/// 侧边栏底部轻量「+ 导入」动作按钮（打开同一个 `UnifiedImportSheet`）。
class UnifiedImportSidebarButton extends StatelessWidget {
  final bool compact;
  final bool iconOnly;
  final bool compactHeight;
  final VoidCallback onTap;

  const UnifiedImportSidebarButton({
    super.key,
    required this.compact,
    required this.iconOnly,
    required this.compactHeight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        iconOnly ? 4 : (compact ? 6 : 10),
        compactHeight ? 4 : 6,
        iconOnly ? 4 : (compact ? 6 : 10),
        2,
      ),
      child: InkWell(
        key: const ValueKey('sidebar_smart_import_btn'),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          height: compactHeight ? 28 : 34,
          padding: EdgeInsets.symmetric(
            horizontal: iconOnly ? 4 : (compact ? 8 : 10),
          ),
          decoration: BoxDecoration(
            color: t.accentSoft,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: t.accent.withOpacity(0.32), width: 0.8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_rounded, size: compact ? 15 : 17, color: t.accent),
              if (!iconOnly) ...[
                const SizedBox(width: 4),
                Text(
                  '导入',
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w700,
                    color: t.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 统一智能导入弹窗（自动识别为主 · 歧义才展示切换类型 · 备份显式二次确认）。
class UnifiedImportSheet extends StatefulWidget {
  final String? contextHint;
  final List<String>? initialFilePaths;
  final Future<void> Function()? onReloadRules;
  final ValueChanged<HikerRule>? onOpenRule;

  const UnifiedImportSheet({
    super.key,
    this.contextHint,
    this.initialFilePaths,
    this.onReloadRules,
    this.onOpenRule,
  });

  static Future<UnifiedImportResult?> show(
    BuildContext context, {
    String? contextHint,
    List<String>? initialFilePaths,
    Future<void> Function()? onReloadRules,
    ValueChanged<HikerRule>? onOpenRule,
  }) {
    return showModalBottomSheet<UnifiedImportResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => UnifiedImportSheet(
        contextHint: contextHint,
        initialFilePaths: initialFilePaths,
        onReloadRules: onReloadRules,
        onOpenRule: onOpenRule,
      ),
    );
  }

  @override
  State<UnifiedImportSheet> createState() => _UnifiedImportSheetState();
}

class _UnifiedImportSheetState extends State<UnifiedImportSheet> {
  final TextEditingController _controller = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _groupController = TextEditingController();
  Timer? _debounce;
  CancelToken? _probeToken;
  int _probeGen = 0;
  UnifiedImportPlan? _plan;
  UnifiedImportKind? _overrideKind;
  List<String> _groupSuggestions = const [];
  bool _confirmedBackup = false;
  bool _showOverridePicker = false;
  bool _showMetaEditor = false;
  bool _probing = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadGroups();
    final initial = widget.initialFilePaths;
    if (initial != null && initial.isNotEmpty) {
      unawaited(_inspectFilePaths(initial));
    }
  }

  Future<void> _loadGroups() async {
    try {
      final groups = await AppDatabase.instance.getAllRuleGroups();
      if (!mounted) return;
      setState(() => _groupSuggestions = groups.where((g) => g.trim().isNotEmpty).take(8).toList());
    } catch (_) {}
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _cancelProbe();
    _controller.dispose();
    _titleController.dispose();
    _groupController.dispose();
    super.dispose();
  }

  void _cancelProbe() {
    _probeGen++;
    _probeToken?.cancel('superseded');
    _probeToken = null;
  }

  Future<void> _inspectFilePaths(List<String> paths) async {
    _cancelProbe();
    final plan = await UnifiedImportDetector.inspectFiles(paths);
    if (!mounted) return;
    setState(() {
      _plan = plan;
      _overrideKind = null;
      _confirmedBackup = false;
      _showOverridePicker = false;
      _probing = false;
      _error = null;
    });
  }

  void _applyTextPlan(String text, {bool openPickerIfLow = false}) {
    _cancelProbe();
    final next = UnifiedImportDetector.inspectText(text);
    setState(() {
      _plan = next;
      _overrideKind = null;
      _confirmedBackup = false;
      _showOverridePicker = openPickerIfLow && next?.confidence == ImportConfidence.low;
      _probing = false;
      _error = null;
    });
    final trimmed = text.trim();
    final lower = trimmed.toLowerCase();
    if (next != null &&
        next.confidence != ImportConfidence.high &&
        (lower.startsWith('http://') || lower.startsWith('https://')) &&
        !trimmed.contains('\n')) {
      unawaited(_probeUrl(trimmed));
    }
  }

  Future<void> _probeUrl(String url) async {
    final gen = ++_probeGen;
    final token = CancelToken();
    _probeToken = token;
    setState(() => _probing = true);
    final upgraded = await UnifiedUrlProbe.probe(url, cancelToken: token);
    if (!mounted || gen != _probeGen) return;
    setState(() {
      _probing = false;
      if (upgraded != null) {
        _plan = upgraded;
        _overrideKind = null;
        _showOverridePicker = upgraded.confidence == ImportConfidence.low;
      }
    });
  }

  void _onTextChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 160), () {
      if (mounted) _applyTextPlan(text);
    });
  }

  Future<void> _pasteClipboard() async {
    final files = await DesktopFileDropBridge.readClipboardFiles();
    if (files.isNotEmpty && mounted) {
      await _inspectFilePaths(files);
      return;
    }
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _controller.text = text;
    _applyTextPlan(text, openPickerIfLow: true);
  }

  Future<void> _pickFiles() async {
    RuleClipboardDetector.instance.beginSuppress();
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.any,
        allowMultiple: true,
        dialogTitle: '选择要导入的文件（支持多选）',
      );
      if (picked == null || picked.files.isEmpty || !mounted) return;
      final paths = picked.files
          .map((f) => f.path)
          .whereType<String>()
          .where((s) => s.trim().isNotEmpty)
          .toList();
      if (paths.isEmpty) return;
      await _inspectFilePaths(paths);
    } finally {
      RuleClipboardDetector.instance.endSuppress();
    }
  }

  Future<void> _submit() async {
    final plan = _plan;
    if (plan == null || _busy) return;
    final activeKind = _overrideKind ?? plan.kind;
    if (activeKind.isDestructive && !_confirmedBackup) {
      setState(() => _error = '请先勾选确认恢复备份');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await UnifiedImportRouter.execute(
      context: context,
      plan: plan,
      overrideKind: _overrideKind,
      customTitle: _titleController.text.trim(),
      targetGroup: _groupController.text.trim(),
      onReloadRules: widget.onReloadRules,
      onOpenRule: widget.onOpenRule,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.success) {
      Navigator.of(context).pop(res);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(res.message)),
      );
    } else if (res.message == '已取消导入') {
      setState(() {});
    } else {
      setState(() => _error = res.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final plan = _plan;
    final activeKind = _overrideKind ?? plan?.kind;
    final needsConfirm = activeKind?.isDestructive ?? false;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.move_to_inbox_rounded, color: t.accent, size: 22),
              const SizedBox(width: 8),
              Text('智能导入', style: DeepTypography.title(t, size: 17)),
              const Spacer(),
              TextButton.icon(
                onPressed: _busy ? null : _pasteClipboard,
                icon: const Icon(Icons.content_paste_rounded, size: 16),
                label: const Text('粘贴'),
              ),
              TextButton.icon(
                onPressed: _busy ? null : _pickFiles,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: const Text('选文件'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            widget.contextHint ?? '支持口令、链接、TVBox、Python、JSON、皮肤与备份，自动识别',
            style: DeepTypography.caption(t),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            minLines: 2,
            maxLines: 4,
            onChanged: _onTextChanged,
            decoration: const InputDecoration(
              hintText: '粘贴口令、订阅链接或 JSON，或点右上角「选文件」',
            ),
          ),
          if (plan != null) ...[
            const SizedBox(height: 12),
            UnifiedImportPreviewCard(
              plan: plan,
              activeKind: activeKind!,
              probing: _probing,
              confirmedBackup: _confirmedBackup,
              showMetaEditor: _showMetaEditor,
              showOverridePicker: _showOverridePicker,
              titleController: _titleController,
              groupController: _groupController,
              groupSuggestions: _groupSuggestions,
              onToggleMetaEditor: () =>
                  setState(() => _showMetaEditor = !_showMetaEditor),
              onToggleOverridePicker: () =>
                  setState(() => _showOverridePicker = !_showOverridePicker),
              onConfirmedBackupChanged: (v) =>
                  setState(() => _confirmedBackup = v),
              onPickGroup: (g) => setState(() => _groupController.text = g),
              onSelectOverride: (opt) => setState(() {
                _overrideKind = opt;
                _confirmedBackup = false;
              }),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(fontSize: 12, color: Colors.red.shade600),
            ),
          ],
          const SizedBox(height: 14),
          DeepActionButton(
            label: needsConfirm ? '确认恢复备份' : '确认导入',
            icon: needsConfirm
                ? Icons.warning_amber_rounded
                : Icons.check_rounded,
            danger: needsConfirm,
            loading: _busy,
            onPressed: (plan == null || (needsConfirm && !_confirmedBackup))
                ? null
                : _submit,
          ),
        ],
      ),
    );
  }
}
