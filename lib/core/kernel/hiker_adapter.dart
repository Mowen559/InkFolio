import 'dart:convert';
import '../../domain/models/rule.dart';
import 'contribution_models.dart';
import 'contribution_registry.dart';

typedef HikerRuleProviderExecutor = Future<dynamic> Function(
  HikerRule rule,
  String role,
  Map<String, dynamic> params,
);

typedef HikerMcpToolExecutor = Future<dynamic> Function(
  HikerRule rule,
  Map<String, dynamic> args,
);

/// 存量海阔视界规则双向适配器 (HikerAdapter)
///
/// 1. 上行反哺：将启用中的海阔规则按显式元清单或确定性特征投影为标准 ContributionBundle；
/// 2. 下行接管：统一把海阔媒体/文档打开请求转为 ViewerOpenContext 经 ViewerRegistry 分发。
class HikerAdapter {
  HikerAdapter._();

  static String providerIdForRule(String ruleId) => 'hiker:$ruleId';

  /// 特征探测：判断纯海阔规则是否为弹幕插件（DeepApp JSON 包须走 contributes.providers 显式声明，避免文本误判）
  static bool isDanmakuProviderRule(
    HikerRule rule, {
    Set<String> manualProviderIds = const {},
  }) {
    final pid = providerIdForRule(rule.id);
    if (manualProviderIds.contains(pid)) return true;
    final srcJson = (rule.sourceJson ?? '').trim();
    if (rule.isDeepApp || srcJson.contains('"kind":"DeepApp"') || srcJson.contains('"kind": "DeepApp"')) {
      return false;
    }
    final lowerTitle = rule.title.toLowerCase();
    const excludeKeywords = ['工具箱', '手册', '文档', '说明', '影客', '浏览器', '网盘'];
    if (excludeKeywords.any(lowerTitle.contains)) {
      return false;
    }
    if (lowerTitle.contains('dm盒子') || lowerTitle.contains('弹幕') || lowerTitle.contains('danmaku')) {
      return true;
    }
    final probe = [
      rule.pages ?? '',
      rule.findRule ?? '',
      rule.searchFind ?? '',
      rule.preRule ?? '',
    ].join('\n').toLowerCase();
    return probe.contains('danmu#') ||
        probe.contains('dmfun.dmroute') ||
        probe.contains('videodm.js');
  }

