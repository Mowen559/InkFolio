import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import '../../core/toolkits/unified_source_domain.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import 'dsl_shell_source_mount_sheet.dart';

enum ManagedAppSourceProfile { yingke, zhenyin, yunshen }

/// 源管理中可独立按「小程序」粒度纳管的目标描述符（当前仅纳管影客、枕音、云深三大规范小程序）
class ManagedSourceAppTarget {
  final String id;
  final String title;
  final String subtitle;
  final ManagedAppSourceProfile profile;
  final String primaryDomain;
  final Set<String> allowedDomains;
  final String? iconUrl;
  final String? ruleId;

  const ManagedSourceAppTarget({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.profile,
    required this.primaryDomain,
    required this.allowedDomains,
    this.iconUrl,
    this.ruleId,
  });

  bool get isYunshen => profile == ManagedAppSourceProfile.yunshen;
  bool get supportsCompatMount => profile == ManagedAppSourceProfile.yingke;
}

/// 严格按已安装的「影客」「枕音」「云深」三个规范小程序识别与匹配各自源作用域
class SourceAppScopeHelper {
  SourceAppScopeHelper._();

  static const String yingkeId = 'biecuile-shell-template';
  static const String zhenyinId = 'zhenyin-music';
  static const String yunshenId = 'rule-yunshen';

  static const Map<String, int> _order = {
    yingkeId: 0,
    zhenyinId: 1,
    yunshenId: 2,
  };

  static ManagedAppSourceProfile? profileForId(String appId) => switch (appId.trim()) {
        yingkeId => ManagedAppSourceProfile.yingke,
        zhenyinId => ManagedAppSourceProfile.zhenyin,
        yunshenId => ManagedAppSourceProfile.yunshen,
        _ => null,
      };

  static List<ManagedSourceAppTarget> collectInstalledAppTargets(
    List<HikerRule> rules, {
    List<DeepAppPackage> installedApps = const [],
  }) {
    final targets = <String, ManagedSourceAppTarget>{};

    for (final pkg in installedApps) {
      final t = _fromAllowedId(pkg.id, fallbackTitle: pkg.name);
      if (t != null) targets[t.id] = t;
    }

    for (final rule in rules) {
      if (rule.type == 'rule_interface' || rule.type == 'sub_rule') continue;
      if (CapabilityBaseRegistry.instance.isHiddenCapabilityRule(rule)) continue;

      String? appId = profileForId(rule.id) != null ? rule.id.trim() : null;
      String fallbackTitle = rule.title.trim();

      if (appId == null && rule.isDeepApp && (rule.sourceJson?.trim().isNotEmpty ?? false)) {
        try {
          final raw = jsonDecode(rule.sourceJson!);
          if (raw is Map && raw['app'] is Map) {
            final appMap = raw['app'] as Map;
            final candidate = '${appMap['id'] ?? ''}'.trim();
            if (profileForId(candidate) != null) {
              appId = candidate;
              final name = '${appMap['name'] ?? ''}'.trim();
              if (name.isNotEmpty) fallbackTitle = name;
            }
          }
        } catch (_) {}
      }

      if (appId == null) continue;
      final t = _fromAllowedId(appId, fallbackTitle: fallbackTitle, rule: rule);
      if (t != null) targets[t.id] = t;
    }

    final list = targets.values.toList();
    list.sort((a, b) => (_order[a.id] ?? 99).compareTo(_order[b.id] ?? 99));
    return list;
  }

  static ManagedSourceAppTarget? _fromAllowedId(
    String rawId, {
    String fallbackTitle = '',
    HikerRule? rule,
  }) {
    final id = rawId.trim();
    final profile = profileForId(id);
    if (profile == null) return null;
    switch (profile) {
      case ManagedAppSourceProfile.yingke:
        return ManagedSourceAppTarget(
          id: id,
          title: fallbackTitle.isNotEmpty ? fallbackTitle : '影客',
          subtitle: '影视与直播',
          profile: profile,
          primaryDomain: UnifiedSourceDomain.video,
          allowedDomains: const {UnifiedSourceDomain.video, UnifiedSourceDomain.tool},
          iconUrl: rule?.icon,
          ruleId: rule?.id ?? id,
        );
      case ManagedAppSourceProfile.zhenyin:
        return ManagedSourceAppTarget(
          id: id,
          title: fallbackTitle.isNotEmpty ? fallbackTitle : '枕音',
          subtitle: '音乐与音源',
          profile: profile,
          primaryDomain: UnifiedSourceDomain.audio,
          allowedDomains: const {UnifiedSourceDomain.audio},
          iconUrl: rule?.icon,
          ruleId: rule?.id ?? id,
        );
      case ManagedAppSourceProfile.yunshen:
        return ManagedSourceAppTarget(
          id: id,
          title: fallbackTitle.isNotEmpty ? fallbackTitle : '云深',
          subtitle: '网盘搜源',
          profile: profile,
          primaryDomain: UnifiedSourceDomain.video,
          allowedDomains: const {},
          iconUrl: rule?.icon,
          ruleId: rule?.id ?? id,
        );
    }
  }

  static List<ToolkitResourceEntry> filterEntriesForApp(
    ManagedSourceAppTarget app,
    List<ToolkitResourceEntry> allEntries,
  ) {
    if (app.isYunshen) return const [];
    return allEntries.where((entry) {
      if (entry.isAppContributed) {
        final owner = entry.ownerAppId.trim();
        return owner == app.id || (app.ruleId != null && owner == app.ruleId);
      }
      return app.allowedDomains.contains(entry.effectiveDomain);
    }).toList(growable: false);
  }

  static List<DslResourcePack> filterPacksForEntries(
    List<DslResourcePack> packs,
    List<ToolkitResourceEntry> appEntries,
  ) {
    if (packs.isEmpty || appEntries.isEmpty) return const [];
    final usedPackIds = appEntries.map((e) => e.packId.trim()).where((s) => s.isNotEmpty).toSet();
    return packs.where((p) => usedPackIds.contains(p.id)).toList(growable: false);
  }

  static Future<bool> openAddSourceForApp(BuildContext context, ManagedSourceAppTarget app) async {
    if (app.profile == ManagedAppSourceProfile.zhenyin) {
      final choice = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.music_note_rounded),
                title: Text('为「${app.title}」导入音频脚本 / 源配置'),
                subtitle: const Text('支持自定义音源脚本 (.js) 或本地 JSON 音频源配置'),
                onTap: () => Navigator.pop(ctx, 'toolkitImportFiles'),
              ),
              ListTile(
                leading: const Icon(Icons.cloud_queue_rounded),
                title: const Text('挂载网盘 / 本地脚本目录'),
                subtitle: const Text('导入目录或使用完整添加向导'),
                onTap: () => Navigator.pop(ctx, 'toolkitAddResourceSheet'),
              ),
            ],
          ),
        ),
      );
      if (choice == null || !context.mounted) return false;
      return DslHostBridge.handleOpenHost(context, choice, params: {'appId': app.id});
    }
    return DslHostBridge.handleOpenHost(
      context,
      'toolkitAddResourceSheet',
      params: {'appId': app.id},
    );
  }

  static Future<bool> openMountPolicyForApp(BuildContext context, ManagedSourceAppTarget app) {
    return showDialog<bool>(
      context: context,
      builder: (_) => DslShellSourceMountSheet(appId: app.id),
    ).then((v) => v == true);
  }
}
