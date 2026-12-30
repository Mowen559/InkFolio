import '../agent/generated_ui_kit_blocks.g.dart';
import 'deep_app_dev_examples.dart';

/// 墨海原生统一 DeepPage DSL 开发速查指南数据（与 packages/deep-page-dsl/src/schema.js 对齐，严格中立）
class DeepAppDevGuide {
  DeepAppDevGuide._();

  static const Set<String> atomicComponents = {
    'Box',
    'Row',
    'Column',
    'Stack',
    'Image',
    'QrCode',
    'Text',
    'Badge',
    'IconButton',
    'Spacer',
  };

  static const Set<String> v3OnlyComponents = {
    'TopTabs',
    'BottomNav',
    'BottomSheet',
    'If',
    'Match',
    'Repeat',
    'Progress',
    'Slider',
    'ChipGroup',
    'KeyValue',
    'Radio',
    'Checkbox',
    'Textarea',
    'InputNumber',
    'Rate',
    'Alert',
    'Empty',
    'Skeleton',
    'Avatar',
    'Breadcrumb',
    'Divider',
    'Collapse',
    'Steps',
    'ThemeSandbox',
    'OssShowcase',
    'DatePicker',
    'Tooltip',
    'Popover',
    'Dialog',
  };

  static const Set<String> headlessPrimitiveComponents = {
    'VideoSurface',
    'AudioSurface',
    'WebSurface',
  };

  static const Set<String> coreComponents = {
    'Page',
    'SidebarShell',
    'ViewSwitch',
    'Section',
    'SplitRow',
    'Grid',
    'Rail',
    'SearchBar',
    'FilterBar',
    'MediaCard',
    'PosterMarquee',
    'FacetFilterSheet',
    'HeroBanner',
    'DetailHeader',
    'EpisodeMatrix',
    'SeasonEpisodePicker',
    'DataList',
    'ListGroup',
    'ListRow',
    'SourceCard',
    'SelectPill',
    'FloatingBar',
    'Form',
    'Input',
    'Select',
    'Switch',
    'RichText',
    'WebEmbed',
    'ActionButton',
    'Pagination',
    'BlockRef',
    'ExtensionSlot',
    'CapabilityProviders',
    ...v3OnlyComponents,
  };

  static const Set<String> desktopSupersetComponents = {
    'BentoBoard',
    'ProDataTable',
    'ChartCard',
  };

  static const Set<String> allBuiltinComponents = {
    ...atomicComponents,
    ...coreComponents,
    ...headlessPrimitiveComponents,
    ...desktopSupersetComponents,
  };

  static const Set<String> webCommands = {
    'loadUrl',
    'goBack',
    'goForward',
    'reload',
    'stop',
    'setUa',
    'openMedia',
    'clearSiteData',
    'syncCookie',
    'setTabMuted',
    'closeTab',
  };

  static const Set<String> webEmbedEvents = {
    'onUrlChange',
    'onTitleChange',
    'onProgress',
    'onNavigationChange',
    'onNewTab',
    'onError',
    'onMediaDetected',
    'onDownloadRequest',
  };

  static const Set<String> contributionSlots = {
    'toolbar.global',
    'sidebar.panel',
    'player.controlBar',
    'player.moreMenu',
    'player.background',
    'reader.toolbar',
    'file.contextMenu',
    'detail.actions',
  };

  /// 宿主完整可挂载插槽清单（与 `SlotAndExtensionRegistry.allowedSlots` 对齐）
  static const Set<String> hostMountableSlots = {
    'home.surface',
    'home.widgets',
    'home.quickActions',
    'sidebar.nav',
    'sidebar.panel',
    'toolbar.global',
    'player.controlBar',
    'player.moreMenu',
    'player.sidePanel',
    'player.overlay',
    'player.background',
    'player.bottomBar.slot1',
    'player.bottomBar.slot2',
    'player.bottomBar.slot3',
    'player.bottomBar.slot4',
    'reader.toolbar',
    'file.contextMenu',
    'detail.actions',
    'browser.newTab',
    'browser.toolbar',
    'media.pipeline.segment',
    'media.pipeline.manifest',
  };

  static const Set<String> cachePolicies = {'memory', 'swr-disk', 'network-only'};
  static const Set<String> navigateModes = {'push', 'replace'};
  static const Set<String> paginationModes = {'page', 'cursor'};
  static const Set<String> viewerKinds = {'video', 'audio', 'image', 'document', 'novel', 'comic', 'text', 'custom'};
  static const Set<String> audioMediaModes = {'audio', 'music', 'audiobook', 'pingshu', 'radio', 'podcast'};
  static const Set<String> themeContributionLayers = {'skin-tokens', 'component-variant', 'slot-template'};

  static const Set<String> pipelineOperators = {
    'http',
    'federate',
    'hostQuery',
    'jsonExtract',
    'htmlExtract',
    'regexExtract',
    'parsePlaylists',
    'md5',
    'sha256',
    'hmac',
    'aesEncrypt',
    'aesDecrypt',
    'rsaSign',
    'base64',
    'mediaTransform',
    'filter',
    'sort',
    'mapFields',
    'slice',
    'dedup',
    'merge',
    'branch',
    'tryCatch',
    'forEach',
    'mapSteps',
    'callProvider',
    'callRole',
    'callFunction',
    'callHikerRule',
    'optionalScript',
  };

