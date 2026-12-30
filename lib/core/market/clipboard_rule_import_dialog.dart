part of 'rule_clipboard_detector.dart';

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
        onImportConflict: (conflict) => RuleImportConflictDialog.show(context, conflict),
      );
      if (!mounted) return;
      if (res.cancelled) {
        setState(() => _isImporting = false);
        return;
      }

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
