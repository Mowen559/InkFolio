import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../core/database/app_database.dart';
import '../../core/engine/bridge/engine_filesystem_bridge.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/custom_slot_models.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../core/kernel/slot_registry.dart';
import '../../core/kernel/web_bundle_manifest.dart';
import '../../core/kernel/web_bundle_static_server.dart';
import '../../domain/models/rule.dart';

enum SlotManageDomain {
  home('主页', Icons.home_outlined),
  sidebar('侧边栏', Icons.view_sidebar_outlined),
  videoPlayer('视频播放器', Icons.smart_display_outlined),
  audioPlayer('音频播放器', Icons.headphones_outlined),
  mediaPipeline('媒体管线', Icons.shield_outlined);

  final String label;
  final IconData icon;
  const SlotManageDomain(this.label, this.icon);
}

class SlotDefinitionMeta {
  final String id;
  final List<String> matchSlotIds;
  final String label;
  final String description;
  final Map<String, dynamic> evalContext;

  const SlotDefinitionMeta({
    required this.id,
    this.matchSlotIds = const [],
    required this.label,
    required this.description,
    this.evalContext = const {},
  });

  bool matchesSlot(String slotName) =>
      slotName == id || matchSlotIds.contains(slotName);
}

const Map<SlotManageDomain, List<SlotDefinitionMeta>> kSlotDomainDefinitions = {
  SlotManageDomain.home: [
    SlotDefinitionMeta(
      id: 'home.surface',
      label: '默认主页（单选）',
      description: '同时仅允许激活 1 项；设为主页后启动优先显示，手机返回时率先回到此主页',
      evalContext: {'surface': 'home'},
    ),
    SlotDefinitionMeta(
      id: 'home.widgets',
      label: '主页卡片区',
      description: '主页内嵌扩展卡片与小组件',
      evalContext: {'surface': 'home'},
    ),
    SlotDefinitionMeta(
      id: 'home.quickActions',
      label: '主页快捷操作',
      description: '主页顶部或快捷入口按钮',
      evalContext: {'surface': 'home'},
    ),
  ],
  SlotManageDomain.sidebar: [
    SlotDefinitionMeta(
      id: 'sidebar.panel',
      matchSlotIds: ['sidebar.nav'],
      label: '侧边栏扩展',
      description: '在左侧「应用」分组新增入口，点击后在右侧面板打开；DSL 声明后自动出现在此',
    ),
  ],
  SlotManageDomain.videoPlayer: [
    SlotDefinitionMeta(
      id: 'player.sidePanel',
      label: '视频侧栏面板',
      description: '宽屏右侧停靠 / 窄屏底部抽屉（如一起看房间、笔记面板）',
      evalContext: {'mediaType': 'video'},
    ),
    SlotDefinitionMeta(
      id: 'player.overlay',
      label: '视频画面悬浮层',
      description: '叠加在视频画面上的状态胶囊、房间弹幕或自编译前端浮层',
      evalContext: {'mediaType': 'video'},
    ),
    SlotDefinitionMeta(
      id: 'player.controlBar',
      label: '视频控制栏动作',
      description: '播放器顶栏扩展按钮与状态徽章',
      evalContext: {'mediaType': 'video'},
    ),
    SlotDefinitionMeta(
      id: 'player.moreMenu',
      label: '视频更多菜单',
      description: '播放器「更多设置」面板内的扩展菜单项',
      evalContext: {'mediaType': 'video'},
    ),
    SlotDefinitionMeta(id: 'player.bottomBar.slot1', label: '底部预留插槽 1', description: '底部控栏第 1 个可扩展位置（未挂载不占位）', evalContext: {'mediaType': 'video'}),
    SlotDefinitionMeta(id: 'player.bottomBar.slot2', label: '底部预留插槽 2', description: '底部控栏第 2 个可扩展位置（未挂载不占位）', evalContext: {'mediaType': 'video'}),
    SlotDefinitionMeta(id: 'player.bottomBar.slot3', label: '底部预留插槽 3', description: '底部控栏第 3 个可扩展位置（未挂载不占位）', evalContext: {'mediaType': 'video'}),
    SlotDefinitionMeta(id: 'player.bottomBar.slot4', label: '底部预留插槽 4', description: '底部控栏第 4 个可扩展位置（未挂载不占位）', evalContext: {'mediaType': 'video'}),
  ],
  SlotManageDomain.audioPlayer: [
    SlotDefinitionMeta(
      id: 'player.background',
      label: '播放背景皮肤（单选）',
      description: '位于唱片与歌词下方的全屏动态背景层，推荐通过 WebBundle 前端包挂载；未选择时保持默认纯净背景',
      evalContext: {'mediaType': 'audio'},
    ),
    SlotDefinitionMeta(
      id: 'player.overlay',
      label: '音频舞台悬浮层',
      description: '叠加在黑胶播放舞台上的互动弹幕或扩展浮层',
      evalContext: {'mediaType': 'audio'},
    ),
    SlotDefinitionMeta(
      id: 'player.controlBar',
      label: '音频控栏动作',
      description: '音频播放器快捷扩展入口',
      evalContext: {'mediaType': 'audio'},
    ),
    SlotDefinitionMeta(
      id: 'player.moreMenu',
      label: '音频更多菜单',
      description: '音频播放设置面板内的扩展菜单项',
      evalContext: {'mediaType': 'audio'},
    ),
    SlotDefinitionMeta(id: 'player.bottomBar.slot1', label: '快捷栏插槽 1', description: '位于进度条上方、收藏与下载左侧（未挂载不占位）', evalContext: {'mediaType': 'audio'}),
    SlotDefinitionMeta(id: 'player.bottomBar.slot2', label: '快捷栏插槽 2', description: '位于进度条上方、收藏与下载左侧（未挂载不占位）', evalContext: {'mediaType': 'audio'}),
    SlotDefinitionMeta(id: 'player.bottomBar.slot3', label: '快捷栏插槽 3', description: '位于进度条上方、收藏与下载左侧（未挂载不占位）', evalContext: {'mediaType': 'audio'}),
    SlotDefinitionMeta(id: 'player.bottomBar.slot4', label: '快捷栏插槽 4', description: '位于进度条上方、收藏与下载左侧（未挂载不占位）', evalContext: {'mediaType': 'audio'}),
  ],
  SlotManageDomain.mediaPipeline: [
    SlotDefinitionMeta(
      id: 'media.pipeline.segment',
      label: '分片流变换算子',
      description: '显式绑定启用（#pipe=<id> 或规则菜单绑定）；默认零开销，支持前置剥离、0x47 对齐、AES-128-CTR/CBC 与 XOR 纯流式变换',
      evalContext: {'stage': 'segment'},
    ),
    SlotDefinitionMeta(
      id: 'media.pipeline.manifest',
      label: '清单预处理插槽',
      description: '显式绑定启用；在内置去广告与密钥代理重写前处理原始 M3U8/清单文本',
      evalContext: {'stage': 'manifest'},
    ),
  ],
};

