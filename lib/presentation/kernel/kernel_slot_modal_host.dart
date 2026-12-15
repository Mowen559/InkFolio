import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../dsl/dsl_sidebar_panel_host.dart';

/// 微内核 `openModal` 就地弹窗宿主：直接在当前播放页之上以紧凑对话框托管外部 DSL 页面，不打断音视频播放
Future<void> showKernelSlotModal(
  BuildContext context, {
  required ContributedSlotDescriptor slot,
  required String title,
  required String entryPage,
}) {
  final modalSlot = ContributedSlotDescriptor(
    id: slot.id,
    providerId: slot.providerId,
    slot: slot.slot,
    label: slot.label,
    icon: slot.icon,
    entryPage: entryPage,
  );
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogCtx) {
      final size = MediaQuery.sizeOf(dialogCtx);
      final maxW = (size.width * 0.92).clamp(280.0, 440.0);
      final maxH = (size.height * 0.84).clamp(320.0, 580.0);
      final theme = Theme.of(dialogCtx);
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: maxW,
          height: maxH,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: theme.dividerColor.withOpacity(0.14)),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('kernel_slot_modal_close_btn'),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(),
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(dialogCtx).pop(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: DslSidebarPanelHost(
                  slot: modalSlot,
                  onCloseSidebar: () => Navigator.of(dialogCtx).pop(),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
