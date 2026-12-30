import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/host_slot_context_hub.dart';
import '../../core/kernel/slot_shortcut_codec.dart';
import '../../core/together/together_room_service.dart';
import 'kernel_slot_action_runner.dart';
import 'slot_icon_view.dart';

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

  static IconData resolveSlotIcon(String? name) => resolveExtendedSlotIcon(name);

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
          'host': HostSlotContextHub.instance.buildHostSnapshot(),
          ...evalContext,
        };
        final items = registry.extensions.resolveSlot(slotName, evalContext: mergedCtx);
        if (items.isEmpty) return const SizedBox.shrink();
        final color = foregroundColor ?? Theme.of(context).iconTheme.color ?? Colors.white;
        void invoke(ContributedSlotDescriptor slot) =>
            (onInvokeSlot ?? (s) => runKernelSlotActions(context, s, readOnlyContext: mergedCtx)).call(slot);

        if (itemBuilder != null) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in items)
                itemBuilder!(
                  context,
                  item,
                  resolveSlotIcon(registry.extensions.effectiveIconOf(item)),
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
                    final effIcon = registry.extensions.effectiveIconOf(item);
                    final sc = registry.extensions.effectiveShortcutOf(
                      item.uniqueKey,
                      authorDefault: item.shortcut,
                    );
                    return ListTile(
                      key: ValueKey('kernel_slot_${item.uniqueKey}'),
                      contentPadding: EdgeInsets.zero,
                      leading: SlotIconView(icon: effIcon, size: 20),
                      title: Text(
                        label.isNotEmpty ? label : item.id,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (sc != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Text(sc, style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
                            ),
                          const Icon(Icons.chevron_right, size: 20),
                        ],
                      ),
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
                  final effIcon = registry.extensions.effectiveIconOf(item);
                  final sc = registry.extensions.effectiveShortcutOf(
                    item.uniqueKey,
                    authorDefault: item.shortcut,
                  );
                  final tip = SlotShortcutCodec.formatWithShortcut(
                    label.isNotEmpty ? label : item.id,
                    sc,
                  );
                  return (!compactIconOnly && label.isNotEmpty)
                      ? Tooltip(
                          message: sc != null ? tip : '',
                          child: TextButton.icon(
                            key: ValueKey('kernel_slot_${item.uniqueKey}'),
                            style: TextButton.styleFrom(
                              foregroundColor: color,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: SlotIconView(icon: effIcon, size: 16, color: color),
                            label: Text(label, style: const TextStyle(fontSize: 12)),
                            onPressed: () => invoke(item),
                          ),
                        )
                      : IconButton(
                          key: ValueKey('kernel_slot_${item.uniqueKey}'),
                          icon: SlotIconView(icon: effIcon, color: color, size: 20),
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(),
                          tooltip: tip,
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
