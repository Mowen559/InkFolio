import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/network/http_client.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/file_json_source_adapter.dart';
import '../../core/toolkits/source_grant_models.dart';
import '../../core/toolkits/source_grant_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import '../../core/toolkits/unified_source_domain.dart';
import '../../core/toolkits/unified_source_ingestor.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import 'dsl_shell_source_mount_sheet.dart';
import 'host_channel_create_dialog.dart';
import 'yunshen_source_store.dart';

enum ManagedAppSourceProfile { yingke, zhenyin, yunshen, dslGeneric, fileAdapter }

/// 源管理中可独立按「小程序/集合规则」粒度纳管的目标描述符
class ManagedSourceAppTarget {
  final String id;
  final String title;
  final String subtitle;
  final ManagedAppSourceProfile profile;
  final String primaryDomain;
  final Set<String> allowedDomains;
  final FileJsonSourceAdapterConfig? adapterConfig;
  final String? iconUrl;
  final String? ruleId;

  const ManagedSourceAppTarget({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.profile,
    required this.primaryDomain,
    required this.allowedDomains,
    this.adapterConfig,
    this.iconUrl,
    this.ruleId,
  });

  bool get isYunshen => profile == ManagedAppSourceProfile.yunshen;
  bool get usesFileAdapter =>
      profile == ManagedAppSourceProfile.yunshen ||
      profile == ManagedAppSourceProfile.fileAdapter;
  bool get supportsCompatMount =>
      profile == ManagedAppSourceProfile.yingke ||
      profile == ManagedAppSourceProfile.dslGeneric;
}

