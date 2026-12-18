import 'package:flutter/material.dart';

import '../../core/bootstrap/data_bootstrap_models.dart';

/// 单步向导步骤元信息（对应五域之一或末尾的「规则仓库能力底座」步骤）
class WizardStepDescriptor {
  final String keyId;
  final String title;
  final String shortTitle;
  final String subtitle;
  final BootstrapDomain? domain;
  final BootstrapSectionMeta? sectionMeta;
  final bool isCompleted;

  const WizardStepDescriptor({
    required this.keyId,
    required this.title,
    required this.shortTitle,
    required this.subtitle,
    this.domain,
    this.sectionMeta,
    this.isCompleted = false,
  });

  bool get isCapabilityStep => domain == null;
}

/// 当前步骤摘要；所有步骤通过列表面板进入，避免窄屏横向拥挤。
class WizardStepHeader extends StatelessWidget {
  const WizardStepHeader({
    super.key,
    required this.steps,
    required this.currentIndex,
    required this.onSelectStep,
  });

  final List<WizardStepDescriptor> steps;
  final int currentIndex;
  final ValueChanged<int> onSelectStep;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant.withOpacity(0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSummary(theme, cs),
          const SizedBox(height: 12),
          _buildProgress(cs),
          const SizedBox(height: 7),
          _buildStepActions(context, theme, cs),
        ],
      ),
    );
  }

  Widget _buildSummary(ThemeData theme, ColorScheme cs) => Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withOpacity(0.72),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '第 ${currentIndex + 1} 步',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: cs.onPrimaryContainer),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              steps[currentIndex].title,
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );

  Widget _buildProgress(ColorScheme cs) => ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: LinearProgressIndicator(
          value: steps.isEmpty ? 0 : (currentIndex + 1) / steps.length,
          minHeight: 4,
          backgroundColor: cs.surfaceContainerHighest,
        ),
      );

  Widget _buildStepActions(
          BuildContext context, ThemeData theme, ColorScheme cs) =>
      Row(
        children: [
          Expanded(
            child: Text(
              '共 ${steps.length} 步 · 可随时切换',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          TextButton.icon(
            onPressed: () => _showStepPicker(context),
            icon: const Icon(Icons.list_alt_rounded, size: 17),
            label: const Text('选择步骤'),
            style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6)),
          ),
        ],
      );

  Future<void> _showStepPicker(BuildContext context) async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _buildStepPicker(sheetContext),
    );
    if (selected != null) onSelectStep(selected);
  }

  Widget _buildStepPicker(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.68;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Expanded(
                        child: Text('选择步骤',
                            style: theme.textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700))),
                    Text('${currentIndex + 1} / ${steps.length}',
                        style: theme.textTheme.labelLarge
                            ?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: steps.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                  itemBuilder: (context, index) =>
                      _stepPickerTile(context, index, cs),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepPickerTile(BuildContext context, int index, ColorScheme cs) {
    final step = steps[index];
    final isCurrent = index == currentIndex;
    return ListTile(
      key: ValueKey('wizard_step_pill_${step.keyId}'),
      selected: isCurrent,
      selectedTileColor: cs.primaryContainer.withOpacity(0.52),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: CircleAvatar(
        radius: 15,
        backgroundColor: isCurrent ? cs.primary : cs.surfaceContainerHighest,
        foregroundColor: isCurrent ? cs.onPrimary : cs.onSurfaceVariant,
        child: step.isCompleted && !isCurrent
            ? const Icon(Icons.check_rounded, size: 17)
            : Text('${index + 1}',
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      ),
      title:
          Text(step.shortTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: isCurrent
          ? Text('当前',
              style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600))
          : null,
      onTap: () => Navigator.of(context).pop(index),
    );
  }
}
