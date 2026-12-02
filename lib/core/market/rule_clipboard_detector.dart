import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../presentation/pages/market_page.dart';
import '../../presentation/pages/rules/rule_import_group_selector.dart';
import '../../presentation/pages/rules/rule_import_post_prompt.dart';
import '../config/app_settings.dart';
import '../database/app_database.dart';
import 'import/rule_command_classifier.dart';
import 'clipboard_import_cooldown.dart';
import 'cloud_share_drive_service.dart';
import 'cloud_share_import_coordinator.dart';
import 'rule_import_service.dart';
import 'rule_repo_auto_registrar.dart';

/// 剪贴板规则口令嗅探结果
class ClipboardRuleDetection {
  final String rawText;
  final String title;
  final String kindBadge;

  const ClipboardRuleDetection({
    required this.rawText,
    required this.title,
    required this.kindBadge,
  });
}

/// 全局海阔规则云剪切板检测器 (RuleClipboardDetector)
class RuleClipboardDetector {
  static final RuleClipboardDetector instance = RuleClipboardDetector._internal();
  factory RuleClipboardDetector() => instance;
  RuleClipboardDetector._internal();

  String? _lastHandledText;
  String? _lastExportedText;
  bool _isDialogShowing = false;
  int _suppressDepth = 0;

  void beginSuppress() => _suppressDepth++;
  void endSuppress() {
    if (_suppressDepth > 0) _suppressDepth--;
  }

  void markAsExported(String text) {
    _lastExportedText = text.trim();
    _lastHandledText = text.trim();
  }

  void resetHistory() {
    _lastHandledText = null;
    _lastExportedText = null;
  }

  Future<ClipboardRuleDetection?> detect() async {
    if (!AppSettings.instance.autoDetectClipboard) return null;

    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clip?.text?.trim() ?? '';
      if (text.isEmpty || text.length < 5) return null;

      if (text == _lastHandledText || text == _lastExportedText) {
        return null;
      }

      if (await ClipboardImportCooldown.isInCooldown(text)) {
        return null;
      }

      final importService = RuleImportService.instance;
      if (!importService.isRuleCommand(text) ||
          !RuleCommandClassifier.canLocallyResolveClipboardCommand(text)) {
        return null;
      }

      return ClipboardRuleDetection(
        rawText: text,
        title: importService.extractRuleTitlePreview(text),
        kindBadge: importService.getRuleKindBadge(text),
      );
    } catch (e) {
      debugPrint('[RuleClipboardDetector] 剪贴板读取异常: $e');
      return null;
    }
  }

  /// 触发剪贴板扫描并弹出确认导入对话框（导入后询问打开/不打开，不默认跳转）
  Future<void> checkAndPrompt(BuildContext context) async {
    if (_suppressDepth > 0 || _isDialogShowing || !context.mounted) return;

    final detection = await detect();
    if (detection == null || !context.mounted) return;

    _lastHandledText = detection.rawText;

    // 识别到规则仓库直链时：直接自动登记到规则仓库源并提示，不再弹出普通小程序分组导入框
    if (RuleRepoAutoRegistrar.looksLikeRepoIndexUrl(detection.rawText)) {
      await _autoRegisterClipboardRepo(context, detection.rawText);
      return;
    }

    // 识别到墨海云空间原生分享口令 (dccloud://) 时，优先拉取元数据并支持密码验证或全量备份还原
    if (CloudShareDriveService.parseShareUri(detection.rawText) != null) {
      _isDialogShowing = true;
      try {
        await CloudShareImportCoordinator.tryHandleCloudShareUri(
          context,
          detection.rawText,
          onReloadRules: () async => RuleImportService.changeNotifier.notifyRuleChanged(),
        );
      } finally {
        _isDialogShowing = false;
      }
      return;
    }

    _isDialogShowing = true;

    RuleImportResult? importRes;
    try {
      importRes = await showDialog<RuleImportResult>(
        context: context,
        barrierDismissible: true,
        builder: (_) => _ClipboardImportDialog(detection: detection),
      );
    } finally {
      _isDialogShowing = false;
    }

    if (importRes != null && importRes.success && context.mounted) {
      await ClipboardImportCooldown.recordImported(detection.rawText);
      if (!context.mounted) return;
      await RuleImportPostPrompt.showAndMaybeOpen(
        context: context,
        importedRules: importRes.rules,
        message: importRes.message,
        warnings: importRes.warnings,
        targetPageUrl: importRes.targetPageUrl,
      );
    }
  }

  Future<void> _autoRegisterClipboardRepo(BuildContext context, String rawUrl) async {
    try {
      final inspected = await RuleRepoAutoRegistrar.inspectUrlAsRepoIndex(rawUrl);
      final repo = inspected.repo;
      if (repo == null) return;
      final reg = await RuleRepoAutoRegistrar.registerOrActivate(
        url: repo.url,
        name: repo.name,
        description: repo.description,
      );
      RuleImportService.changeNotifier.notifyRuleChanged();
      if (!context.mounted) return;
      final countHint = repo.ruleCount > 0 ? '（含 ${repo.ruleCount} 条规则）' : '';
      final verb = reg.created ? '并自动添加到规则仓库源' : '，已在规则仓库源中置为当前源';
      final messenger = ScaffoldMessenger.of(context);
      messenger.removeCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
          content: Text('已识别规则仓库「${reg.source.name}」$countHint$verb'),
          action: SnackBarAction(
            label: '规则市场',
            textColor: Colors.white,
            onPressed: () {
              if (!context.mounted) return;
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const MarketPage()),
              );
            },
          ),
        ),
      );
    } catch (e) {
      debugPrint('[RuleClipboardDetector] 自动添加规则仓库失败: $e');
    }
  }
}

