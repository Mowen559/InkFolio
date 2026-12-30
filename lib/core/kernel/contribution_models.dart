import '../../domain/dsl/deep_page_models.dart';
import 'app_slot_host_scanner.dart';

enum ViewerCarrier { dsl, webSurface, builtin }

enum ViewerKind { video, audio, image, document, novel, comic, text, custom }

/// 统一查看器打开上下文（双端一致）
class ViewerOpenContext {
  final String uri;
  final String title;
  final ViewerKind kind;
  final String ext;
  final String? mimeType;
  final Map<String, String> headers;
  final String? coverUrl;
  final String? ruleTitle;
  final String? detailUrl;
  final String? sourceUrl;
  final List<Map<String, dynamic>>? playlist;
  final int episodeIndex;
  final Map<String, dynamic> extra;

  const ViewerOpenContext({
    required this.uri,
    this.title = '',
    this.kind = ViewerKind.custom,
    this.ext = '',
    this.mimeType,
    this.headers = const {},
    this.coverUrl,
    this.ruleTitle,
    this.detailUrl,
    this.sourceUrl,
    this.playlist,
    this.episodeIndex = 0,
    this.extra = const {},
  });

  static String normalizeExt(String raw) =>
      raw.trim().replaceFirst(RegExp(r'^\.+'), '').toLowerCase();

  static String extractExtension(String pathOrUrl) {
    final clean = pathOrUrl.split(RegExp(r'[?#;]')).first.trim();
    final name = clean.split(RegExp(r'[/\\]')).last.toLowerCase();
    final idx = name.lastIndexOf('.');
    return idx >= 0 ? name.substring(idx + 1) : '';
  }

  Map<String, dynamic> toJson() => {
        'uri': uri,
        'title': title,
        'kind': kind.name,
        'ext': ext,
        if (mimeType != null) 'mimeType': mimeType,
        'headers': headers,
        if (coverUrl != null) 'coverUrl': coverUrl,
        if (ruleTitle != null) 'ruleTitle': ruleTitle,
        if (detailUrl != null) 'detailUrl': detailUrl,
        if (sourceUrl != null) 'sourceUrl': sourceUrl,
        if (playlist != null) 'playlist': playlist,
        'episodeIndex': episodeIndex,
        'extra': extra,
      };
}

class ContributedViewerDescriptor {
  final String id;
  final String providerId;
  final String title;
  final ViewerKind kind;
  final ViewerCarrier carrier;
  final String? entryPage;
  final String? entryUrl;
  final String? entryHtml;
  final List<String> extensions;
  final List<String> mimeTypes;
  final int priority;
  final Future<bool> Function(ViewerOpenContext ctx)? onDispatch;

  const ContributedViewerDescriptor({
    required this.id,
    required this.providerId,
    required this.title,
    this.kind = ViewerKind.custom,
    required this.carrier,
    this.entryPage,
    this.entryUrl,
    this.entryHtml,
    this.extensions = const [],
    this.mimeTypes = const [],
    this.priority = 0,
    this.onDispatch,
  });

  bool get isBuiltin => providerId == 'builtin';
}

class ContributedSlotDescriptor {
  final String id;
  final String providerId;
  final String slot;
  final String label;
  final String? icon;
  final String? shortcut;
  final String? when;
  final int order;
  final Map<String, dynamic>? action;
  final List<Map<String, dynamic>> actions;
  final Map<String, dynamic>? component;
  final String? entryPage;
  final String carrier;
  final String source;
  final Map<String, dynamic> target;
  final List<String> permissions;
  final String presentation;

  const ContributedSlotDescriptor({
    required this.id,
    required this.providerId,
    required this.slot,
    this.label = '',
    this.icon,
    this.shortcut,
    this.when,
    this.order = 100,
    this.action,
    this.actions = const [],
    this.component,
    this.entryPage,
    this.carrier = 'action',
    this.source = 'author',
    this.target = const {},
    this.permissions = const [],
    this.presentation = 'sidePanel',
  });

  String get uniqueKey => '$providerId::$id';
}

