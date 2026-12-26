export 'data_bootstrap_wizard_action_bar.dart' show WizardBottomActionBar;
export 'data_bootstrap_wizard_step_header.dart'
    show WizardStepDescriptor, WizardStepHeader;

import 'package:flutter/material.dart';

import '../../core/bootstrap/data_bootstrap_models.dart';

/// 单个初始化数据板块卡片（支持默认选中、单步卸载、进度展示与美化条目卡片）
class BootstrapDomainStepCard extends StatelessWidget {
  const BootstrapDomainStepCard({
    super.key,
    required this.section,
    required this.items,
    required this.selectedIds,
    this.alreadySatisfiedIds = const <String>{},
    this.headerBanner,
    required this.checkpointFor,
    required this.isRunning,
    required this.onToggleItem,
    required this.onToggleAll,
    required this.onUninstallItem,
    required this.onUninstallDomain,
  });

  final BootstrapSectionMeta section;
  final List<BootstrapCatalogItem> items;
  final Set<String> selectedIds;
  final Set<String> alreadySatisfiedIds;
  final Widget? headerBanner;
  final BootstrapItemCheckpoint? Function(String itemId) checkpointFor;
  final bool isRunning;
  final void Function(String itemId, bool selected) onToggleItem;
  final void Function(bool selectAll, Iterable<BootstrapCatalogItem> selectable)
      onToggleAll;
  final ValueChanged<String> onUninstallItem;
  final VoidCallback onUninstallDomain;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hasDone = items.any(
        (it) => checkpointFor(it.id)?.status == BootstrapTaskStatus.completed);
    final selectable = items.where(
        (it) => checkpointFor(it.id)?.status != BootstrapTaskStatus.completed);
    final allPicked = selectable.isNotEmpty &&
        selectable.every((it) => selectedIds.contains(it.id));

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withOpacity(0.65)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(_iconFor(section.domain),
                      size: 20, color: cs.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(section.title,
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      if (section.subtitle.isNotEmpty)
                        Text(section.subtitle,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant)),
                    ],
                  ),
                ),
              ],
            ),
            if ((selectable.isNotEmpty || hasDone) && !isRunning)
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 4,
                  children: [
                    if (selectable.isNotEmpty)
                      TextButton.icon(
                        onPressed: () => onToggleAll(!allPicked, selectable),
                        icon: Icon(
                            allPicked
                                ? Icons.deselect_rounded
                                : Icons.select_all_rounded,
                            size: 16),
                        label: Text(allPicked ? '取消全选' : '全选'),
                        style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact),
                      ),
                    if (hasDone)
                      TextButton.icon(
                        onPressed: onUninstallDomain,
                        icon: Icon(Icons.delete_outline_rounded,
                            size: 16, color: cs.error),
                        label: Text('卸载本板块', style: TextStyle(color: cs.error)),
                        style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact),
                      ),
                  ],
                ),
              ),
            const Divider(height: 18),
            if (headerBanner != null) headerBanner!,
            if (items.isEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '当前规则仓库暂未配置该板块条目，可直接点击「下一步」或「跳过本步」。',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else
              for (final item in items) _buildItemTile(theme, cs, item),
          ],
        ),
      ),
    );
  }

  Widget _buildItemTile(
      ThemeData theme, ColorScheme cs, BootstrapCatalogItem item) {
    final cp = checkpointFor(item.id);
    final status = cp?.status;
    final isDone = status == BootstrapTaskStatus.completed;
    final isBusy = status == BootstrapTaskStatus.downloading ||
        status == BootstrapTaskStatus.installing;
    final selected = isDone || selectedIds.contains(item.id);
    final ratio = (cp != null && cp.totalBytes > 0)
        ? (cp.progressBytes / cp.totalBytes).clamp(0.0, 1.0)
        : null;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: isDone
            ? cs.tertiary.withOpacity(0.07)
            : (selected
                ? cs.primary.withOpacity(0.06)
                : cs.surfaceContainerLowest),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: isDone
              ? cs.tertiary.withOpacity(0.28)
              : (selected
                  ? cs.primary.withOpacity(0.25)
                  : cs.outlineVariant.withOpacity(0.5)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: selected,
            onChanged: isDone || isBusy || isRunning
                ? null
                : (v) => onToggleItem(item.id, v == true),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(item.title,
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                    if (isDone)
                      _pill('已完成', cs.tertiary)
                    else if (alreadySatisfiedIds.contains(item.id))
                      _pill('本机已具备', cs.secondary)
                    else if (item.recommended)
                      _pill('推荐', cs.primary),
                  ],
                ),
                if (item.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(item.description,
                      style:
                          TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ],
                if (status != null) ...[
                  const SizedBox(height: 5),
                  if (isBusy)
                    LinearProgressIndicator(value: ratio, minHeight: 3.5),
                  Text(
                    cp!.errorMessage.isNotEmpty
                        ? '${status.label}: ${cp.errorMessage}'
                        : status.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: status == BootstrapTaskStatus.failed
                          ? cs.error
                          : (isDone ? cs.tertiary : cs.primary),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (isDone)
            TextButton(
              onPressed: isRunning ? null : () => onUninstallItem(item.id),
              child:
                  Text('卸载', style: TextStyle(color: cs.error, fontSize: 12)),
            ),
        ],
      ),
    );
  }

  IconData _iconFor(BootstrapDomain d) => switch (d) {
        BootstrapDomain.runtimeEnv => Icons.settings_suggest_rounded,
        BootstrapDomain.tvbox => Icons.live_tv_rounded,
        BootstrapDomain.catvod => Icons.pets_rounded,
        BootstrapDomain.python => Icons.code_rounded,
        BootstrapDomain.hiker => Icons.bolt_rounded,
      };

  Widget _pill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 10.5, color: color, fontWeight: FontWeight.w600)),
      );
}
