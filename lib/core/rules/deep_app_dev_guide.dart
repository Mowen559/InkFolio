import '../agent/generated_ui_kit_blocks.g.dart';
import 'deep_app_dev_examples.dart';

/// 墨海原生 DeepPage DSL v1 / v2 / v3 开发速查指南数据（与 packages/deep-page-dsl/src/schema.js 对齐，严格中立）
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
    'toast',
    'openExternal',
  };

  static const Set<String> expressionRoots = {
    'state',
    'appState',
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

  static Map<String, dynamic> toGuideMap({String version = 'all'}) {
    final normVer = version.trim().toLowerCase();
    final isV1Only = normVer == 'v1';
    final isV2Only = normVer == 'v2';
    final isV3Only = normVer == 'v3';
    final protocol = isV1Only
        ? 'DeepPage DSL v1 (kind: "DeepApp", schemaVersion: "1.0")'
        : isV2Only
            ? 'DeepPage DSL v2 (kind: "DeepApp", schemaVersion: "1.0", dslContract: "v2")'
            : isV3Only
                ? 'DeepPage DSL v3 (kind: "DeepApp", schemaVersion: "1.0", dslContract: "v3")'
                : 'DeepPage DSL v1 / v2 / v3 (kind: "DeepApp", schemaVersion: "1.0", 可选 dslContract: "v2"|"v3")';

    final topLevel = <String>[
      'kind ("DeepApp")',
      'schemaVersion ("1.0")',
      if (!isV1Only) 'dslContract? ("v2" | "v3" — 声明启用强契约多页、自由编排与声明式算子)',
      if (!isV1Only) 'appState? ({ ... } — v2/v3 包内跨页共享状态，由 setAppState.patch 更新)',
      'app { id, name, version (int), entryPage, description?, author? }',
      'styleRecipe { preset, chrome?, surfaceMode?, brandAccent?, ... }',
      'extendsData? { template, params }',
      'roles? (${ecosystemRoles.join(' | ')})',
      'contributes? { providers?, mcpTools?, slots?, viewers?, themes? }',
      'exports? { pipelines: { ... } }',
      'components? { <customName>: { defaultProps?, root } }',
      'pipelines { <name>: { steps: [ ... ], paramsSchema?, outputContract? } }',
      'pages { <pageKey>: { title, targets?, ${!isV1Only ? 'paramsSchema?, onResume?, ' : ''}state?, onEnter?, onLoad?, root } }',
    ];

    return {
      'version': isV1Only ? 'v1' : (isV2Only ? 'v2' : (isV3Only ? 'v3' : 'all')),
      'protocol': protocol,
      'neutralityNotice': '仅提供通用组件、算子与结构契约，不包含任何第三方站点脚本',
      'topLevelFields': topLevel,
      if (!isV1Only)
        'v2ContractHighlights': const [
          '顶层声明 dslContract: "v2" 启用强契约门禁（保留 schemaVersion: "1.0" 向后兼容）',
          '页面 paramsSchema.required 校验 navigate 必传参数；支持 navigate.mode ("push"|"replace")、navigateBack 与 onResume',
          'setState / setAppState 必须提供非空 patch 对象；支持 parallel 并行动作与组件级 pagination / errorTo',
        ],
      if (isV3Only || normVer == 'all' || normVer.isEmpty)
        'v3ContractHighlights': const [
          '顶层声明 dslContract: "v3"（包含 v2 全部强契约能力），支持 TopTabs / BottomNav / 无壳自由 Page 编排',
          '支持受控流程节点 If (thenChild/elseChild)、Match (cases/defaultCase)、Repeat (bind + itemTemplate)',
          '支持 6 个零 JS 纯声明式数据变换算子：filter / sort / mapFields / slice / dedup / merge',
          '支持 WebEmbed + webCommand 浏览器运行时组件，以及 styleRecipe.brandAccent 安全品牌强调色',
        ],
      'atomicComponents': atomicComponents.toList(),
      'coreComponents': coreComponents.toList(),
      'v3OnlyComponents': v3OnlyComponents.toList(),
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
