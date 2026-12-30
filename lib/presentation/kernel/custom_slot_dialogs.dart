import 'package:flutter/material.dart';
import '../../core/kernel/custom_slot_models.dart';
import '../../core/kernel/slot_mount_models.dart';
import 'slot_management_domains.dart';

/// 允许用户新建自定义插槽的宿主域（排除只读的 `mediaPipeline`）
const List<CustomSlotDomainKey> kCreatableCustomSlotDomains = [
  CustomSlotDomainKey.home,
  CustomSlotDomainKey.sidebar,
  CustomSlotDomainKey.videoPlayer,
  CustomSlotDomainKey.audioPlayer,
  CustomSlotDomainKey.browser,
];

CustomSlotDomainKey slotManageDomainToCustomKey(SlotManageDomain domain) =>
    switch (domain) {
      SlotManageDomain.home => CustomSlotDomainKey.home,
      SlotManageDomain.sidebar => CustomSlotDomainKey.sidebar,
      SlotManageDomain.videoPlayer => CustomSlotDomainKey.videoPlayer,
      SlotManageDomain.audioPlayer => CustomSlotDomainKey.audioPlayer,
      SlotManageDomain.browser => CustomSlotDomainKey.browser,
      SlotManageDomain.apps => CustomSlotDomainKey.home,
      SlotManageDomain.mediaPipeline => CustomSlotDomainKey.home,
    };

/// 新建或编辑用户自定义插槽弹窗（`custom.<name>`）
Future<void> showCustomSlotEditDialog(
  BuildContext context, {
  required SlotManageDomain initialDomain,
  CustomSlotDefinition? existing,
}) async {
  final isEditing = existing != null;
  final idCtrl = TextEditingController(
    text: existing?.id ?? 'custom.',
  );
  final labelCtrl = TextEditingController(text: existing?.label ?? '');
  final descCtrl = TextEditingController(text: existing?.description ?? '');
  final domainOptions = <CustomSlotDomainKey>[
    ...kCreatableCustomSlotDomains,
    if (existing != null && !kCreatableCustomSlotDomains.contains(existing.domain))
      existing.domain,
  ];
  var domain = existing?.domain ?? slotManageDomainToCustomKey(initialDomain);
  var presentation = existing?.presentation ?? SlotPresentation.sidePanel;
  final carriers = <SlotCarrier>{
    ...(existing?.allowedCarriers ?? SlotCarrier.values),
  };
  String? errorText;

  try {
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(isEditing ? '编辑自定义插槽' : '新建自定义插槽'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('custom_slot_id_input'),
                  controller: idCtrl,
                  enabled: !isEditing,
                  decoration: InputDecoration(
                    labelText: '插槽 ID',
                    hintText: '如 custom.quick_panel',
                    errorText: errorText,
                    helperText: '自动以 custom. 开头，仅允许字母/数字/./_/-',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('custom_slot_label_input'),
                  controller: labelCtrl,
                  decoration: const InputDecoration(
                    labelText: '显示名称',
                    hintText: '如 快捷工具区',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<CustomSlotDomainKey>(
                  value: domain,
                  decoration: const InputDecoration(labelText: '所属域'),
                  items: domainOptions
                      .map((d) => DropdownMenuItem(value: d, child: Text(d.label)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => domain = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<SlotPresentation>(
                  value: presentation,
                  decoration: const InputDecoration(labelText: '默认呈现样式'),
                  items: (domain == CustomSlotDomainKey.sidebar
                          ? const [SlotPresentation.sidePanel, SlotPresentation.page]
                          : const [SlotPresentation.sidePanel, SlotPresentation.modal, SlotPresentation.danmakuBar])
                      .map((p) => DropdownMenuItem(
                            value: p,
                            child: Text(
                              domain == CustomSlotDomainKey.sidebar && p == SlotPresentation.sidePanel
                                  ? '二级面板'
                                  : p.label,
                            ),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => presentation = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: '用途说明（可选）',
                  ),
                ),
                const SizedBox(height: 10),
                const Text('允许挂载的载体', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final c in SlotCarrier.values)
                      FilterChip(
                        label: Text(c.label, style: const TextStyle(fontSize: 11.5)),
                        selected: carriers.contains(c),
                        visualDensity: VisualDensity.compact,
                        onSelected: (selected) {
                          setState(() {
                            if (selected) {
                              carriers.add(c);
                            } else if (carriers.length > 1) {
                              carriers.remove(c);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('custom_slot_save_btn'),
              onPressed: () {
                final normId = CustomSlotDefinition.normalizeId(idCtrl.text);
                final idErr = CustomSlotDefinition.validateId(normId);
                if (idErr != null) {
                  setState(() => errorText = idErr);
                  return;
                }
                if (labelCtrl.text.trim().isEmpty) {
                  setState(() => errorText = '显示名称不能为空');
                  return;
                }
                idCtrl.text = normId;
                Navigator.of(ctx).pop(true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (saved != true) return;
    await UserCustomSlotStore.instance.upsertCustomSlot(
      CustomSlotDefinition(
        id: CustomSlotDefinition.normalizeId(idCtrl.text),
        label: labelCtrl.text.trim(),
        domain: domain,
        description: descCtrl.text.trim(),
        presentation: presentation,
        allowedCarriers: carriers.toList(),
        enabled: existing?.enabled ?? true,
        createdAtMs:
            existing?.createdAtMs ?? DateTime.now().millisecondsSinceEpoch,
      ),
    );
  } finally {
    idCtrl.dispose();
    labelCtrl.dispose();
    descCtrl.dispose();
  }
}