/// 能力驱动的「源管理」自动发现辅助类：
/// 1. 兼容既有影客、枕音、云深；
/// 2. 自动发现声明了 `contributes.sources` 或 `contributes.sourceManagement` 的新 DSL 小程序；
/// 3. 自动发现携带合法 `sourceStoreAdapter` 且本地源文件存在的集合型老海阔规则；
/// 4. 其余无源贡献、无适配器的规则一律隐藏。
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
      final t = _fromAllowedId(pkg.id, fallbackTitle: pkg.name) ??
          _fromDeclaredDeepApp(pkg);
      if (t != null) targets[t.id] = t;
    }

    for (final rule in rules) {
      if (rule.type == 'rule_interface' || rule.type == 'sub_rule') continue;
      if (CapabilityBaseRegistry.instance.isHiddenCapabilityRule(rule)) continue;

      final directId = profileForId(rule.id) != null ? rule.id.trim() : null;
      if (directId != null) {
        final t = _fromAllowedId(directId, fallbackTitle: rule.title.trim(), rule: rule);
        if (t != null) targets[t.id] = t;
        continue;
      }

      if (rule.isDeepApp && (rule.sourceJson?.trim().isNotEmpty ?? false)) {
        final pkg = _tryParseDeepApp(rule.sourceJson!);
        if (pkg == null) continue;
        final t = _fromAllowedId(pkg.id, fallbackTitle: pkg.name, rule: rule) ??
            _fromDeclaredDeepApp(pkg, rule: rule);
        if (t != null) targets[t.id] = t;
      }
    }

    final list = targets.values.toList();
    list.sort((a, b) => _sortRank(a).compareTo(_sortRank(b)));
    return list;
  }

  /// 异步发现携带合法 `sourceStoreAdapter` 且本地目标 JSON 文件存在的集合型老海阔规则
  static Future<List<ManagedSourceAppTarget>> collectAvailableAdapterTargets(
    List<HikerRule> rules, {
    String? ruleFilesDirectoryOverride,
  }) async {
    final out = <ManagedSourceAppTarget>[];
    for (final rule in rules) {
      if (rule.type == 'rule_interface' || rule.type == 'sub_rule') continue;
      if (CapabilityBaseRegistry.instance.isHiddenCapabilityRule(rule)) continue;
      if (profileForId(rule.id) != null) continue;
      final cfg = extractAdapterConfig(rule);
      if (cfg == null) continue;
      final adapter = FileJsonSourceStoreAdapter(
        config: cfg,
        ruleFilesDirectoryOverride: ruleFilesDirectoryOverride,
        ruleTitle: rule.title.trim(),
      );
      if (!await adapter.exists()) continue;
      out.add(
        ManagedSourceAppTarget(
          id: rule.id,
          title: rule.title.trim().isNotEmpty ? rule.title.trim() : cfg.id,
          subtitle: cfg.subtitle.isNotEmpty ? cfg.subtitle : '集合源',
          profile: ManagedAppSourceProfile.fileAdapter,
          primaryDomain: UnifiedSourceDomain.video,
          allowedDomains: const {},
          adapterConfig: cfg,
          iconUrl: rule.icon,
          ruleId: rule.id,
        ),
      );
    }
    return out;
  }

  static FileJsonSourceAdapterConfig? extractAdapterConfig(HikerRule rule) {
    final raw = rule.sourceJson?.trim() ?? '';
    if (raw.isEmpty || !raw.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return FileJsonSourceAdapterConfig.tryParse(decoded['sourceStoreAdapter']);
      }
    } catch (_) {}
    return null;
  }

  static int _sortRank(ManagedSourceAppTarget t) =>
      _order[t.id] ?? (t.profile == ManagedAppSourceProfile.dslGeneric ? 10 : 20);

  static DeepAppPackage? _tryParseDeepApp(String raw) {
    if (!raw.trimLeft().startsWith('{')) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['kind'] == 'DeepApp') {
        return DeepAppPackage.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  static ManagedSourceAppTarget? _fromDeclaredDeepApp(DeepAppPackage pkg, {HikerRule? rule}) {
    final rawSources = pkg.contributes['sources'];
    final rawMgmt = pkg.contributes['sourceManagement'];
    final hasSources = rawSources is List && rawSources.isNotEmpty;
    final mgmtDomains = <String>{};
    if (rawMgmt is Map && rawMgmt['domains'] is List) {
      for (final d in rawMgmt['domains'] as List) {
        final norm = UnifiedSourceDomain.normalize('$d');
        if (norm.isNotEmpty) mgmtDomains.add(norm);
      }
    }
    final hasMgmt = mgmtDomains.isNotEmpty ||
        (rawMgmt is Map && rawMgmt['packKinds'] is List && (rawMgmt['packKinds'] as List).isNotEmpty);
    if (!hasSources && !hasMgmt) return null;

    final domains = <String>{...mgmtDomains};
    if (hasSources) {
      for (final item in rawSources.whereType<Map>()) {
        final d = '${item['domain'] ?? ''}'.trim();
        if (d.isNotEmpty) domains.add(UnifiedSourceDomain.normalize(d));
      }
    }
    if (domains.isEmpty) domains.add(UnifiedSourceDomain.video);
    final primary = domains.first;
    final title = pkg.name.trim().isNotEmpty ? pkg.name.trim() : (rule?.title.trim() ?? pkg.id);
    return ManagedSourceAppTarget(
      id: pkg.id,
      title: title,
      subtitle: UnifiedSourceDomain.labelForDomain(primary),
      profile: ManagedAppSourceProfile.dslGeneric,
      primaryDomain: primary,
      allowedDomains: domains,
      iconUrl: rule?.icon,
      ruleId: rule?.id ?? pkg.id,
    );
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
          adapterConfig: YunshenSourceStore.config,
          iconUrl: rule?.icon,
          ruleId: rule?.id ?? id,
        );
      case ManagedAppSourceProfile.dslGeneric:
      case ManagedAppSourceProfile.fileAdapter:
        return null;
    }
  }

  static List<ToolkitResourceEntry> filterEntriesForApp(
    ManagedSourceAppTarget app,
    List<ToolkitResourceEntry> allEntries, {
    SourceGrantPolicy? grantPolicy,
  }) {
    if (app.usesFileAdapter) return const [];
    final items = allEntries.where((entry) {
      if (entry.isAppContributed) {
        final owner = entry.ownerAppId.trim();
        return owner == app.id || (app.ruleId != null && owner == app.ruleId);
      }
      if (grantPolicy != null) {
        return grantPolicy.isExternalAllowed(
          sourceId: entry.id,
          domain: entry.effectiveDomain,
          packId: entry.packId,
        );
      }
      return app.allowedDomains.contains(entry.effectiveDomain);
    }).toList();
    if (grantPolicy != null && grantPolicy.perAppSortOrder.isNotEmpty) {
      items.sort((a, b) => grantPolicy
          .sortOrderFor(a.id, a.sortOrder)
          .compareTo(grantPolicy.sortOrderFor(b.id, b.sortOrder)));
    }
    return List<ToolkitResourceEntry>.unmodifiable(items);
  }

  /// 拆分「程序自带通道」与「已授权外部源」两个主权分区
  static ({List<ToolkitResourceEntry> ownChannels, List<ToolkitResourceEntry> externalSources}) splitByOwnership(
    ManagedSourceAppTarget app,
    List<ToolkitResourceEntry> allEntries, {
    SourceGrantPolicy? grantPolicy,
  }) {
    final scoped = filterEntriesForApp(app, allEntries, grantPolicy: grantPolicy);
    final own = <ToolkitResourceEntry>[];
    final ext = <ToolkitResourceEntry>[];
    for (final e in scoped) {
      if (e.isAppContributed) {
        own.add(e);
      } else {
        ext.add(e);
      }
    }
    return (ownChannels: own, externalSources: ext);
  }

  /// 加载单个应用的授权策略（影客/枕音存量自动迁为 allowAll，新增第三方默认 deny）
  static Future<SourceGrantPolicy> loadGrantForApp(ManagedSourceAppTarget app) =>
      SourceGrantStore.loadForApp(app.id, declaredDomains: app.allowedDomains);

  static List<DslResourcePack> filterPacksForEntries(
    List<DslResourcePack> packs,
    List<ToolkitResourceEntry> appEntries,
  ) {
    if (packs.isEmpty || appEntries.isEmpty) return const [];
    final usedPackIds = appEntries.map((e) => e.packId.trim()).where((s) => s.isNotEmpty).toSet();
    return packs.where((p) => usedPackIds.contains(p.id)).toList(growable: false);
  }

  static Future<bool> openAddSourceForApp(BuildContext context, ManagedSourceAppTarget app) async {
    final isAudio = app.profile == ManagedAppSourceProfile.zhenyin;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_link_rounded),
              title: const Text('新增自定义接口通道'),
              subtitle: const Text('填写 URL 模板与能力角色，直接注册至微内核并授权给当前应用'),
              onTap: () => Navigator.pop(ctx, 'createChannel'),
            ),
            if (isAudio) ...[
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('在线导入洛雪音源 URL'),
                subtitle: const Text('粘贴洛雪自定义音源 .js 订阅直链，自动拉取并识别入库'),
                onTap: () => Navigator.pop(ctx, 'lxImportUrl'),
              ),
              ListTile(
                leading: const Icon(Icons.music_note_rounded),
                title: Text('为「${app.title}」导入音频脚本 / 源配置'),
                subtitle: const Text('支持自定义音源脚本 (.js) 或本地 JSON 音频源配置'),
                onTap: () => Navigator.pop(ctx, 'toolkitImportFiles'),
              ),
            ],
            ListTile(
              leading: const Icon(Icons.cloud_queue_rounded),
              title: Text(isAudio ? '挂载网盘 / 本地脚本目录' : '使用完整源添加向导'),
              subtitle: Text(isAudio ? '导入目录或使用完整添加向导' : '导入订阅、文件、目录或脚本源'),
              onTap: () => Navigator.pop(ctx, 'toolkitAddResourceSheet'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return false;
    if (choice == 'createChannel') {
      final created = await HostChannelCreateDialog.show(
        context,
        initialDomain: app.primaryDomain,
        grantAppId: app.id,
        declaredDomains: app.allowedDomains,
      );
      return created != null;
    }
    if (choice == 'lxImportUrl') return _promptImportLxUrl(context);
    return DslHostBridge.handleOpenHost(context, choice, params: {'appId': app.id});
  }

  static Future<bool> _promptImportLxUrl(BuildContext context) async {
    final urlCtrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('在线导入洛雪音源 (.js)'),
        content: TextField(
          controller: urlCtrl,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: '音源脚本直链 URL',
            hintText: 'https://.../lx-source.js',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, urlCtrl.text.trim()), child: const Text('拉取并导入')),
        ],
      ),
    );
    urlCtrl.dispose();
    if (url == null || url.isEmpty) return false;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('请输入有效的 http/https 链接')));
      }
      return false;
    }
    try {
      final resp = await AppHttpClient.instance.directDio
          .get<String>(url, options: Options(responseType: ResponseType.plain, validateStatus: (_) => true))
          .timeout(const Duration(seconds: 12));
      final code = resp.data ?? '';
      if (resp.statusCode != 200 || code.trim().isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('拉取失败（HTTP ${resp.statusCode ?? 0}）')));
        }
        return false;
      }
      final entry = await UnifiedSourceIngestor.tryImportJsSource(url, code, forceAudioScript: true);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(entry != null ? '已导入洛雪音源「${entry.title}」' : '脚本内容为空或无法识别')),
        );
      }
      return entry != null;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('拉取失败：$e')));
      }
      return false;
    }
  }

  static Future<bool> openMountPolicyForApp(BuildContext context, ManagedSourceAppTarget app) {
    return showDialog<bool>(
      context: context,
      builder: (_) => DslShellSourceMountSheet(appId: app.id),
    ).then((v) => v == true);
  }
}
