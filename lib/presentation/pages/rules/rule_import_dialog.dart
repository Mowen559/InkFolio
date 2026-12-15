import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/guide/feature_guide_anchor_registry.dart';
import '../../../core/market/clipboard_media_link_detector.dart';
import '../../../core/market/cloud_share_drive_service.dart';
import '../../../core/market/cloud_share_import_coordinator.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import 'clipboard_media_action_dialog.dart';
import 'hiker_file_import_helper.dart';
import 'local_script_discovery_sheet.dart';
import 'rule_import_group_selector.dart';
import 'rule_import_post_prompt.dart';
import 'tv_rule_import_dialog.dart';

/// 小程序口令导入、分组选择、导入结果确认与删除确认对话框集合
class RuleImportDialog {
  RuleImportDialog._();

  /// 显示口令导入输入框对话框（TV 端自动切换轻量遥控枢纽，免除粘贴 JSON/Base64 卡顿）
  static void showImportDialog({
    required BuildContext context,
    required Future<void> Function() onReloadRules,
    ValueChanged<HikerRule>? onOpenRule,
    bool autofocusInput = true,
  }) {
    if (DeviceProfile.isTv(context)) {
      TvRuleImportDialog.show(
        context: context,
        onReloadRules: onReloadRules,
        onOpenRule: onOpenRule,
      );
      return;
    }
    showDialog<void>(
      context: context,
      builder: (_) => _ManualRuleImportDialog(
        hostContext: context,
        onReloadRules: onReloadRules,
        onOpenRule: onOpenRule,
        autofocusInput: autofocusInput,
      ),
    );
  }

  /// 解析并导入文本规则（不默认跳转，导入成功后询问打开/不打开）
  static Future<void> importRuleFromText({
    required BuildContext context,
    required String rawText,
    required Future<void> Function() onReloadRules,
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    if (CloudShareDriveService.parseShareUri(rawText) != null) {
      await CloudShareImportCoordinator.tryHandleCloudShareUri(
        context,
        rawText,
        onReloadRules: onReloadRules,
        onOpenRule: onOpenRule,
      );
      return;
    }
    final mediaMatch = ClipboardMediaLinkDetector.detect(rawText);
    if (mediaMatch != null) {
      await ClipboardMediaActionDialog.promptAndHandle(context, mediaMatch);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final rootNav = Navigator.of(context, rootNavigator: true);
    BuildContext? loadingCtx;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (ctx) {
        loadingCtx = ctx;
        return const AlertDialog(
          content: Row(
            children: [
              SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
              SizedBox(width: 14),
              Expanded(child: Text('正在解析并导入规则，请稍候...', style: TextStyle(fontSize: 14))),
            ],
          ),
        );
      },
    );

    void dismissLoading() {
      if (loadingCtx != null && loadingCtx!.mounted) {
        Navigator.of(loadingCtx!).pop();
      } else if (rootNav.mounted && rootNav.canPop()) {
        rootNav.pop();
      }
      loadingCtx = null;
    }

    try {
      final result = await RuleImportService.instance.parseAndImport(
        rawText,
        targetGroup: targetGroup,
        useAutoGroupRecommendation: useAutoGroupRecommendation,
        activateImported: false,
      );
      dismissLoading();
      if (!context.mounted) return;

      if (result.success) {
        await onReloadRules();
        if (!context.mounted) return;
        await RuleImportPostPrompt.showAndMaybeOpen(
          context: context,
          importedRules: result.rules,
          message: result.message,
          warnings: result.warnings,
          targetPageUrl: result.targetPageUrl,
          onOpenRule: onOpenRule,
        );
      } else {
        messenger.showSnackBar(
          SnackBar(backgroundColor: Colors.red.shade700, content: Text('⚠️ ${result.message}')),
        );
      }
    } catch (e) {
      dismissLoading();
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text('⚠️ 规则导入失败: $e')),
      );
    }
  }

  /// 删除规则二次确认对话框
  static Future<void> confirmAndDeleteRule({
    required BuildContext context,
    required HikerRule rule,
    required Future<void> Function() onReloadRules,
    void Function(String ruleId)? onRemovedRuleId,
  }) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除小程序「${rule.title}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final targetId = rule.id.trim().isNotEmpty ? rule.id : rule.title;
      final deleted = await AppDatabase.instance.deleteRule(targetId);
      onRemovedRuleId?.call(rule.id);
      await onReloadRules();
      RuleImportService.changeNotifier.notifyRuleChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: deleted > 0 ? Colors.teal.shade700 : Colors.red.shade700,
            content: Text(deleted > 0 ? '已删除小程序「${rule.title}」' : '未找到对应规则记录「${rule.title}」'),
          ),
        );
      }
    }
  }

  /// 批量删除选中的小程序
  static Future<bool> confirmAndDeleteSelectedRules({
    required BuildContext context,
    required Set<String> selectedRuleIds,
    required Future<void> Function() onReloadRules,
  }) async {
    if (selectedRuleIds.isEmpty) return false;
    final count = selectedRuleIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('批量删除确认'),
        content: Text('确定要彻底删除已选中的 $count 个小程序吗？此操作无法撤销。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认删除 ($count)', style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return false;
    final deleted = await AppDatabase.instance.deleteRules(Set<String>.from(selectedRuleIds));
    await onReloadRules();
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.teal.shade700, content: Text('已成功批量删除 $deleted 个小程序')),
      );
    }
    return true;
  }
}

