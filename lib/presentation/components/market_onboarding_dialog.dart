import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/market/market_service.dart';
import '../../core/market/user_rule_repo_bootstrap_service.dart';

/// 规则仓库分步引导条目分类顺序：影视 → 短剧 → 漫画 → 小说 → 音乐 → 听书 → 工具 → 能力底座 → 其他非空分类
const List<String> kOnboardingCategoryOrder = ['影视', '短剧', '漫画', '小说', '音乐', '听书', '工具', '能力底座'];

typedef OnboardingCategoryStep = ({String label, List<MarketRuleItem> items});

/// 应用市场式新用户分步分类规则仓库安装引导弹窗
class MarketOnboardingDialog extends StatefulWidget {
  final List<MarketRuleItem> candidates;
  final Set<String> installedTitles;

  const MarketOnboardingDialog({
    super.key,
    required this.candidates,
    this.installedTitles = const {},
  });

  static bool _isPrompting = false;

  /// 将规则原始/归一化分类映射为引导向导展示分类名（区分短剧/影视与听书/音乐）
  static String resolveStepCategory(MarketRuleItem item) {
    final raw = item.rawCategory.trim().toLowerCase();
    final cat = item.category.trim().toLowerCase();
    if (raw == 'short_drama' || raw == 'short-drama' || raw == 'drama' || raw == 'duanju' || cat == '短剧') {
      return '短剧';
    }
    if (raw == 'video' || cat == '影视') return '影视';
    if (raw == 'comic' || cat == '漫画') return '漫画';
    if (raw == 'novel' || raw == 'book' || raw == 'read' || cat == '小说') return '小说';
    if (raw == 'audiobook' || raw == 'tingshu' || cat == '听书') return '听书';
    if (raw == 'audio' && RegExp(r'听书|有声|评书|相声').hasMatch(item.title)) return '听书';
    if (raw == 'audio' || raw == 'music' || cat == '音频' || cat == '音乐') return '音乐';
    if (raw == 'tool' || cat == '工具') return '工具';
    if (raw == 'capability' || raw == 'capability-base' || cat == '能力底座') return '能力底座';
    if (raw == 'crawler' || cat == '采集') return '采集';
    return item.category.trim().isNotEmpty ? item.category.trim() : '其他';
  }

  /// 按「影视 → 短剧 → 漫画 → 小说 → 音乐 → 听书 → 工具 → 其他」拆分非空分类步骤，每步内按 核心 → 推荐 → 标准 排序
  static List<OnboardingCategoryStep> buildCategorySteps(List<MarketRuleItem> candidates) {
    final grouped = <String, List<MarketRuleItem>>{};
    for (final item in candidates) {
      grouped.putIfAbsent(resolveStepCategory(item), () => []).add(item);
    }
    int tierRank(MarketRuleItem r) => r.isCoreRecommended ? 0 : (r.isOptionalRecommended ? 1 : 2);
    for (final list in grouped.values) {
      list.sort((a, b) {
        final tr = tierRank(a).compareTo(tierRank(b));
        return tr != 0 ? tr : a.sortOrder.compareTo(b.sortOrder);
      });
    }
    final steps = <OnboardingCategoryStep>[];
    for (final label in kOnboardingCategoryOrder) {
      final list = grouped.remove(label);
      if (list != null && list.isNotEmpty) steps.add((label: label, items: list));
    }
    final extraKeys = grouped.keys.toList()..sort();
    for (final key in extraKeys) {
      final list = grouped[key]!;
      if (list.isNotEmpty) steps.add((label: key, items: list));
    }
    return steps;
  }

  /// 检查服务端绑定仓库并按需展示分步分类规则引导弹窗
  static Future<void> runIfNeeded(
    BuildContext context, {
    VoidCallback? onInstalled,
  }) async {
    if (_isPrompting || !CloudAuthService.instance.isLoggedIn) return;
    _isPrompting = true;
    try {
      final prep = await UserRuleRepoBootstrapService.instance.prepareOnboardingIfNeeded();
      if (!context.mounted || prep.candidates.isEmpty) return;
      final installedMap = await MarketService.instance.getInstalledRuleMap();
      final pending = UserRuleRepoBootstrapService.filterInstallable(prep.candidates, installedMap);
      if (!context.mounted) return;
      if (pending.isEmpty) {
        await UserRuleRepoBootstrapService.instance.markOnboardingCompleted(CloudAuthService.instance.userId);
        return;
      }
      final didInstall = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => MarketOnboardingDialog(
          candidates: pending,
          installedTitles: installedMap.keys.toSet(),
        ),
      );
      await UserRuleRepoBootstrapService.instance.markOnboardingCompleted(CloudAuthService.instance.userId);
      if (didInstall == true) onInstalled?.call();
    } catch (e) {
      debugPrint('[MarketOnboarding] 引导执行异常: $e');
    } finally {
      _isPrompting = false;
    }
  }

  @override
  State<MarketOnboardingDialog> createState() => _MarketOnboardingDialogState();
}

