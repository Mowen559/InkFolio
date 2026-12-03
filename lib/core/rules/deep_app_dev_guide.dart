import 'deep_app_dev_examples.dart';

/// 墨海原生 DeepPage DSL v1 开发速查指南数据（100% 中立结构规范，零第三方业务脚本）
class DeepAppDevGuide {
  DeepAppDevGuide._();

  static const Set<String> atomicComponents = {
    'Box',
    'Row',
    'Column',
    'Stack',
    'Image',
    'Text',
    'Badge',
    'IconButton',
    'Spacer',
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
    'HeroBanner',
    'DetailHeader',
    'EpisodeMatrix',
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
  };

  static const Set<String> desktopSupersetComponents = {
    'BentoBoard',
    'ProDataTable',
    'ChartCard',
  };

  static const Set<String> allBuiltinComponents = {
    ...atomicComponents,
    ...coreComponents,
    ...desktopSupersetComponents,
  };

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
    'callProvider',
    'optionalScript',
  };

  static const Set<String> actionTypes = {
    'navigate',
    'fetchPipeline',
    'setState',
    'setPref',
    'submitForm',
    'authChallenge',
    'playMedia',
    'openReader',
    'openSearch',
    'enqueueDownload',
    'openCloudShare',
    'openHost',
    'openModal',
    'toast',
    'openExternal',
  };

  static const Set<String> expressionRoots = {
    'state',
    'route',
    'form',
    'item',
    'event',
    'env',
    'props',
    'index',
    'response',
    'params',
    'source',
  };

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

  static Map<String, dynamic> toGuideMap() {
    return {
      'protocol': 'DeepPage DSL v1 (kind: "DeepApp", schemaVersion: "1.0")',
      'neutralityNotice': '仅提供通用组件、算子与结构契约，不包含任何第三方站点脚本',
      'topLevelFields': [
        'kind ("DeepApp")',
        'schemaVersion ("1.0")',
        'app { id, name, version (int), entryPage, description?, author? }',
        'styleRecipe { preset, chrome?, surfaceMode?, ... }',
        'extendsData? { template, params }',
        'roles? (searchable-source | stream-resolver | danmaku-provider | lyrics-provider | subtitle-provider)',
        'exports? { pipelines: { ... } }',
        'components? { <customName>: { defaultProps?, root } }',
        'pipelines { <name>: { steps: [ ... ] } }',
        'pages { <pageKey>: { title, targets?, state?, onEnter?, root } }',
      ],
      'atomicComponents': atomicComponents.toList(),
      'coreComponents': coreComponents.toList(),
      'desktopSupersetComponents': desktopSupersetComponents.toList(),
      'pipelineOperators': pipelineOperators.toList(),
      'actionTypes': actionTypes.toList(),
      'expressionRoots': expressionRoots.toList(),
      'styleRecipes': styleRecipes.toList(),
      'dataConnectorTemplates': dataConnectorTemplates.toList(),
      'examples': DeepAppDevExamples.toExamplesMap(),
    };
  }
}