class _ManualRuleImportDialog extends StatefulWidget {
  final BuildContext hostContext;
  final Future<void> Function() onReloadRules;
  final ValueChanged<HikerRule>? onOpenRule;
  final bool autofocusInput;

  const _ManualRuleImportDialog({
    required this.hostContext,
    required this.onReloadRules,
    this.onOpenRule,
    this.autofocusInput = true,
  });

  @override
  State<_ManualRuleImportDialog> createState() => _ManualRuleImportDialogState();
}

class _ManualRuleImportDialogState extends State<_ManualRuleImportDialog> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  List<String> _availableGroups = RuleGroupRecommender.buildOrderedGroups(const []);
  List<HikerRule> _existingRules = const [];
  RuleGroupRecommendation? _recommendation;
  String? _selectedGroup;
  bool _userPickedGroup = false;
  Timer? _recommendDebounce;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _initGroups();
  }

  @override
  void dispose() {
    _recommendDebounce?.cancel();
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  Future<void> _initGroups() async {
    final groups = await AppDatabase.instance.getAllRuleGroups();
    final rules = await AppDatabase.instance.getAllRuleMetadata();
    if (!mounted) return;
    setState(() {
      _availableGroups = RuleGroupRecommender.buildOrderedGroups(groups);
      _existingRules = rules;
    });
    _recomputeRecommendation();
  }

  void _onTextChanged() {
    _recommendDebounce?.cancel();
    _recommendDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _recomputeRecommendation();
    });
  }

  void _recomputeRecommendation() {
    final raw = _controller.text.trim();
    if (raw.isEmpty || raw.contains('@import=') || raw.length > 4096) {
      setState(() {
        _recommendation = null;
        if (!_userPickedGroup) _selectedGroup = null;
      });
      return;
    }
    final previewSlice = raw.length > 2500 ? raw.substring(0, 2500) : raw;
    final title = RuleImportService.instance.extractRuleTitlePreview(previewSlice);
    final rec = RuleGroupRecommender.recommendFromPreview(
      title: title,
      rawText: previewSlice,
      availableGroups: _availableGroups,
      existingRules: _existingRules,
    );
    setState(() {
      _availableGroups = rec.candidateGroups;
      _recommendation = rec;
      if (!_userPickedGroup) {
        _selectedGroup = rec.isConfident ? rec.recommendedGroup : null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final raw = _controller.text.trim();
    final isMediaLink = ClipboardMediaLinkDetector.detect(raw) != null;
    final isInterface = raw.contains('@import=') || isMediaLink;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.add_link_rounded, color: Theme.of(context).colorScheme.primary),
          ),
          const SizedBox(width: 12),
          const Text('导入小程序口令', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FeatureGuideAnchor(
                anchorId: FeatureGuideAnchors.ruleImportInput,
                child: TextField(
                  controller: _controller,
                  focusNode: _inputFocusNode,
                  autofocus: widget.autofocusInput,
                  enableInteractiveSelection: true,
                  keyboardType: TextInputType.multiline,
                  maxLines: 4,
                  contextMenuBuilder: (ctx, editableTextState) =>
                      AdaptiveTextSelectionToolbar.editableText(editableTextState: editableTextState),
                  decoration: const InputDecoration(
                    hintText: '支持一次粘贴多条短口令（云6oooole... + 小程序：名称）、￥口令、base64:// 或 JSON 规则...',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  FeatureGuideAnchor(
                    anchorId: FeatureGuideAnchors.ruleImportFileBtn,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.of(context).pop();
                        await HikerFileImportHelper.pickAndImportFile(
                          context: widget.hostContext,
                          onImported: widget.onReloadRules,
                          onOpenRule: widget.onOpenRule,
                        );
                      },
                      icon: const Icon(Icons.folder_zip_outlined, size: 16),
                      label: const Text('导入文件/备份包'),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.of(context).pop();
                      await LocalScriptDiscoverySheet.pickAndDiscover(
                        context: widget.hostContext,
                        onImported: widget.onReloadRules,
                      );
                    },
                    icon: const Icon(Icons.account_tree_outlined, size: 16),
                    label: const Text('扫描本地脚本目录'),
                  ),
                  FeatureGuideAnchor(
                    anchorId: FeatureGuideAnchors.ruleImportPasteBtn,
                    child: TextButton.icon(
                      onPressed: () async {
                        try {
                          final data = await Clipboard.getData(Clipboard.kTextPlain);
                          final text = data?.text ?? '';
                          if (text.trim().isNotEmpty) {
                            _controller.value = TextEditingValue(
                              text: text,
                              selection: TextSelection.collapsed(offset: text.length),
                            );
                            _inputFocusNode.requestFocus();
                            return;
                          }
                        } catch (_) {}
                        if (context.mounted) {
                          ScaffoldMessenger.of(widget.hostContext).showSnackBar(
                            const SnackBar(content: Text('未读取到剪贴板文本，请点击输入框后长按选择「粘贴」')),
                          );
                        }
                      },
                      icon: const Icon(Icons.content_paste_rounded, size: 16),
                      label: const Text('粘贴剪贴板'),
                    ),
                  ),
                ],
              ),
              if (!isInterface) ...[
                const SizedBox(height: 12),
                RuleImportGroupSelector(
                  availableGroups: _availableGroups,
                  recommendation: _recommendation,
                  selectedGroup: _selectedGroup,
                  allowAutoMode: !(_recommendation?.isConfident ?? false) || _selectedGroup == null,
                  onGroupSelected: (g) => setState(() {
                    _userPickedGroup = true;
                    _selectedGroup = g;
                  }),
                  onGroupCreated: (newGrp) => setState(() {
                    _userPickedGroup = true;
                    _availableGroups = RuleGroupRecommender.buildOrderedGroups(
                      [..._availableGroups, newGrp],
                      extraGroup: newGrp,
                    );
                    _selectedGroup = newGrp;
                  }),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                '支持海阔小程序包 (.hkzip/.hk小程序.zip)、合集包 (.hkpkg)、规则文件 (.hiker/.json/.txt) 及海阔完整备份 (.zip/.db)',
                style: TextStyle(fontSize: 11.5, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FeatureGuideAnchor(
          anchorId: FeatureGuideAnchors.ruleImportConfirmBtn,
          child: FilledButton(
            onPressed: () async {
              final text = _controller.text.trim();
              if (text.isEmpty) return;
              final chosenGroup = isInterface ? null : _selectedGroup;
              final autoRec = !isInterface && chosenGroup == null;
              Navigator.of(context).pop();
              await RuleImportDialog.importRuleFromText(
                context: widget.hostContext,
                rawText: text,
                onReloadRules: widget.onReloadRules,
                targetGroup: chosenGroup,
                useAutoGroupRecommendation: autoRec,
                onOpenRule: widget.onOpenRule,
              );
            },
            child: Text(isMediaLink ? '解析/云播' : '确认导入'),
          ),
        ),
      ],
    );
  }
}
