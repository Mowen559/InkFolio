import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';

/// 墨海命名插槽通用宿主渲染组件（零外部贡献时渲染 SizedBox.shrink，不扰动现有 UI）
class KernelSlotBar extends StatelessWidget {
  final String slotName;
  final Map<String, dynamic> evalContext;
  final void Function(ContributedSlotDescriptor slot)? onInvokeSlot;
  final Color? foregroundColor;

  const KernelSlotBar({
    super.key,
    required this.slotName,
    this.evalContext = const {},
    this.onInvokeSlot,
    this.foregroundColor,
  });

  static IconData _resolveIcon(String? name) {
    switch (name) {
      case 'file-text':
      case 'description':
        return Icons.description_outlined;
      case 'sparkles':
      case 'auto_awesome':
        return Icons.auto_awesome_outlined;
      case 'subtitles':
        return Icons.subtitles_outlined;
      case 'tune':
        return Icons.tune_rounded;
      case 'play':
        return Icons.play_arrow_rounded;
      default:
        return Icons.extension_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final registry = ContributionRegistry.instance;
    return AnimatedBuilder(
      animation: registry,
      builder: (context, _) {
        final items = registry.extensions.resolveSlot(slotName, evalContext: evalContext);
        if (items.isEmpty) return const SizedBox.shrink();
        final color = foregroundColor ?? Theme.of(context).iconTheme.color ?? Colors.white;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in items)
              item.label.isNotEmpty
                  ? TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: color,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: Icon(_resolveIcon(item.icon), size: 16),
                      label: Text(item.label, style: const TextStyle(fontSize: 12)),
                      onPressed: () => onInvokeSlot?.call(item),
                    )
                  : IconButton(
                      icon: Icon(_resolveIcon(item.icon), color: color, size: 20),
                      tooltip: item.id,
                      onPressed: () => onInvokeSlot?.call(item),
                    ),
          ],
        );
      },
    );
  }
}
