import 'package:flutter/material.dart';
import '../../core/bootstrap/subscription_component_dependency.dart';

/// 引导步骤顶部缺失依赖组件警示条（支持一键跳转能力底座或原地安装）
class BootstrapMissingDependencyBanner extends StatelessWidget {
  const BootstrapMissingDependencyBanner({
    super.key,
    required this.dependency,
    required this.onGoToCapabilityStep,
    this.isBusy = false,
  });

  final ComponentDependencySpec dependency;
  final VoidCallback onGoToCapabilityStep;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.errorContainer.withOpacity(0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.error.withOpacity(0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.extension_off_rounded, size: 20, color: cs.error),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '缺少依赖组件：${dependency.displayName}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: cs.onErrorContainer,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '需先安装 ${dependency.appId} 后才能正常导入本步订阅源。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onErrorContainer.withOpacity(0.88),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  key: const ValueKey('bootstrap_goto_capability_btn'),
                  onPressed: isBusy ? null : onGoToCapabilityStep,
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: const Text('前往能力底座安装'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