  static const Set<String> actionTypes = {
    'navigate',
    'navigateBack',
    'parallel',
    'fetchPipeline',
    'pollPipeline',
    'setState',
    'setAppState',
    'setPref',
    'submitForm',
    'authChallenge',
    'captureWebCredential',
    'playMedia',
    'openReader',
    'openSearch',
    'enqueueDownload',
    'openCloudShare',
    'openHost',
    'openModal',
    'runFunction',
    'openHikerPage',
    'callRole',
    'webCommand',
    'emitEvent',
    'slotEmit',
    'slotInvoke',
    'toast',
    'openExternal',
  };

  static const Set<String> expressionRoots = {
    'state',
    'appState',
    'computed',
    'route',
    'form',
    'item',
    'event',
    'env',
    'props',
    'slot',
    'index',
    'response',
    'params',
    'source',
    'vars',
    'context',
    'viewer',
    'vault',
    'room',
  };

  static const List<String> ecosystemRoles = kGeneratedEcosystemRoles;

  static const List<String> hostQueryTargets = [
    'mediaCatalog',
    'localVault',
    'listProviders',
    'nodeWorker',
    'pythonSpider',
    'androidJarBridge',
    'lanRpc',
    'resourceStore',
    'jsEval',
    'bytecodeReflect',
    'webviewSniff',
    'desktop',
    'favorites',
    'history',
    'tracking',
    'installedRules',
    'appPrefs',
    'toolkit',
    'hostCapabilities',
    'static',
    'probeUrl',
  ];

  static const Set<String> styleRecipes = {
    'cinema',
    'editorial',
    'bento',
    'glass-minimal',
    'compact-geek',
    'gallery',
  };

  static const Set<String> dataConnectorTemplates = {
    'maccms-json-v10',
    'rest-json-portal',
    'host-media-catalog',
    'federated-vod-matrix',
  };

  static Map<String, dynamic> toGuideMap({String version = 'v4'}) {
    const protocol = 'DeepPage DSL 统一标准 (kind: "DeepApp", schemaVersion: "1.0", dslContract: "v4"，完全兼容历史包)';
    final topLevel = <String>[
      'kind ("DeepApp")',
      'schemaVersion ("1.0")',
      'dslContract ("v4" — 单一统一标准，兼容读取历史 v1/v2/v3 包)',
      'appState? ({ ... } — 包内跨页共享状态，由 setAppState.patch/ops 更新)',
      'app { id, name, version (int), entryPage, description?, author? }',
      'styleRecipe { preset, chrome?, surfaceMode?, brandAccent?, ... }',
      'extendsData? { template, params }',
      'roles? (${ecosystemRoles.join(' | ')})',
      'contributes? { providers?, mcpTools?, slots?, viewers?, themes?, uiAssets? }',
      'exports? { pipelines: { ... } }',
      'components? { <customName>: { propsSchema?, events?, slots?, defaultProps?, root } }',
      'pipelines { <name>: { steps: [ ... ], paramsSchema?, outputContract?, cachePolicy? } }',
      'pages { <pageKey>: { title, targets?, paramsSchema?, state?, computed?, onLoad?, onResume?, pagination?, root } }',
    ];

    const unifiedHighlights = [
      '单一统一协议（不再区分 v1/v2/v3 功能隔离），Electron 与 Flutter 共用同一解释器与安全防线',
      '零 eval 递归下降 AST 表达式 + 35+ 管道 + 平衡 \${...} 扫描 + ReDoS 与原型链污染拦截',
      '增强提取器（regexExtract / JSON \$..key & objectToEntries / HTML [] & children）+ 6 声明式变换 + 结构化控制流（branch / tryCatch / forEach）',
      '支持 page.computed 派生状态、setState.ops 6 类集合算子、具名多插槽与 ExtensionSlot + slotInvoke 双向高交互插件调用',
    ];

    return {
      'version': 'v4',
      'protocol': protocol,
      'neutralityNotice': '仅提供通用组件、算子与结构契约，不包含任何第三方站点脚本',
      'topLevelFields': topLevel,
      'unifiedHighlights': unifiedHighlights,
      'atomicComponents': atomicComponents.toList(),
      'coreComponents': coreComponents.toList(),
      'headlessPrimitiveComponents': headlessPrimitiveComponents.toList(),
      'desktopSupersetComponents': desktopSupersetComponents.toList(),
      'pipelineOperators': pipelineOperators.toList(),
      'actionTypes': actionTypes.toList(),
      'expressionRoots': expressionRoots.toList(),
      'webCommands': webCommands.toList(),
      'webEmbedEvents': webEmbedEvents.toList(),
      'contributionSlots': contributionSlots.toList(),
      'cachePolicies': cachePolicies.toList(),
      'navigateModes': navigateModes.toList(),
      'paginationModes': paginationModes.toList(),
      'viewerKinds': viewerKinds.toList(),
      'audioMediaModes': audioMediaModes.toList(),
      'themeContributionLayers': themeContributionLayers.toList(),
      'ecosystemRoles': ecosystemRoles,
      'hostQueryTargets': hostQueryTargets,
      'styleRecipes': styleRecipes.toList(),
      'dataConnectorTemplates': dataConnectorTemplates.toList(),
      'examples': DeepAppDevExamples.toExamplesMap(),
    };
  }
}