class _ClipboardImportDialog extends StatefulWidget {
  final ClipboardRuleDetection detection;
  const _ClipboardImportDialog({required this.detection});

  @override
  State<_ClipboardImportDialog> createState() => _ClipboardImportDialogState();
}

class _ClipboardImportDialogState extends State<_ClipboardImportDialog> {
  bool _isImporting = false;
  String? _errorMsg;
  List<String> _availableGroups = RuleGroupRecommender.buildOrderedGroups(const []);
  RuleGroupRecommendation? _recommendation;
  String? _selectedGroup;
  bool _userPickedGroup = false;
  late String _displayTitle;
  late final List<String> _unitTitles;

  bool get _isBatchCommand => _unitTitles.length > 1;
  bool get _isInterfaceCommand =>
      !_isBatchCommand && widget.detection.rawText.contains('@import=');

  @override
  void initState() {
    super.initState();
    _displayTitle = widget.detection.title;
    _unitTitles = RuleCommandClassifier.extractBatchTitlePreviews(widget.detection.rawText);
    final initialRec = RuleGroupRecommender.recommendFromPreview(
      title: _displayTitle,
      rawText: widget.detection.rawText,
      availableGroups: _availableGroups,
    );
    _recommendation = initialRec;
    _selectedGroup = (!_isBatchCommand && initialRec.isConfident)
        ? initialRec.recommendedGroup
        : null;
    if (!_isInterfaceCommand) {
      _loadGroupsAndRefinePreview();
    }
  }

