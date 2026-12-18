import 'package:flutter/material.dart';

import '../../core/bootstrap/data_bootstrap_models.dart';

/// 向导顶部运行中/断点恢复提示条
class WizardStatusBanner extends StatelessWidget {
  const WizardStatusBanner({
    super.key,
    required this.isRunning,
    required this.hasResumableSession,
    required this.state,
    required this.onPause,
    required this.onResume,
  });

  final bool isRunning;
  final bool hasResumableSession;
  final BootstrapSessionState state;
  final VoidCallback onPause;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (isRunning) {
      return Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.primaryContainer.withOpacity(0.45),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '正在按步骤初始化 (${state.completedCount} / ${state.totalCount} 项已完成)...',
                style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(onPressed: onPause, child: const Text('暂停')),
          ],
        ),
      );
    }
    if (hasResumableSession) {
      return Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: cs.tertiaryContainer.withOpacity(0.45),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(Icons.pause_circle_outline_rounded, size: 18, color: cs.tertiary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '检测到上次断点任务（已完成 ${state.completedCount}/${state.totalCount} 项），可继续恢复',
                style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            FilledButton.tonal(onPressed: onResume, child: const Text('断点继续')),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// 清单加载失败兜底视图（含重试与添加规则仓库入口）
class WizardCatalogErrorView extends StatelessWidget {
  const WizardCatalogErrorView({
    super.key,
    required this.errorText,
    required this.onRetry,
    required this.onAddSource,
  });

  final String errorText;
  final VoidCallback onRetry;
  final VoidCallback onAddSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 42, color: cs.error),
            const SizedBox(height: 12),
            Text(errorText, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('重新拉取仓库清单'),
                ),
                OutlinedButton.icon(
                  onPressed: onAddSource,
                  icon: const Icon(Icons.source_outlined, size: 16),
                  label: const Text('添加规则仓库'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
