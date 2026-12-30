import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/kernel/custom_slot_models.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../core/kernel/web_bundle_mount_helper.dart';
import '../../domain/models/rule.dart';
import 'slot_management_domains.dart';

/// 单个 DSL 小程序页面选项
typedef DeepAppPageOption = ({String id, String title});

/// 安全解析 DeepApp 的 `pages` 映射与默认入口页（优先 `app.entryPage`，其次 `home`，再次首个页面）
({String defaultPage, List<DeepAppPageOption> pages}) extractDeepAppPageOptions(HikerRule rule) {
  Map<String, dynamic>? rootMap;
  final rawSource = rule.sourceJson;
  if (rawSource != null && rawSource.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(rawSource);
      if (decoded is Map) {
        rootMap = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
  }

  Map<String, dynamic>? pagesMap;
  if (rootMap != null && rootMap['pages'] is Map) {
    pagesMap = Map<String, dynamic>.from(rootMap['pages'] as Map);
  } else if (rule.pages != null && rule.pages!.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(rule.pages!);
      if (decoded is Map) {
        pagesMap = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
  }

  if (pagesMap == null || pagesMap.isEmpty) {
    return (defaultPage: 'home', pages: const <DeepAppPageOption>[]);
  }

  final rawAppEntry = rootMap != null && rootMap['app'] is Map
      ? '${(rootMap['app'] as Map)['entryPage'] ?? ''}'.trim()
      : '';

  final options = <DeepAppPageOption>[];
  for (final entry in pagesMap.entries) {
    final id = entry.key.trim();
    if (id.isEmpty) continue;
    final title = entry.value is Map
        ? '${(entry.value as Map)['title'] ?? ''}'.trim()
        : '';
    options.add((id: id, title: title));
  }
  options.sort((a, b) {
    if (a.id == 'home' && b.id != 'home') return -1;
    if (b.id == 'home' && a.id != 'home') return 1;
    return 0;
  });

  if (options.isEmpty) {
    return (defaultPage: 'home', pages: const <DeepAppPageOption>[]);
  }

  final hasAppEntry = rawAppEntry.isNotEmpty && options.any((o) => o.id == rawAppEntry);
  final hasHome = options.any((o) => o.id == 'home');
  final defaultPage = hasAppEntry ? rawAppEntry : (hasHome ? 'home' : options.first.id);
  return (defaultPage: defaultPage, pages: options);
}

Future<void> showMountRuleToSlotDialog(
  BuildContext context, {
  required SlotManageDomain domain,
  String? presetSlotId,
  String? presetMediaType,
  bool lockSlot = false,
  List<HikerRule>? rulesOverride,
}) async {
  final rules = rulesOverride ?? await AppDatabase.instance.getAllRules();
  final bundles = await listAvailableWebBundles();
  if (!context.mounted) return;
  if (rules.isEmpty && bundles.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('当前没有可挂载的规则、小程序或已导入扩展包')),
    );
    return;
  }
  final domainDefs = <SlotDefinitionMeta>[
    ...kSlotDomainDefinitions[domain]!,
    for (final cs in UserCustomSlotStore.instance.slotsForDomain(domain.name))
      if (cs.enabled)
        SlotDefinitionMeta(
          id: cs.id,
          label: '${cs.label}（自定义）',
          description: cs.description.isNotEmpty ? cs.description : '用户自定义插槽',
        ),
    if (domainDefsMissingPreset(kSlotDomainDefinitions[domain]!, presetSlotId))
      SlotDefinitionMeta(
        id: presetSlotId!,
        label: presetSlotId,
        description: '应用专属插槽',
      ),
  ];
  final options = <(String id, String label)>[
    for (final d in domainDefs) (d.id, '${d.label} (${d.id})'),
  ];
  if (options.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('请先选择具体的插槽位后再挂载')),
    );
    return;
  }

  var useBundleSource = rules.isEmpty && bundles.isNotEmpty;
  var selectedBundle = bundles.isNotEmpty ? bundles.first : null;
  var selectedRule = rules.isNotEmpty ? rules.first : null;
  var pageInfo = selectedRule != null
      ? extractDeepAppPageOptions(selectedRule)
      : (defaultPage: 'home', pages: const <DeepAppPageOption>[]);
  var selectedPage = pageInfo.defaultPage;
  var selectedSlot = options.any((o) => o.$1 == presetSlotId) ? presetSlotId! : options.first.$1;
  final lockedMedia = presetMediaType;
  var scopeMedia = lockedMedia ?? 'all';
  final allowedPresentations = domain == SlotManageDomain.audioPlayer
      ? const [SlotPresentation.modal, SlotPresentation.danmakuBar, SlotPresentation.directAction]
      : (domain == SlotManageDomain.sidebar
          ? const [SlotPresentation.sidePanel, SlotPresentation.page]
          : const [
              SlotPresentation.sidePanel,
              SlotPresentation.modal,
              SlotPresentation.danmakuBar,
              SlotPresentation.directAction,
            ]);
  SlotPresentation defaultPresentationFor(String slotId) {
    if (slotId.startsWith('custom.')) {
      final p = UserCustomSlotStore.instance.findById(slotId)?.presentation;
      if (p != null && allowedPresentations.contains(p)) return p;
    }
    return allowedPresentations.first;
  }

  var selectedPresentation = defaultPresentationFor(selectedSlot);
  var customLabel = '';
  final lockedMeta = domainDefs.firstWhere((d) => d.id == selectedSlot, orElse: () => domainDefs.first);

  String defaultMountLabel(HikerRule rule, String pageId, List<DeepAppPageOption> pages) {
    if (!rule.isDeepApp || pageId == 'home' || pages.length <= 1) return rule.title;
    final matched = pages.where((p) => p.id == pageId).firstOrNull;
    final suffix = (matched != null && matched.title.isNotEmpty) ? matched.title : pageId;
    return '${rule.title} · $suffix';
  }

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final showPagePicker = !useBundleSource && selectedRule != null && selectedRule!.isDeepApp && pageInfo.pages.isNotEmpty;
        final fallbackLabel = useBundleSource
            ? (selectedBundle?.name ?? '')
            : (selectedRule != null ? defaultMountLabel(selectedRule!, selectedPage, pageInfo.pages) : '');
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Text('挂载规则 / 扩展包到插槽'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (rules.isNotEmpty && bundles.isNotEmpty) ...[
                    SegmentedButton<bool>(
                      key: const ValueKey('mount_dialog_source_switch'),
                      segments: [
                        const ButtonSegment(value: false, label: Text('规则 / 小程序')),
                        ButtonSegment(value: true, label: Text('已导入扩展包 (${bundles.length})')),
                      ],
                      selected: {useBundleSource},
                      onSelectionChanged: (s) => setState(() => useBundleSource = s.first),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (useBundleSource && selectedBundle != null)
                    DropdownButtonFormField<InstalledWebBundleInfo>(
                      key: const ValueKey('mount_dialog_bundle_dropdown'),
                      value: selectedBundle,
                      decoration: const InputDecoration(labelText: '选择已导入扩展包 (.zip)'),
                      isExpanded: true,
                      items: bundles
                          .map((b) => DropdownMenuItem(
                                value: b,
                                child: Text('${b.name} (${b.providerId})', overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => selectedBundle = v);
                      },
                    )
                  else if (selectedRule != null)
                    DropdownButtonFormField<HikerRule>(
                      key: const ValueKey('mount_dialog_rule_dropdown'),
                      value: selectedRule,
                      decoration: const InputDecoration(labelText: '选择规则或小程序'),
                      isExpanded: true,
                      items: rules
                          .map((r) => DropdownMenuItem(
                                value: r,
                                child: Text(r.title, overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() {
                          selectedRule = v;
                          pageInfo = extractDeepAppPageOptions(v);
                          selectedPage = pageInfo.defaultPage;
                        });
                      },
                    ),
                  if (showPagePicker) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('mount_dialog_page_dropdown'),
                      value: selectedPage,
                      decoration: const InputDecoration(labelText: '选择入口页面'),
                      isExpanded: true,
                      items: pageInfo.pages
                          .map((p) => DropdownMenuItem(
                                value: p.id,
                                child: Text(
                                  p.title.isNotEmpty && p.title != p.id ? '${p.title} (${p.id})' : p.id,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => selectedPage = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('mount_dialog_label_input'),
                      decoration: InputDecoration(
                        labelText: '显示名称（可选）',
                        hintText: '默认：$fallbackLabel',
                      ),
                      onChanged: (v) => customLabel = v.trim(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (lockSlot)
                    InputDecorator(
                      decoration: const InputDecoration(labelText: '目标插槽（已锁定）'),
                      child: Text('${domain.label} · ${lockedMeta.label} (${lockedMeta.id})'),
                    )
                  else
                    DropdownButtonFormField<String>(
                      value: selectedSlot,
                      decoration: InputDecoration(labelText: '${domain.label}插槽'),
                      isExpanded: true,
                      items: options
                          .map((s) => DropdownMenuItem(value: s.$1, child: Text(s.$2, overflow: TextOverflow.ellipsis)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            selectedSlot = v;
                            selectedPresentation = defaultPresentationFor(v);
                          });
                        }
                      },
                    ),
                  if (selectedSlot.startsWith('player.')) ...[
                    if (lockedMedia == null) ...[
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
                    ],
                    if (selectedSlot == 'player.sidePanel' || selectedSlot.startsWith('player.bottomBar.')) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<SlotPresentation>(
                        value: selectedPresentation,
                        decoration: const InputDecoration(labelText: '出现样式'),
                        items: allowedPresentations
                            .map((p) => DropdownMenuItem(
                                  value: p,
                                  child: Text(
                                    domain == SlotManageDomain.sidebar && p == SlotPresentation.sidePanel
                                        ? '二级面板'
                                        : p.label,
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => selectedPresentation = v);
                        },
                      ),
                    ],
                  ],
                  if (selectedSlot.startsWith('sidebar.')) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<SlotPresentation>(
                      key: const ValueKey('mount_dialog_sidebar_presentation_dropdown'),
                      value: selectedPresentation == SlotPresentation.page
                          ? SlotPresentation.page
                          : SlotPresentation.sidePanel,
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
              key: const ValueKey('mount_dialog_confirm_btn'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('挂载'),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true) return;

  final whenExpr = !selectedSlot.startsWith('player.') || scopeMedia == 'all'
      ? null
      : "mediaType == '$scopeMedia'";
  try {
    if (useBundleSource && selectedBundle != null) {
      final b = selectedBundle!;
      await UserSlotMountStore.instance.upsertMount(
        SlotMountDescriptor(
          id: 'pin_${DateTime.now().millisecondsSinceEpoch}',
          providerId: b.providerId,
          slot: selectedSlot,
          carrier: SlotCarrier.webBundle,
          label: customLabel.isNotEmpty ? customLabel : b.name,
          icon: b.icon ?? 'extension',
          when: whenExpr,
          presentation: selectedPresentation,
          permissions: List<String>.from(b.permissions),
          target: {'bundlePath': b.bundlePath, 'entryHtml': b.entryHtml},
        ),
      );
      return;
    }
    if (selectedRule == null) return;
    final r = selectedRule!;
    final isDsl = r.isDeepApp;
    final appId = r.url.startsWith('deepapp://')
        ? r.url.substring('deepapp://'.length).split('?').first.trim()
        : r.id;
    final finalLabel = customLabel.isNotEmpty
        ? customLabel
        : defaultMountLabel(r, selectedPage, pageInfo.pages);
    await UserSlotMountStore.instance.upsertMount(
      SlotMountDescriptor(
        id: 'pin_${DateTime.now().millisecondsSinceEpoch}',
        providerId: appId,
        slot: selectedSlot,
        carrier: isDsl ? SlotCarrier.dsl : SlotCarrier.hiker,
        label: finalLabel,
        icon: isDsl ? 'widgets' : 'puzzle',
        when: whenExpr,
        presentation: selectedPresentation,
        target: {
          if (isDsl) 'appId': appId else 'ruleId': r.id,
          'entryPage': isDsl ? selectedPage : 'home',
        },
      ),
    );
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}
