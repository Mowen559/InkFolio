import '../../domain/dsl/deep_page_models.dart';
import 'netdisk_provider_catalog.dart';

/// 存量用户快照兼容升级辅助（客户端严禁硬编码或预置任何内置工具包/业务规则）
class BuiltinToolkitRegistry {
  BuiltinToolkitRegistry._();

  static DeepAppPackage? findById(String appId) => null;

  /// 若本地持久化快照版本号低于客户端内置工具包版本号，自动升级至内置最新版；
  /// 对于已导入的《影客》/《网盘解析工具包》等壳模板，同步将其设置页网盘分组扩展至全部八大网盘。
  static DeepAppPackage preferNewerBuiltinIfOutdated(DeepAppPackage candidate) {
    final builtin = findById(candidate.id);
    if (builtin != null && builtin.version > candidate.version) {
      return builtin;
    }
    return _syncEmbeddedNetdiskAccountNodes(candidate);
  }

  static DeepAppPackage _syncEmbeddedNetdiskAccountNodes(DeepAppPackage pkg) {
    var changed = false;
    final nextPages = <String, DeepPageDefinition>{};
    pkg.pages.forEach((pageKey, pageDef) {
      var pageChanged = false;
      final nextRoot = _rewriteNetdiskUiNode(pageDef.root, () {
        changed = true;
        pageChanged = true;
      });
      if (!pageChanged) {
        nextPages[pageKey] = pageDef;
      } else {
        final nextState = Map<String, dynamic>.from(pageDef.state);
        for (final stateKey in ['netdiskAccounts', 'statuses']) {
          if (nextState[stateKey] is Map) {
            final stMap = Map<String, dynamic>.from(nextState[stateKey] as Map);
            for (final meta in kNetdiskProviderCatalog.values) {
              stMap.putIfAbsent(meta.provider, () => const {'loggedIn': false, 'statusText': '未登录'});
            }
            nextState[stateKey] = stMap;
          }
        }
        nextPages[pageKey] = DeepPageDefinition(
          title: pageDef.title,
          targets: pageDef.targets,
          state: nextState,
          onLoad: pageDef.onLoad,
          onReachBottom: pageDef.onReachBottom,
          root: nextRoot,
        );
      }
    });
    if (!changed) return pkg;
    return DeepAppPackage(
      id: pkg.id,
      name: pkg.name,
      version: pkg.version,
      entryPage: pkg.entryPage,
      dslContract: pkg.dslContract,
      appState: pkg.appState,
      styleRecipe: pkg.styleRecipe,
      roles: pkg.roles,
      protocols: pkg.protocols,
      exports: pkg.exports,
      contributes: pkg.contributes,
      components: pkg.components,
      functions: pkg.functions,
      pipelines: pkg.pipelines,
      pipelineMeta: pkg.pipelineMeta,
      pages: nextPages,
    );
  }

  static DeepNodeDefinition _rewriteNetdiskUiNode(
    DeepNodeDefinition node,
    void Function() markChanged,
  ) {
    var nextProps = node.props;
    var nextChildren = node.children;
    final catalogKeys = kNetdiskProviderCatalog.keys.toList();

    if (node.id == 'settings_group_netdisk' || node.id == 'nd_grp_accounts') {
      final isShell = node.id == 'settings_group_netdisk';
      final existingProviders = node.children
          .map((c) => c.onClick.isNotEmpty ? '${c.onClick.first['provider'] ?? ''}'.trim() : '')
          .where((p) => p.isNotEmpty)
          .toList();
      if (existingProviders.length != catalogKeys.length ||
          catalogKeys.any((k) => !existingProviders.contains(k))) {
        nextChildren = [
          for (final meta in kNetdiskProviderCatalog.values)
            DeepNodeDefinition.fromJson(_buildNetdiskRowJson(
              meta,
              idPrefix: isShell ? 'set_row_netdisk' : 'nd_acc',
              statusExpr: isShell ? 'state.netdiskAccounts' : 'state.statuses',
              reloadPipeline: isShell ? 'loadNetdiskAccounts' : 'getAccountStatuses',
              assignTo: isShell ? 'state.netdiskAccounts' : 'state.statuses',
            )),
        ];
        markChanged();
      }
    } else if (node.id == 'set_row_netdisk_app') {
      const targetSub = '打开独立「网盘账号」小程序管理夸克 / UC / 百度 / 阿里 / 迅雷 / 115 / 天翼 / 123 云盘';
      if (node.props['subtitle'] != targetSub) {
        nextProps = {...node.props, 'subtitle': targetSub};
        markChanged();
      }
    } else if (node.id == 'settings_lbl_netdisk_note') {
      const targetNote = '支持夸克、UC、百度、阿里云盘、迅雷、115、天翼、123 云盘登录；部分 TVBox 分享线路依赖本机登录凭据，绝不上云。';
      if (node.props['text'] != targetNote) {
        nextProps = {...node.props, 'text': targetNote};
        markChanged();
      }
    } else if (node.id == 'nd_lbl_footer') {
      const targetFooter = '支持夸克、UC、百度、阿里云盘、迅雷、115、天翼、123 云盘直链解析及 WebDAV / AList 挂载，登录凭据只保存在本机。';
      if (node.props['text'] != targetFooter) {
        nextProps = {...node.props, 'text': targetFooter};
        markChanged();
      }
    }

    if (identical(nextChildren, node.children) && node.children.isNotEmpty) {
      final rewritten = [for (final c in node.children) _rewriteNetdiskUiNode(c, markChanged)];
      nextChildren = rewritten;
    }

    return DeepNodeDefinition(
      id: node.id,
      type: node.type,
      variant: node.variant,
      props: nextProps,
      bind: node.bind,
      pagination: node.pagination,
      visibleWhen: node.visibleWhen,
      itemTemplate: node.itemTemplate,
      mobileFallback: node.mobileFallback,
      onClick: node.onClick,
      onRemove: node.onRemove,
      onChange: node.onChange,
      onSubmit: node.onSubmit,
      onRefresh: node.onRefresh,
      onLoadMore: node.onLoadMore,
      children: nextChildren,
    );
  }

  static Map<String, dynamic> _buildNetdiskRowJson(
    NetdiskProviderMeta meta, {
    required String idPrefix,
    required String statusExpr,
    required String reloadPipeline,
    required String assignTo,
  }) =>
      {
        'id': '${idPrefix}_${meta.provider}',
        'type': 'ListRow',
        'props': {
          'icon': 'cloud',
          'iconColor': meta.iconColor,
          'title': meta.title,
          'trailing': '\${$statusExpr.${meta.provider}.statusText}',
        },
        'onClick': [
          {'type': 'openHost', 'target': 'toolkitNetdiskAccount', 'provider': meta.provider},
          {'type': 'fetchPipeline', 'pipeline': reloadPipeline, 'assignTo': assignTo},
        ],
      };
}