class ContributedProviderDescriptor {
  final String id;
  final String providerId;
  final String role;
  final String pipeline;
  final String description;
  final int priority;
  final bool fromLegacyRole;
  final Future<dynamic> Function(Map<String, dynamic> params)? customInvoker;

  const ContributedProviderDescriptor({
    required this.id,
    required this.providerId,
    required this.role,
    required this.pipeline,
    this.description = '',
    this.priority = 0,
    this.fromLegacyRole = false,
    this.customInvoker,
  });

  String get uniqueKey => '$providerId::$id';
}

class ContributedThemeDescriptor {
  final String id;
  final String providerId;
  final String name;
  final String layer;
  final String? target;
  final Map<String, String> tokens;
  final Map<String, dynamic> template;

  const ContributedThemeDescriptor({
    required this.id,
    required this.providerId,
    required this.name,
    required this.layer,
    this.target,
    this.tokens = const {},
    this.template = const {},
  });

  String get uniqueKey => '$providerId::$id';
}

class ContributedMcpToolDescriptor {
  final String name;
  final String providerId;
  final String description;
  final String pipeline;
  final Map<String, dynamic> inputSchema;
  final Future<dynamic> Function(Map<String, dynamic> args)? customInvoker;

  const ContributedMcpToolDescriptor({
    required this.name,
    required this.providerId,
    required this.description,
    required this.pipeline,
    this.inputSchema = const {'type': 'object', 'properties': {}},
    this.customInvoker,
  });
}

class ContributionBundle {
  final dynamic uiAssets;
  final String packageVersion;
  final String providerId;
  final List<ContributedViewerDescriptor> viewers;
  final List<ContributedSlotDescriptor> slots;
  final List<ContributedProviderDescriptor> providers;
  final List<ContributedThemeDescriptor> themes;
  final List<ContributedMcpToolDescriptor> mcpTools;
  final List<DeclaredAppSlotMeta> declaredAppSlots;
  final Set<String> replacedAppIds;
  final bool hasUiPages;

  const ContributionBundle({
    this.uiAssets = const [],
    this.packageVersion = "0",
    required this.providerId,
    this.viewers = const [],
    this.slots = const [],
    this.providers = const [],
    this.themes = const [],
    this.mcpTools = const [],
    this.declaredAppSlots = const [],
    this.replacedAppIds = const {},
    this.hasUiPages = false,
  });

  static const Map<String, List<String>> _roleDefaultPipelines = {
    'searchable-source': ['search'],
    'pan-search-source': ['search', 'extractLinks'],
    'netdisk-provider': [
      'listShareDir',
      'flattenEpisodes',
      'resolveSharePlay',
      'resolveFilePlay'
    ],
    'magnet-provider': [
      'listTorrentFiles',
      'resolveTorrentPlay',
      'resolveSharePlay',
    ],
    'stream-resolver': [
      'resolveSharePlay',
      'resolveShare',
      'resolvePlay',
      'resolveUrl'
    ],
    'danmaku-provider': ['fetchDanmaku', 'searchDanmaku'],
    'lyrics-provider': ['fetchLyrics', 'searchLyrics'],
    'subtitle-provider': ['fetchSubtitle', 'searchSubtitle'],
    'metadata-provider': ['enrichDetail', 'searchMetadata', 'scrapeMetadata'],
    'tracker-provider': ['loadTracking', 'isTracked', 'toggleTrack'],
    'widget-provider': ['listWidgets', 'runWidget'],
    'system-utility': ['probeAll', 'getConfig'],
    'browser-provider': ['openUrl'],
  };

  static ViewerKind parseViewerKind(String? raw) {
    for (final k in ViewerKind.values) {
      if (k.name == raw?.trim()) return k;
    }
    return ViewerKind.custom;
  }

  static ViewerCarrier parseCarrier(String? raw) {
    if (raw == 'web-surface') return ViewerCarrier.webSurface;
    if (raw == 'builtin') return ViewerCarrier.builtin;
    return ViewerCarrier.dsl;
  }