  /// 从一条存量 HikerRule 生成标准 ContributionBundle
  static ContributionBundle projectRule(
    HikerRule rule, {
    HikerRuleProviderExecutor? providerExecutor,
    HikerMcpToolExecutor? mcpExecutor,
    Set<String> manualDanmakuProviderIds = const {},
  }) {
    final pid = providerIdForRule(rule.id);
    final lowerTitle = rule.title.toLowerCase();
    final lowerGroup = (rule.group ?? '').toLowerCase();
    final providers = <ContributedProviderDescriptor>[];
    final mcpTools = <ContributedMcpToolDescriptor>[];
    final viewers = <ContributedViewerDescriptor>[];

    final hasSearch = (rule.searchUrl?.trim().isNotEmpty ?? false) || (rule.searchFind?.trim().isNotEmpty ?? false);
    final isIconTool = isIconProviderRule(rule);
    final suppressMediaSearch = isIconTool && (rule.type ?? '').trim().toLowerCase() == 'tool';
    if (hasSearch && !suppressMediaSearch) {
      providers.add(ContributedProviderDescriptor(
        id: 'search',
        providerId: pid,
        role: 'searchable-source',
        pipeline: 'hiker:search',
        description: '扩展搜索源: ${rule.title}',
        customInvoker: providerExecutor != null ? (p) => providerExecutor(rule, 'searchable-source', p) : null,
      ));
    }

    if (isIconTool) {
      providers.add(ContributedProviderDescriptor(
        id: 'icon',
        providerId: pid,
        role: 'icon-provider',
        pipeline: 'hiker:icon',
        description: '扩展图标服务: ${rule.title}',
        customInvoker: providerExecutor != null ? (p) => providerExecutor(rule, 'icon-provider', p) : null,
      ));
    }

    if (isDanmakuProviderRule(rule, manualProviderIds: manualDanmakuProviderIds)) {
      providers.add(ContributedProviderDescriptor(
        id: 'danmaku',
        providerId: pid,
        role: 'danmaku-provider',
        pipeline: 'hiker:danmaku',
        description: '扩展弹幕插件: ${rule.title}',
        customInvoker: providerExecutor != null ? (p) => providerExecutor(rule, 'danmaku-provider', p) : null,
      ));
    }

    if (lowerTitle.contains('歌词适配') || lowerTitle.contains('歌词') || lowerTitle.contains('lrc')) {
      providers.add(ContributedProviderDescriptor(
        id: 'lyrics',
        providerId: pid,
        role: 'lyrics-provider',
        pipeline: 'hiker:lyrics',
        description: '扩展歌词插件: ${rule.title}',
        customInvoker: providerExecutor != null ? (p) => providerExecutor(rule, 'lyrics-provider', p) : null,
      ));
    }

    if (rule.type == 'rule_interface' || lowerGroup.contains('解析') || lowerTitle.contains('解析')) {
      providers.add(ContributedProviderDescriptor(
        id: 'resolver',
        providerId: pid,
        role: 'stream-resolver',
        pipeline: 'hiker:resolve',
        description: '扩展解析规则: ${rule.title}',
        customInvoker: providerExecutor != null ? (p) => providerExecutor(rule, 'stream-resolver', p) : null,
      ));
    }

    final lowerFind = (rule.findRule ?? '').toLowerCase();
    final lowerPre = (rule.preRule ?? '').toLowerCase();
    final hay = '$lowerTitle $lowerGroup $lowerFind $lowerPre';

    void addInferredRole(String id, String role, String pipeline, String desc) {
      if (providers.any((e) => e.role == role)) return;
      providers.add(ContributedProviderDescriptor(
        id: id,
        providerId: pid,
        role: role,
        pipeline: pipeline,
        description: desc,
        customInvoker: providerExecutor != null ? (p) => providerExecutor(rule, role, p) : null,
      ));
    }

    if (lowerTitle.contains('网盘') ||
        lowerTitle.contains('云盘') ||
        lowerGroup.contains('网盘') ||
        hay.contains('quark') ||
        hay.contains('夸克') ||
        hay.contains('aliyundrive') ||
        hay.contains('阿里云盘') ||
        hay.contains('pan.baidu') ||
        hay.contains('百度网盘')) {
      addInferredRole('netdisk', 'netdisk-provider', 'hiker:netdisk', '网盘资源能力: ${rule.title}');
      addInferredRole('netdisk-resolver', 'stream-resolver', 'hiker:resolve', '网盘直链解析: ${rule.title}');
    }
    if (lowerTitle.contains('磁力') || lowerGroup.contains('磁力') || hay.contains('magnet:')) {
      addInferredRole('magnet', 'magnet-provider', 'hiker:magnet', '磁力与种子能力: ${rule.title}');
    }
    if (lowerTitle.contains('tmdb') || lowerTitle.contains('豆瓣') || lowerTitle.contains('刮削')) {
      addInferredRole('metadata', 'metadata-provider', 'hiker:metadata', '影视元数据刮削: ${rule.title}');
    }
    if (lowerTitle.contains('追更') || lowerTitle.contains('追番') || lowerTitle.contains('更新表')) {
      addInferredRole('tracker', 'tracker-provider', 'hiker:tracker', '剧集追更服务: ${rule.title}');
    }
    if ((rule.findRule?.trim().isNotEmpty ?? false) &&
        !isIconTool &&
        rule.type != 'rule_interface' &&
        !suppressMediaSearch) {
      addInferredRole('catalog', 'catalog-provider', 'hiker:catalog', '扩展栏目与片库目录: ${rule.title}');
    }
    if (providers.isEmpty && ((rule.type ?? '').trim().toLowerCase() == 'tool' || lowerGroup.contains('工具'))) {
      addInferredRole('utility', 'system-utility', 'hiker:tool', '扩展工具能力: ${rule.title}');
    }

    // 尝试解析规则 sourceJson 内可选的轻量 contributes 声明（如自定义 providers/mcpTools/viewers）
    final extraManifest = _tryExtractManifest(rule.sourceJson);
    if (extraManifest != null) {
      if (extraManifest['providers'] is List) {
        for (final rawProv in (extraManifest['providers'] as List).whereType<Map>()) {
          final pRole = '${rawProv['role'] ?? ''}'.trim();
          if (pRole.isEmpty) continue;
          final pPipe = '${rawProv['pipeline'] ?? 'hiker:$pRole'}'.trim();
          final pId = '${rawProv['id'] ?? pRole}'.trim();
          if (providers.any((e) => e.role == pRole && e.pipeline == pPipe)) continue;
          providers.add(ContributedProviderDescriptor(
            id: pId,
            providerId: pid,
            role: pRole,
            pipeline: pPipe,
            description: '${rawProv['description'] ?? '扩展能力: ${rule.title}'}',
            priority: int.tryParse('${rawProv['priority'] ?? 70}') ?? 70,
            customInvoker: providerExecutor != null ? (p) => providerExecutor(rule, pRole, p) : null,
          ));
        }
      }
      if (extraManifest['mcpTools'] is List) {
        for (final rawTool in (extraManifest['mcpTools'] as List).whereType<Map>()) {
          final toolName = '${rawTool['name'] ?? ''}'.trim();
          if (toolName.isEmpty) continue;
          mcpTools.add(ContributedMcpToolDescriptor(
            name: toolName,
            providerId: pid,
            description: '${rawTool['description'] ?? '扩展规则工具: ${rule.title}'}',
            pipeline: 'hiker:mcp',
            inputSchema: rawTool['inputSchema'] is Map
                ? Map<String, dynamic>.from(rawTool['inputSchema'] as Map)
                : const {'type': 'object', 'properties': {}},
            customInvoker: mcpExecutor != null ? (args) => mcpExecutor(rule, args) : null,
          ));
        }
      }
      if (extraManifest['viewers'] is List) {
        for (final rawViewer in (extraManifest['viewers'] as List).whereType<Map>()) {
          final vid = '${rawViewer['id'] ?? ''}'.trim();
          if (vid.isEmpty) continue;
          viewers.add(ContributedViewerDescriptor(
            id: '$pid:$vid',
            providerId: pid,
            title: '${rawViewer['title'] ?? rule.title}',
            kind: ContributionBundle.parseViewerKind(rawViewer['kind']?.toString()),
            carrier: ContributionBundle.parseCarrier(rawViewer['carrier']?.toString()),
            entryUrl: rawViewer['entryUrl']?.toString(),
            entryHtml: rawViewer['entryHtml']?.toString(),
            extensions: (rawViewer['extensions'] is List ? rawViewer['extensions'] as List : const [])
                .map((e) => ViewerOpenContext.normalizeExt('$e'))
                .where((e) => e.isNotEmpty)
                .toList(),
          ));
        }
      }
    }

    // 所有海阔规则默认投影一个标准化规则求值 MCP 工具（支持无侵入调用）
    if (mcpTools.isEmpty && (rule.findRule?.trim().isNotEmpty == true || hasSearch)) {
      final safeSuffix = rule.id.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
      mcpTools.add(ContributedMcpToolDescriptor(
        name: 'hiker_rule_$safeSuffix',
        providerId: pid,
        description: '调用扩展规则「${rule.title}」执行发现/搜索/解析',
        pipeline: 'hiker:eval',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'targetUrl': {'type': 'string', 'description': '目标 URL 或参数'},
            'keyword': {'type': 'string', 'description': '可选搜索关键词'},
            'evalType': {'type': 'string', 'enum': ['find', 'search', 'detail', 'sniff']},
          },
        },
        customInvoker: mcpExecutor != null ? (args) => mcpExecutor(rule, args) : null,
      ));
    }

    final hasUi = (rule.findRule?.trim().isNotEmpty ?? false) ||
        (rule.url.trim().isNotEmpty && rule.url.trim() != 'hiker://empty');
    return ContributionBundle(
      providerId: pid,
      viewers: viewers,
      providers: providers,
      mcpTools: mcpTools,
      hasUiPages: hasUi,
    );
  }

  static void syncRules(
    ContributionRegistry registry,
    List<HikerRule> rules, {
    HikerRuleProviderExecutor? providerExecutor,
    HikerMcpToolExecutor? mcpExecutor,
    Set<String> manualDanmakuProviderIds = const {},
  }) {
    final incoming = <String>{};
    for (final r in rules) {
      if (r.isDeepApp) continue;
      final bundle = projectRule(
        r,
        providerExecutor: providerExecutor,
        mcpExecutor: mcpExecutor,
        manualDanmakuProviderIds: manualDanmakuProviderIds,
      );
      incoming.add(bundle.providerId);
      registry.registerBundle(bundle);
    }
    final stale = registry.registeredPackageIds
        .where((id) => id.startsWith('hiker:') && !incoming.contains(id))
        .toList();
    for (final id in stale) {
      registry.unregisterPackage(id);
    }
  }

  /// 下行路由判断：仅当用户选中了第三方贡献查看器（非 builtin）时，才优先交给 ViewerRegistry 接管
  static ContributedViewerDescriptor? resolveExternalOverride(
    ContributionRegistry registry,
    ViewerOpenContext ctx,
  ) {
    final resolved = registry.viewers.resolve(ctx);
    if (resolved != null && !resolved.isBuiltin) {
      return resolved;
    }
    return null;
  }

  static bool isIconProviderRule(HikerRule rule) {
    final lowerTitle = rule.title.toLowerCase();
    final lowerFind = (rule.findRule ?? '').toLowerCase();
    final lowerSearchFind = (rule.searchFind ?? '').toLowerCase();
    if (lowerTitle.contains('图标') ||
        lowerTitle.contains('iconlib') ||
        lowerFind.contains('iconlib') ||
        lowerSearchFind.contains('iconlib')) {
      return true;
    }
    final rawPages = rule.pages?.trim() ?? '';
    if (rawPages.startsWith('[')) {
      try {
        final decoded = jsonDecode(rawPages);
        if (decoded is List) {
          for (final p in decoded.whereType<Map>()) {
            final path = '${p['path'] ?? ''}'.trim().toLowerCase();
            if (path == 'iconlib') return true;
          }
        }
      } catch (_) {}
    }
    final manifest = _tryExtractManifest(rule.sourceJson);
    if (manifest != null && manifest['roles'] is List) {
      final roles = (manifest['roles'] as List).map((e) => e.toString().trim()).toSet();
      if (roles.contains('icon-provider')) return true;
    }
    return false;
  }

  static Map<String, dynamic>? _tryExtractManifest(String? sourceJson) {
    if (sourceJson == null || sourceJson.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(sourceJson);
      if (decoded is Map && decoded['mohaiContributes'] is Map) {
        return Map<String, dynamic>.from(decoded['mohaiContributes'] as Map);
      }
    } catch (_) {}
    return null;
  }
}