/// 仅校验顶层纯 `mediaType` 原子条件（如 `mediaType == 'video'`），避免复合条件因缺少运行时上下文而在管理页隐身
bool _matchesDomainMediaTypeHint(String when, Map<String, dynamic> evalCtx) {
  final target = evalCtx['mediaType']?.toString();
  if (target == null || target.isEmpty) return true;
  var clean = when.trim();
  if (clean.startsWith(r'${') && clean.endsWith('}') && clean.length >= 4) {
    clean = clean.substring(2, clean.length - 1).trim();
  }
  if (clean.isEmpty || clean.contains('||')) return true;
  for (final rawAtom in clean.split('&&')) {
    final atom = rawAtom.trim();
    if (!RegExp(r'^mediaType\s*(==|!=)\s*').hasMatch(atom)) continue;
    if (!SlotAndExtensionRegistry.matchesWhen(atom, evalCtx)) return false;
  }
  return true;
}

/// 过滤某个域与槽位下匹配的插槽项（包含禁用项以便管理界面切换开关）
List<ContributedSlotDescriptor> filterDomainSlotEntries(
  List<ContributedSlotDescriptor> allSlots,
  SlotDefinitionMeta meta, {
  Map<String, int> orderMap = const {},
}) {
  final seen = <String>{};
  final matched = <ContributedSlotDescriptor>[];
  for (final s in allSlots) {
    if (!meta.matchesSlot(s.slot)) continue;
    if (!seen.add(s.uniqueKey)) continue;
    if (meta.evalContext.containsKey('mediaType')) {
      final when = (s.when ?? '').trim();
      if (when.isNotEmpty && !_matchesDomainMediaTypeHint(when, meta.evalContext)) {
        continue;
      }
    }
    matched.add(s);
  }
  matched.sort((a, b) {
    final oa = orderMap[a.uniqueKey] ?? a.order;
    final ob = orderMap[b.uniqueKey] ?? b.order;
    return oa.compareTo(ob);
  });
  return matched;
}

