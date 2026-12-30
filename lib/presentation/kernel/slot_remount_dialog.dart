import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/custom_slot_models.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../core/kernel/web_bundle_mount_helper.dart';
import 'slot_management_domains.dart';

/// 调整已导入 WebBundle 或用户挂载项的目标插槽与呈现样式（支持「移动到」或「再挂一份到」）
Future<void> showRemountSlotDialog(
  BuildContext context,
  ContributedSlotDescriptor desc,
) async {
  await UserSlotMountStore.instance.ensureLoaded();
  final existing = UserSlotMountStore.instance.mounts
      .where((m) => m.uniqueKey == desc.uniqueKey)
      .firstOrNull;
  if (existing == null || !context.mounted) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('仅支持调整「独立扩展包」或「用户手动挂载」项的位置')),
      );
    }
    return;
  }

  final allTargets = <(String slotId, String label, SlotManageDomain domain)>[];
  for (final domain in SlotManageDomain.values) {
    if (domain == SlotManageDomain.apps || domain == SlotManageDomain.mediaPipeline) continue;
    for (final def in kSlotDomainDefinitions[domain] ?? const <SlotDefinitionMeta>[]) {
      allTargets.add((def.id, '${domain.label} · ${def.label} (${def.id})', domain));
    }
    for (final cs in UserCustomSlotStore.instance.slotsForDomain(domain.name)) {
      if (cs.enabled) allTargets.add((cs.id, '${domain.label} · ${cs.label}（自定义）', domain));
    }
  }
  final uniqueTargets = <String, (String, String, SlotManageDomain)>{};
  for (final t in allTargets) {
    uniqueTargets.putIfAbsent(t.$1, () => t);
  }
  final targetList = uniqueTargets.values.toList();
  var selectedSlot = uniqueTargets.containsKey(existing.slot) ? existing.slot : targetList.first.$1;
  var selectedPresentation = existing.presentation;
  var customLabel = existing.label;
  var moveMode = true;
  var scopeMedia = (existing.when ?? '').contains("'video'")
      ? 'video'
      : ((existing.when ?? '').contains("'audio'") ? 'audio' : 'all');

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final isPlayer = selectedSlot.startsWith('player.');
        final isSidebar = selectedSlot.startsWith('sidebar.');
        final allowedPresentations = isSidebar
            ? const [SlotPresentation.sidePanel, SlotPresentation.page]
            : const [
                SlotPresentation.danmakuBar,
                SlotPresentation.modal,
                SlotPresentation.sidePanel,
                SlotPresentation.directAction,
              ];
        if (!allowedPresentations.contains(selectedPresentation)) {
          selectedPresentation = allowedPresentations.first;
        }
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Text('调整挂载位置与样式'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('移动到新位置')),
                      ButtonSegment(value: false, label: Text('保留原位并再挂一份')),
                    ],
                    selected: {moveMode},
                    onSelectionChanged: (s) => setState(() => moveMode = s.first),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('remount_dialog_slot_dropdown'),
                    value: selectedSlot,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '目标插槽位置'),
                    items: targetList
                        .map((t) => DropdownMenuItem(value: t.$1, child: Text(t.$2, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        selectedSlot = v;
                        if (v.startsWith('player.bottomBar.')) {
                          selectedPresentation = SlotPresentation.danmakuBar;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: customLabel,
                    decoration: const InputDecoration(labelText: '显示名称'),
                    onChanged: (v) => customLabel = v.trim(),
                  ),
                  if (isPlayer) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: scopeMedia,
                      decoration: const InputDecoration(labelText: '生效场景'),
                      items: const [
                        DropdownMenuItem(value: 'all', child: Text('视频与音频通用')),
                        DropdownMenuItem(value: 'video', child: Text('仅视频播放器')),
                        DropdownMenuItem(value: 'audio', child: Text('仅音频播放器')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => scopeMedia = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<SlotPresentation>(
                      key: const ValueKey('remount_dialog_presentation_dropdown'),
                      value: selectedPresentation,
                      decoration: const InputDecoration(labelText: '打开样式'),
                      items: allowedPresentations
                          .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => selectedPresentation = v);
                      },
                    ),
                  ],
                  if (isSidebar) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<SlotPresentation>(
                      value: selectedPresentation,
                      decoration: const InputDecoration(labelText: '打开方式'),
                      items: const [
                        DropdownMenuItem(value: SlotPresentation.sidePanel, child: Text('二级面板')),
                        DropdownMenuItem(value: SlotPresentation.page, child: Text('全屏页面')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => selectedPresentation = v);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(
              key: const ValueKey('remount_dialog_confirm_btn'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(moveMode ? '保存并移动' : '添加挂载'),
            ),
          ],
        );
      },
    ),
  );
  if (confirmed != true) return;
  final whenExpr = !selectedSlot.startsWith('player.') || scopeMedia == 'all'
      ? null
      : "mediaType == '$scopeMedia'";
  try {
    await relocateOrCopySlotMount(
      existing: existing,
      targetSlot: selectedSlot,
      presentation: selectedPresentation,
      whenExpr: whenExpr,
      label: customLabel,
      moveInsteadOfCopy: moveMode,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(moveMode ? '已移动至「$selectedSlot」' : '已追加挂载至「$selectedSlot」')),
      );
    }
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}
