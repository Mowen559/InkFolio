import 'package:flutter/material.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/slot_registry.dart';
import 'slot_carrier_host.dart';

/// 供任意 DeepPage DSL 小程序声明与消费命名插槽的通用组件（`ExtensionSlot`）
class DslExtensionSlotWidget extends StatelessWidget {
  final String hostAppId;
  final Map<String, dynamic> props;
  final VoidCallback? onPlaceholderTap;

  const DslExtensionSlotWidget({
    super.key,
    required this.hostAppId,
    required this.props,
    this.onPlaceholderTap,
  });

  String resolveSlotName() {
    final rawSlot = '${props['slot'] ?? ''}'.trim();
    final scope = '${props['scope'] ?? 'app'}'.trim().toLowerCase();
    if (scope == 'host' || rawSlot.startsWith('app:')) return rawSlot;
    return SlotAndExtensionRegistry.scopedSlotName(hostAppId, rawSlot);
  }

  @override
  Widget build(BuildContext context) {
    final slotName = resolveSlotName();
    if (slotName.isEmpty ||
        (!ContributionRegistry.instance.extensions.acceptsSlotName(slotName) &&
            !SlotAndExtensionRegistry.isValidSlotName(slotName))) {
      return const SizedBox.shrink();
    }

    final layout = '${props['layout'] ?? 'column'}'.trim().toLowerCase();
    final emptyFallback = '${props['emptyFallback'] ?? 'hide'}'.trim().toLowerCase();
    final maxItems = int.tryParse('${props['maxItems'] ?? 0}') ?? 0;
    final rawCtx = props['context'];
    final readOnlyCtx = rawCtx is Map ? Map<String, dynamic>.from(rawCtx) : const <String, dynamic>{};

    return AnimatedBuilder(
      animation: ContributionRegistry.instance,
      builder: (context, _) {
        var items = ContributionRegistry.instance.extensions.resolveSlot(
          slotName,
          evalContext: readOnlyCtx,
        );
        if (maxItems > 0 && items.length > maxItems) {
          items = items.take(maxItems).toList();
        }
        if (items.isEmpty) {
          if (emptyFallback != 'placeholder') return const SizedBox.shrink();
          return OutlinedButton.icon(
            icon: const Icon(Icons.extension_outlined, size: 16),
            label: const Text('添加扩展插槽'),
            onPressed: onPlaceholderTap,
          );
        }

        final children = items
            .map((desc) => SlotCarrierHost(
                  descriptor: desc,
                  readOnlyContext: readOnlyCtx,
                ))
            .toList();

        return switch (layout) {
          'single' => children.first,
          'row' => Wrap(spacing: 8, runSpacing: 8, children: children),
          'grid' => LayoutBuilder(
              builder: (_, box) {
                final cols = box.maxWidth >= 600 ? 2 : 1;
                final w = (box.maxWidth - (cols - 1) * 10) / cols;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: children.map((c) => SizedBox(width: w, child: c)).toList(),
                );
              },
            ),
          _ => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  children[i],
                ],
              ],
            ),
        };
      },
    );
  }
}
