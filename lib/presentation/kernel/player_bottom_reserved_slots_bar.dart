import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/custom_slot_models.dart';
import '../../core/kernel/host_slot_context_hub.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../core/kernel/slot_shortcut_codec.dart';
import 'domain_custom_slots_host.dart';
import 'kernel_slot_action_runner.dart';
import 'player_panel_controller.dart';
import 'slot_icon_view.dart';

/// 播放器底部 / 音频快捷栏 4 个预留插槽条（未挂载时占用 `0px`，挂载后自动显现）
class PlayerBottomReservedSlotsBar extends StatelessWidget {
  final String mediaType;
  final Color iconColor;

  const PlayerBottomReservedSlotsBar({
    super.key,
    this.mediaType = 'video',
    this.iconColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final ctx = <String, dynamic>{'mediaType': mediaType};
    final allowSide = mediaType != 'audio';
    final listenable = Listenable.merge([
      ContributionRegistry.instance,
      UserCustomSlotStore.instance,
    ]);
    return AnimatedBuilder(
      animation: listenable,
      builder: (context, _) {
        final ext = ContributionRegistry.instance.extensions;
        final seen = <String>{};
        final items = <ContributedSlotDescriptor>[];
        for (final slotName in kPlayerBottomReservedSlots) {
          final found = ext.resolveSlot(slotName, evalContext: ctx);
          if (found.isNotEmpty && seen.add(found.first.uniqueKey)) {
            items.add(found.first);
          }
        }
        if (mediaType == 'audio') {
          for (final desc in resolveEnabledDomainCustomMounts(
            CustomSlotDomainKey.audioPlayer,
            evalContext: ctx,
          )) {
            if (seen.add(desc.uniqueKey)) items.add(desc);
          }
        }
        if (items.isEmpty) return const SizedBox.shrink();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final desc in items)
              IconButton(
                key: ValueKey('bottom_slot_${desc.uniqueKey}'),
                icon: SlotIconView(
                  icon: ext.effectiveIconOf(desc),
                  color: iconColor,
                  size: 20,
                ),
                tooltip: SlotShortcutCodec.formatWithShortcut(
                  desc.label.isNotEmpty ? desc.label : desc.providerId,
                  ext.effectiveShortcutOf(desc.uniqueKey, authorDefault: desc.shortcut),
                ),
                padding: const EdgeInsets.all(6),
                constraints: const BoxConstraints(),
                onPressed: () {
                  final rc = {
                    ...ctx,
                    'host': HostSlotContextHub.instance.buildHostSnapshot(),
                  };
                  final isDirectAction =
                      SlotPresentation.fromKey(desc.presentation) == SlotPresentation.directAction;
                  final isActionOnly = isDirectAction ||
                      (SlotCarrier.fromKey(desc.carrier) == SlotCarrier.action &&
                          !(desc.entryPage?.trim().isNotEmpty ?? false));
                  if (isActionOnly) {
                    runKernelSlotActions(context, desc, readOnlyContext: rc);
                  } else {
                    PlayerSlotPresentationController.instance.openSlot(
                      context,
                      desc,
                      readOnlyContext: rc,
                      allowSidePanel: allowSide,
                    );
                  }
                },
              ),
            const SizedBox(width: 4),
          ],
        );
      },
    );
  }
}