  static ContributionBundle fromDeepApp(DeepAppPackage pkg) {
    final c = pkg.contributes;
    final viewers = (c['viewers'] is List ? c['viewers'] as List : const [])
        .whereType<Map>()
        .map((m) => ContributedViewerDescriptor(
              id: '${pkg.id}:${m['id'] ?? 'viewer'}',
              providerId: pkg.id,
              title: '${m['title'] ?? pkg.name}',
              kind: parseViewerKind(m['kind']?.toString()),
              carrier: parseCarrier(m['carrier']?.toString()),
              entryPage: m['entryPage']?.toString(),
              entryUrl: m['entryUrl']?.toString(),
              entryHtml: m['entryHtml']?.toString(),
              extensions:
                  (m['extensions'] is List ? m['extensions'] as List : const [])
                      .map((e) => ViewerOpenContext.normalizeExt('$e'))
                      .where((e) => e.isNotEmpty)
                      .toList(),
              mimeTypes:
                  (m['mimeTypes'] is List ? m['mimeTypes'] as List : const [])
                      .map((e) => '$e'.toLowerCase())
                      .toList(),
              priority: int.tryParse('${m['priority'] ?? 0}') ?? 0,
            ))
        .toList();

    final slots = (c['slots'] is List ? c['slots'] as List : const [])
        .whereType<Map>()
        .map((m) => ContributedSlotDescriptor(
              id: '${m['id'] ?? 'slot'}',
              providerId: pkg.id,
              slot: '${m['slot'] ?? ''}',
              label: '${m['label'] ?? ''}',
              icon: m['icon']?.toString(),
              shortcut: m['shortcut']?.toString(),
              when: m['when']?.toString(),
              order: int.tryParse('${m['order'] ?? 100}') ?? 100,
              action: m['action'] is Map
                  ? Map<String, dynamic>.from(m['action'] as Map)
                  : null,
              actions: (m['actions'] is List ? m['actions'] as List : const [])
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList(),
              component: m['component'] is Map
                  ? Map<String, dynamic>.from(m['component'] as Map)
                  : null,
              entryPage: m['entryPage']?.toString(),
              carrier: () {
                final explicit = '${m['carrier'] ?? ''}'.trim();
                if (explicit.isNotEmpty) return explicit;
                final ep = '${m['entryPage'] ?? ''}'.trim();
                return ep.isNotEmpty ? 'dsl' : 'action';
              }(),
              source: 'author',
              target: m['target'] is Map
                  ? Map<String, dynamic>.from(m['target'] as Map)
                  : const {},
              permissions: (m['permissions'] is List
                      ? m['permissions'] as List
                      : const [])
                  .map((e) => '$e'.trim())
                  .where((e) => e.isNotEmpty)
                  .toList(),
              presentation: '${m['presentation'] ?? 'sidePanel'}'.trim().isEmpty
                  ? 'sidePanel'
                  : '${m['presentation'] ?? 'sidePanel'}'.trim(),
            ))
        .where((s) => s.slot.isNotEmpty)
        .toList();

    if (_hasBrowserShellCapability(pkg)) {
      final declaredSlots = slots.map((s) => s.slot).toSet();
      final defaults = <(String id, String slot, int order, String? when)>[
        ('browser_home_surface', 'home.surface', 20, null),
        ('browser_sidebar_panel', 'sidebar.panel', 20, null),
        ('browser_player_side_panel', 'player.sidePanel', 30, "mediaType == 'video'"),
      ];
      for (final d in defaults) {
        if (!declaredSlots.contains(d.$2)) {
          slots.add(ContributedSlotDescriptor(
            id: d.$1,
            providerId: pkg.id,
            slot: d.$2,
            label: pkg.name,
            icon: 'public',
            when: d.$4,
            order: d.$3,
            entryPage: pkg.entryPage,
            carrier: 'dsl',
            source: 'author',
            presentation: d.$2 == 'sidebar.panel' ? 'page' : 'sidePanel',
            target: {'appId': pkg.id, 'entryPage': pkg.entryPage},
          ));
        }
      }
    }

    final providers = <ContributedProviderDescriptor>[];
    final seenProviders = <String>{};
    for (final raw
        in (c['providers'] is List ? c['providers'] as List : const [])
            .whereType<Map>()) {
      final role = '${raw['role'] ?? ''}'.trim();
      final pipe = '${raw['pipeline'] ?? ''}'.trim();
      if (role.isEmpty || pipe.isEmpty) continue;
      seenProviders.add('$role::$pipe');
      providers.add(ContributedProviderDescriptor(
        id: '${raw['id'] ?? '$role:$pipe'}',
        providerId: pkg.id,
        role: role,
        pipeline: pipe,
        description: '${raw['description'] ?? ''}',
        priority: int.tryParse('${raw['priority'] ?? 0}') ?? 0,
      ));
    }

    final exportedPipes = pkg.exports['pipelines'] is Map
        ? (pkg.exports['pipelines'] as Map)
        : const {};
    for (final role in pkg.roles) {
      final candidates = _roleDefaultPipelines[role] ?? const <String>[];
      var picked = '';
      for (final cand in candidates) {
        if (pkg.pipelines.containsKey(cand) ||
            exportedPipes.containsKey(cand)) {
          picked = cand;
          break;
        }
      }
      if (picked.isEmpty && exportedPipes.length == 1) {
        picked = '${exportedPipes.keys.first}';
      }
      if (picked.isNotEmpty && seenProviders.add('$role::$picked')) {
        providers.add(ContributedProviderDescriptor(
          id: '$role:$picked',
          providerId: pkg.id,
          role: role,
          pipeline: picked,
          fromLegacyRole: true,
        ));
      }
    }

    final themes = (c['themes'] is List ? c['themes'] as List : const [])
        .whereType<Map>()
        .map((m) => ContributedThemeDescriptor(
              id: '${m['id'] ?? 'theme'}',
              providerId: pkg.id,
              name: '${m['name'] ?? m['id'] ?? pkg.name}',
              layer: '${m['layer'] ?? 'skin-tokens'}',
              target: m['target']?.toString(),
              tokens: m['tokens'] is Map
                  ? (m['tokens'] as Map).map((k, v) => MapEntry('$k', '$v'))
                  : const {},
              template: m['template'] is Map
                  ? Map<String, dynamic>.from(m['template'] as Map)
                  : const {},
            ))
        .toList();

    final mcpTools = (c['mcpTools'] is List ? c['mcpTools'] as List : const [])
        .whereType<Map>()
        .map((m) => ContributedMcpToolDescriptor(
              name: '${m['name'] ?? ''}'.trim(),
              providerId: pkg.id,
              description: '${m['description'] ?? ''}',
              pipeline: '${m['pipeline'] ?? ''}'.trim(),
              inputSchema: m['inputSchema'] is Map
                  ? Map<String, dynamic>.from(m['inputSchema'] as Map)
                  : const {'type': 'object', 'properties': {}},
            ))
        .where((t) => t.name.isNotEmpty && t.pipeline.isNotEmpty)
        .toList();

    return ContributionBundle(
      uiAssets: c['uiAssets'] ?? const [],
      packageVersion: pkg.version.toString(),
      providerId: pkg.id,
      viewers: viewers,
      slots: slots,
      providers: providers,
      themes: themes,
      mcpTools: mcpTools,
      declaredAppSlots: scanDeclaredAppSlots(pkg),
      replacedAppIds: pkg.replaces.keys.toSet(),
      hasUiPages: pkg.pages.isNotEmpty,
    );
  }

  static bool _nodeHasQuarkWebEmbed(DeepNodeDefinition node) {
    if (node.type == 'WebEmbed' &&
        '${node.props['chrome'] ?? ''}'.trim().toLowerCase() == 'quark') {
      return true;
    }
    return node.children.any(_nodeHasQuarkWebEmbed);
  }

  static bool _hasBrowserShellCapability(DeepAppPackage pkg) {
    for (final page in pkg.pages.values) {
      if (_nodeHasQuarkWebEmbed(page.root)) return true;
    }
    return false;
  }
}