Future<void> showMountRuleToSlotDialog(
  BuildContext context, {
  required SlotManageDomain domain,
  String? presetSlotId,
  String? presetMediaType,
  bool lockSlot = false,
}) async {
  final rules = await AppDatabase.instance.getAllRules();
  if (!context.mounted) return;
  if (rules.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('当前没有可挂载的本地规则或小程序')),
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
  ];
  final options = <(String id, String label)>[
    for (final d in domainDefs) (d.id, '${d.label} (${d.id})'),
  ];
  var selectedRule = rules.first;
  var selectedSlot = options.any((o) => o.$1 == presetSlotId) ? presetSlotId! : options.first.$1;
  final lockedMedia = presetMediaType;
  var scopeMedia = lockedMedia ?? 'all';
  final allowedPresentations = domain == SlotManageDomain.audioPlayer
      ? const [SlotPresentation.modal, SlotPresentation.danmakuBar]
      : SlotPresentation.values;
  var selectedPresentation = allowedPresentations.first;
  final lockedMeta = domainDefs.firstWhere((d) => d.id == selectedSlot, orElse: () => domainDefs.first);

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('挂载规则 / 小程序到插槽'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<HikerRule>(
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
                if (v != null) setState(() => selectedRule = v);
              },
            ),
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
                  if (v != null) setState(() => selectedSlot = v);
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
                      .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => selectedPresentation = v);
                  },
                ),
              ],
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('挂载')),
        ],
      ),
    ),
  );
  if (ok != true) return;
  final isDsl = selectedRule.isDeepApp;
  final appId = selectedRule.url.startsWith('deepapp://')
      ? selectedRule.url.substring('deepapp://'.length).split('?').first.trim()
      : selectedRule.id;
  final whenExpr = !selectedSlot.startsWith('player.') || scopeMedia == 'all'
      ? null
      : "mediaType == '$scopeMedia'";

  try {
    await UserSlotMountStore.instance.upsertMount(
      SlotMountDescriptor(
        id: 'pin_${DateTime.now().millisecondsSinceEpoch}',
        providerId: appId,
        slot: selectedSlot,
        carrier: isDsl ? SlotCarrier.dsl : SlotCarrier.hiker,
        label: selectedRule.title,
        icon: isDsl ? 'widgets' : 'puzzle',
        when: whenExpr,
        presentation: selectedPresentation,
        target: {
          if (isDsl) 'appId': appId else 'ruleId': selectedRule.id,
          'entryPage': 'home',
        },
      ),
    );
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

Future<void> importWebBundleWithFeedback(BuildContext context) async {
  final picked = await FilePicker.pickFiles(
    dialogTitle: '选择含 mohai-slot.json 的前端静态包 (.zip)',
    type: FileType.custom,
    allowedExtensions: const ['zip'],
  );
  final filePath = picked?.files.single.path;
  if (filePath == null || filePath.trim().isEmpty) return;
  final root = EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path;
  final bundlesRoot = Directory(p.join(root, 'slot_bundles'));
  final res = await WebBundleManifest.extractZipSafely(
    zipFile: File(filePath),
    bundlesRoot: bundlesRoot,
  );
  if (!context.mounted) return;
  if (res.manifest == null || res.rootDir == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('导入失败：${res.errors.join("；")}')),
    );
    return;
  }
  // 覆写升级同 ID 包时，主动失效旧 Token 映射以便 WebView 立即重载新资源
  await WebBundleStaticServer.instance.unmountBundle(res.rootDir!);
  final mf = res.manifest!;
  final nextMounts = [
    for (final decl in mf.slots)
      SlotMountDescriptor(
        id: 'bundle_${decl.slot}',
        providerId: mf.id,
        slot: decl.slot,
        carrier: SlotCarrier.webBundle,
        label: decl.label.isNotEmpty ? decl.label : mf.name,
        icon: decl.icon,
        source: 'bundle',
        permissions: mf.permissions,
        target: {
          'bundlePath': res.rootDir!.path,
          'entryHtml': mf.entryHtml,
        },
      ),
  ];
  try {
    await UserSlotMountStore.instance.replaceBundleMounts(
      providerId: mf.id,
      nextMounts: nextMounts,
    );
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导入失败：${e.message}')),
      );
    }
    return;
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('已挂载编译前端包「${mf.name}」（${mf.slots.length} 个插槽）')),
  );
}