  Future<void> _loadGroupsAndRefinePreview() async {
    final groups = await AppDatabase.instance.getAllRuleGroups();
    final existing = await AppDatabase.instance.getAllRuleMetadata();
    if (!mounted) return;

    var rec = RuleGroupRecommender.recommendFromPreview(
      title: _displayTitle,
      rawText: widget.detection.rawText,
      availableGroups: groups,
      existingRules: existing,
    );
    setState(() {
      _availableGroups = rec.candidateGroups;
      _recommendation = rec;
      if (!_userPickedGroup) {
        _selectedGroup = (!_isBatchCommand && rec.isConfident)
            ? rec.recommendedGroup
            : null;
      }
    });

    if (!_isBatchCommand && !rec.isConfident) {
      try {
        final raw = widget.detection.rawText.trim();
        String resolveInput = raw;
        if (raw.startsWith('http://') || raw.startsWith('https://')) {
          final inspected = await RuleRepoAutoRegistrar.inspectUrlAsRepoIndex(raw);
          if (inspected.repo != null) {
            final repo = inspected.repo!;
            final reg = await RuleRepoAutoRegistrar.registerOrActivate(
              url: repo.url,
              name: repo.name,
              description: repo.description,
            );
            RuleImportService.changeNotifier.notifyRuleChanged();
            if (!mounted) return;
            Navigator.of(context).pop(
              RuleImportResult(
                success: true,
                rules: const [],
                message: '已识别规则仓库「${reg.source.name}」并自动添加到规则仓库源',
              ),
            );
            return;
          }
          if (inspected.fetchedText != null && inspected.fetchedText!.isNotEmpty) {
            resolveInput = inspected.fetchedText!;
          }
        }
        final resolved = await RuleImportService.instance.resolveRulesFromText(resolveInput);
        if (!mounted || resolved.isEmpty) return;
        rec = RuleGroupRecommender.recommendForBatch(
          resolved,
          availableGroups: groups,
          existingRules: existing,
        );
        setState(() {
          _displayTitle = resolved.length == 1
              ? resolved.first.title
              : '${resolved.first.title} 等 ${resolved.length} 个小程序';
          _availableGroups = rec.candidateGroups;
          _recommendation = rec;
          if (!_userPickedGroup) {
            _selectedGroup = resolved.length > 1 ? null : rec.recommendedGroup;
          }
        });
      } catch (_) {}
    }
  }

  Future<void> _doImport() async {
    setState(() {
      _isImporting = true;
      _errorMsg = null;
    });

    try {
      final res = await RuleImportService.instance.parseAndImport(
        widget.detection.rawText,
        targetGroup: _isInterfaceCommand ? null : _selectedGroup,
        useAutoGroupRecommendation: !_isInterfaceCommand && _selectedGroup == null,
        activateImported: false,
      );
      if (!mounted) return;

      if (res.success) {
        Navigator.of(context).pop(res);
      } else {
        setState(() {
          _isImporting = false;
          _errorMsg = res.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isImporting = false;
        _errorMsg = '解析导入异常: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.teal.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.cloud_download_rounded, color: Colors.teal, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text('检测到规则口令', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.teal.withOpacity(0.1),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.teal.withOpacity(0.3), width: 0.8),
            ),
            child: Text(
              widget.detection.kindBadge,
              style: const TextStyle(fontSize: 11, color: Colors.teal, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Text('确认分组后导入本地规则库（不会自动跳转）：', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withOpacity(0.04) : Colors.black.withOpacity(0.03),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.dividerColor.withOpacity(0.1)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.apps_rounded, size: 16, color: Colors.teal),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _displayTitle,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (_isBatchCommand)
                      ...(_unitTitles.take(4).map((t) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              '• $t',
                              style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          )))
                    else
                      Text(
                        widget.detection.rawText,
                        style: TextStyle(fontSize: 11, color: theme.hintColor, height: 1.3),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (_unitTitles.length > 4)
                      Text(
                        '… 等共 ${_unitTitles.length} 个口令将一同解析导入',
                        style: TextStyle(fontSize: 11, color: theme.colorScheme.primary),
                      ),
                  ],
                ),
              ),
              if (!_isInterfaceCommand) ...[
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
              if (_errorMsg != null) ...[
                const SizedBox(height: 10),
                Text('⚠️ $_errorMsg', style: const TextStyle(fontSize: 12, color: Colors.redAccent)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isImporting ? null : () => Navigator.of(context).pop(null),
          child: Text('忽略', style: TextStyle(color: theme.hintColor)),
        ),
        FilledButton.icon(
          onPressed: _isImporting ? null : _doImport,
          icon: _isImporting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.download_rounded, size: 16),
          label: Text(_isImporting ? '正在解析...' : '立即导入'),
          style: FilledButton.styleFrom(
            backgroundColor: Colors.teal,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          ),
        ),
      ],
    );
  }
}
