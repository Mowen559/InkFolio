import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/together/together_room_service.dart';
import 'kernel_slot_action_runner.dart';

enum KernelSlotBarLayout { inline, listTile }

typedef KernelSlotItemBuilder = Widget Function(
  BuildContext context,
  ContributedSlotDescriptor slot,
  IconData icon,
  VoidCallback onTap,
);

/// 墨海命名插槽通用宿主渲染组件（零外部贡献时渲染 SizedBox.shrink，不扰动现有 UI）
class KernelSlotBar extends StatelessWidget {
  final String slotName;
  final Map<String, dynamic> evalContext;
  final void Function(ContributedSlotDescriptor slot)? onInvokeSlot;
  final Color? foregroundColor;
  final bool compactIconOnly;
  final KernelSlotBarLayout layout;
  final KernelSlotItemBuilder? itemBuilder;

  const KernelSlotBar({
    super.key,
    required this.slotName,
    this.evalContext = const {},
    this.onInvokeSlot,
    this.foregroundColor,
    this.compactIconOnly = false,
    this.layout = KernelSlotBarLayout.inline,
    this.itemBuilder,
  });

  static IconData resolveSlotIcon(String? name) {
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
      case 'groups':
      case 'group':
      case 'cast':
      case 'together':
        return Icons.groups_2_outlined;
      case 'live_tv':
      case 'tv':
        return Icons.live_tv_rounded;
      case 'headphones':
      case 'headset':
        return Icons.headphones_rounded;
      case 'public':
        return Icons.public_rounded;
      default:
        return Icons.extension_outlined;
    }
  }

  static String resolveLabel(String rawLabel, Map<String, dynamic> ctx) {
    if (!rawLabel.contains(r'${')) return rawLabel;
    return rawLabel.replaceAllMapped(RegExp(r'\$\{([a-zA-Z0-9_.]+)\}'), (m) {
      dynamic cur = ctx;
      for (final seg in m.group(1)!.split('.')) {
        cur = cur is Map ? cur[seg] : null;
      }
      return cur == null ? '' : '$cur';
    });
  }

  @override
  Widget build(BuildContext context) {
    final registry = ContributionRegistry.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([registry, TogetherRoomService.instance]),
      builder: (context, _) {
        final mergedCtx = <String, dynamic>{
          'room': TogetherRoomService.instance.toSnapshotMap(),
          ...evalContext,
        };
        final items = registry.extensions.resolveSlot(slotName, evalContext: mergedCtx);
        if (items.isEmpty) return const SizedBox.shrink();
        final color = foregroundColor ?? Theme.of(context).iconTheme.color ?? Colors.white;
        void invoke(ContributedSlotDescriptor slot) =>
            (onInvokeSlot ?? (s) => runKernelSlotActions(context, s)).call(slot);

        if (itemBuilder != null) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in items)
                itemBuilder!(
                  context,
                  item,
                  resolveSlotIcon(item.icon),
                  () => invoke(item),
                ),
            ],
          );
        }
        if (layout == KernelSlotBarLayout.listTile) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in items)
                Builder(
                  builder: (_) {
                    final label = resolveLabel(item.label, mergedCtx);
                    return ListTile(
                      key: ValueKey('kernel_slot_${item.uniqueKey}'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(resolveSlotIcon(item.icon)),
                      title: Text(
                        label.isNotEmpty ? label : item.id,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => invoke(item),
                    );
                  },
                ),
            ],
          );
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in items)
              Builder(
                builder: (_) {
                  final label = resolveLabel(item.label, mergedCtx);
                  return (!compactIconOnly && label.isNotEmpty)
                      ? TextButton.icon(
                          key: ValueKey('kernel_slot_${item.uniqueKey}'),
                          style: TextButton.styleFrom(
                            foregroundColor: color,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: Icon(resolveSlotIcon(item.icon), size: 16),
                          label: Text(label, style: const TextStyle(fontSize: 12)),
                          onPressed: () => invoke(item),
                        )
                      : IconButton(
                          key: ValueKey('kernel_slot_${item.uniqueKey}'),
                          icon: Icon(resolveSlotIcon(item.icon), color: color, size: 20),
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(),
                          tooltip: label.isNotEmpty ? label : item.id,
                          onPressed: () => invoke(item),
                        );
                },
              ),
          ],
        );
      },
    );
  }
}