class _MarketOnboardingDialogState extends State<MarketOnboardingDialog> {
  late final List<OnboardingCategoryStep> _steps = MarketOnboardingDialog.buildCategorySteps(widget.candidates);
  late final Set<String> _selectedIds = {
    for (final item in widget.candidates)
      if ((item.isCoreRecommended || item.isOptionalRecommended) && !widget.installedTitles.contains(item.title)) item.id,
  };
  late final Set<String> _installedIds = {
    for (final item in widget.candidates)
      if (widget.installedTitles.contains(item.title)) item.id,
  };
  final ScrollController _listScrollCtrl = ScrollController();
  int _stepIndex = 0;
  bool _installing = false;
  int _doneCount = 0;
  int _totalCount = 0;
  int _installedTotal = 0;

  @override
  void dispose() {
    _listScrollCtrl.dispose();
    super.dispose();
  }

  void _goToStep(int index) {
    setState(() => _stepIndex = index);
    if (_listScrollCtrl.hasClients) _listScrollCtrl.jumpTo(0);
  }

  OnboardingCategoryStep? get _currentStep =>
      (_stepIndex >= 0 && _stepIndex < _steps.length) ? _steps[_stepIndex] : null;
  bool get _isLastStep => _stepIndex >= _steps.length - 1;

  List<MarketRuleItem> _pendingSelectedInCurrentStep() {
    final step = _currentStep;
    if (step == null) return const [];
    return step.items.where((c) => _selectedIds.contains(c.id) && !_installedIds.contains(c.id)).toList();
  }

  void _advanceOrFinish() {
    if (_isLastStep) {
      Navigator.of(context).pop(_installedTotal > 0);
      return;
    }
    _goToStep(_stepIndex + 1);
  }

  void _toggleSelectAllInStep(OnboardingCategoryStep step, bool selectAll) {
    setState(() {
      for (final item in step.items) {
        if (_installedIds.contains(item.id)) continue;
        if (selectAll) {
          _selectedIds.add(item.id);
        } else {
          _selectedIds.remove(item.id);
        }
      }
    });
  }

  Future<void> _handlePrimaryAction() async {
    final targets = _pendingSelectedInCurrentStep();
    if (targets.isEmpty) {
      _advanceOrFinish();
      return;
    }
    final stepLabel = _currentStep?.label ?? '';
    setState(() {
      _installing = true;
      _doneCount = 0;
      _totalCount = targets.length;
    });
    final res = await MarketService.instance.batchUpdateRules(
      targets,
      concurrency: 3,
      onProgress: (done, total) {
        if (mounted) setState(() => _doneCount = done);
      },
    );
    if (!mounted) return;
    if (res.updated > 0) {
      for (final item in targets) {
        _installedIds.add(item.id);
      }
      _installedTotal += res.updated;
    }
    setState(() => _installing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          res.failed == 0
              ? '「$stepLabel」已导入 ${res.updated} 项内容'
              : '「$stepLabel」已导入 ${res.updated} 项，${res.failed} 项可在规则仓库重试',
        ),
      ),
    );
    _advanceOrFinish();
  }

  Widget _buildTierTag(BuildContext context, MarketRuleItem item, bool alreadyInstalled) {
    final cs = Theme.of(context).colorScheme;
    if (alreadyInstalled) {
      return _pill(context, '已安装', Colors.green.withOpacity(0.14), Colors.green.shade700);
    }
    if (item.isCoreRecommended) {
      return _pill(context, '核心', cs.primary.withOpacity(0.14), cs.primary);
    }
    if (item.isOptionalRecommended) {
      return _pill(context, '推荐', cs.secondaryContainer, cs.onSecondaryContainer);
    }
    return const SizedBox.shrink();
  }

  Widget _pill(BuildContext context, String label, Color bg, Color fg) => Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
        child: Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: fg)),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final step = _currentStep;
    if (step == null) {
      return AlertDialog(
        title: const Text('推荐引导'),
        content: const Text('暂无可导入的规则仓库条目'),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('关闭'))],
      );
    }
    final installableCount = step.items.where((e) => !_installedIds.contains(e.id)).length;
    final selectedInStep = _pendingSelectedInCurrentStep();
    final allSelected = installableCount > 0 && selectedInStep.length == installableCount;

    final screenSize = MediaQuery.sizeOf(context);
    final maxDialogHeight = (screenSize.height * 0.72).clamp(280.0, 520.0);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, maxHeight: maxDialogHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: cs.primary, size: 21),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '欢迎使用 · 分类引导导入',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: _installing ? null : () => Navigator.of(context).pop(_installedTotal > 0),
                    child: const Text('跳过全部', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '已为您绑定官方规则仓库，按分类依次选择导入所需内容：',
                style: TextStyle(fontSize: 12, color: theme.hintColor, height: 1.35),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < _steps.length; i++) ...[
                      if (i > 0) Icon(Icons.chevron_right_rounded, size: 15, color: theme.hintColor.withOpacity(0.55)),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: _installing ? null : () => _goToStep(i),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: i == _stepIndex
                                ? cs.primary
                                : (i < _stepIndex ? cs.primary.withOpacity(0.12) : cs.surfaceContainerHighest.withOpacity(0.55)),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${i + 1}.${_steps[i].label}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: i == _stepIndex ? FontWeight.w700 : FontWeight.w500,
                              color: i == _stepIndex ? cs.onPrimary : (i < _stepIndex ? cs.primary : theme.hintColor),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '第 ${_stepIndex + 1}/${_steps.length} 步 · ${step.label} (${step.items.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (installableCount > 0)
                    TextButton(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: _installing ? null : () => _toggleSelectAllInStep(step, !allSelected),
                      child: Text(allSelected ? '取消全选' : '全选本类', style: const TextStyle(fontSize: 12)),
                    ),
                ],
              ),
              const Divider(height: 8),
              Flexible(
                child: Scrollbar(
                  controller: _listScrollCtrl,
                  thumbVisibility: step.items.length > 4,
                  child: ListView.builder(
                    controller: _listScrollCtrl,
                    shrinkWrap: true,
                    primary: false,
                    itemCount: step.items.length,
                    itemBuilder: (_, idx) {
                      final item = step.items[idx];
                      final alreadyInstalled = _installedIds.contains(item.id);
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 2),
                        controlAffinity: ListTileControlAffinity.leading,
                        value: alreadyInstalled || _selectedIds.contains(item.id),
                        onChanged: (_installing || alreadyInstalled)
                            ? null
                            : (checked) => setState(() {
                                  if (checked == true) {
                                    _selectedIds.add(item.id);
                                  } else {
                                    _selectedIds.remove(item.id);
                                  }
                                }),
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                            ),
                            _buildTierTag(context, item, alreadyInstalled),
                          ],
                        ),
                        subtitle: Text(
                          item.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: theme.hintColor),
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (_installing) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(value: _totalCount > 0 ? _doneCount / _totalCount : null),
                const SizedBox(height: 4),
                Text('正在导入「${step.label}」($_doneCount / $_totalCount)...', style: TextStyle(fontSize: 11, color: theme.hintColor)),
              ],
              const SizedBox(height: 10),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 6,
                children: [
                  if (_stepIndex > 0)
                    TextButton(
                      onPressed: _installing ? null : () => _goToStep(_stepIndex - 1),
                      child: const Text('上一步'),
                    ),
                  TextButton(
                    onPressed: _installing ? null : _advanceOrFinish,
                    child: Text(_isLastStep ? '跳过此分类' : '跳过'),
                  ),
                  FilledButton.icon(
                    onPressed: _installing ? null : _handlePrimaryAction,
                    icon: Icon(selectedInStep.isEmpty ? Icons.arrow_forward_rounded : Icons.download_done_rounded, size: 17),
                    label: Text(
                      selectedInStep.isEmpty
                          ? (_isLastStep ? '完成引导' : '下一步')
                          : (_isLastStep ? '安装并完成 (${selectedInStep.length})' : '安装并下一步 (${selectedInStep.length})'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
