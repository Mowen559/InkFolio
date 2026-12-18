import 'package:flutter/material.dart';
import 'feature_guide_models.dart';

/// 引导锚点唯一标识常量
class FeatureGuideAnchors {
  FeatureGuideAnchors._();

  static const String titleBarMenu = 'titlebar.menu';
  static const String titleBarSearch = 'titlebar.search';
  static const String homeViewport = 'home.viewport';
  static const String homeFilterBar = 'home.filter_bar';
  static const String homeFirstItem = 'home.first_item';

  static const String workbenchImportBtn = 'workbench.import_btn';
  static const String workbenchMarketBtn = 'workbench.market_btn';

  static const String sidebarProfile = 'sidebar.profile';
  static const String sidebarCheckin = 'sidebar.checkin';
  static const String sidebarAppsSearch = 'sidebar.apps.search';
  static const String sidebarAppsGroup = 'sidebar.apps.group';
  static const String sidebarAppsManage = 'sidebar.apps.manage';
  static const String sidebarAppsList = 'sidebar.apps.list';
  static const String sidebarSecondaryPane = 'sidebar.secondary_pane';

  static const String sidebarNavApps = 'sidebar.nav.apps';
  static const String sidebarNavSources = 'sidebar.nav.sources';
  static const String sidebarNavHistory = 'sidebar.nav.history';
  static const String sidebarNavDownloads = 'sidebar.nav.downloads';
  static const String sidebarNavRepo = 'sidebar.nav.repo';
  static const String sidebarNavCapabilities = 'sidebar.nav.capabilities';
  static const String sidebarNavShare = 'sidebar.nav.share';
  static const String sidebarNavInvite = 'sidebar.nav.invite';
  static const String sidebarNavMore = 'sidebar.nav.more';
  static const String sidebarNavGuide = 'sidebar.nav.guide';
  static const String sidebarNavFeedback = 'sidebar.nav.feedback';
  static const String sidebarNavSponsor = 'sidebar.nav.sponsor';
  static const String sidebarNavSettings = 'sidebar.nav.settings';

  static const String settingsAgentMcp = 'settings.agent_mcp';
  static const String agentMcpEnabled = 'agent_mcp.enabled';
  static const String agentMcpAllowLan = 'agent_mcp.allow_lan';
  static const String agentMcpCopyConfig = 'agent_mcp.copy_config';

  static const String rulesAddMenu = 'rules.add_menu';
  static const String rulesEmptyRepoBtn = 'rules.empty.repo_btn';
  static const String rulesEmptyImportBtn = 'rules.empty.import_btn';
  static const String rulesEmptyCreateBtn = 'rules.empty.create_btn';

  static const String ruleImportInput = 'rule_import.input';
  static const String ruleImportPasteBtn = 'rule_import.paste_btn';
  static const String ruleImportConfirmBtn = 'rule_import.confirm_btn';
}

/// 无 GlobalKey 冲突的声明式引导锚点包装组件（支持多路由栈并发安全注册）
class FeatureGuideAnchor extends StatefulWidget {
  final String anchorId;
  final Widget child;
  final bool enabled;

  const FeatureGuideAnchor({
    super.key,
    required this.anchorId,
    required this.child,
    this.enabled = true,
  });

  @override
  State<FeatureGuideAnchor> createState() => _FeatureGuideAnchorState();
}

class _FeatureGuideAnchorState extends State<FeatureGuideAnchor> {
  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      FeatureGuideAnchorRegistry.instance
          .attachContext(widget.anchorId, context);
    }
  }

  @override
  void didUpdateWidget(covariant FeatureGuideAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anchorId != widget.anchorId ||
        oldWidget.enabled != widget.enabled) {
      if (oldWidget.enabled) {
        FeatureGuideAnchorRegistry.instance
            .detachContext(oldWidget.anchorId, context);
      }
      if (widget.enabled) {
        FeatureGuideAnchorRegistry.instance
            .attachContext(widget.anchorId, context);
      }
    }
  }

  @override
  void dispose() {
    if (widget.enabled) {
      FeatureGuideAnchorRegistry.instance
          .detachContext(widget.anchorId, context);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 聚光灯锚点注册表与跨组件引导协调信号中心
class FeatureGuideAnchorRegistry {
  static final FeatureGuideAnchorRegistry instance =
      FeatureGuideAnchorRegistry._();
  FeatureGuideAnchorRegistry._();

  final Map<String, GlobalKey> _keys = <String, GlobalKey>{};
  final Map<String, List<BuildContext>> _contexts =
      <String, List<BuildContext>>{};

  /// 引导控制器请求侧边栏切换功能分区（由 HikerAccordionSidebar 监听响应）
  final ValueNotifier<String?> requestedSidebarSection =
      ValueNotifier<String?>(null);

  /// 外部页面（如 SyncPage 设置中心）请求在 HomePage 启动指定引导流
  final ValueNotifier<({GuideChapter? chapter, int nonce})?>
      pendingGuideRequest =
      ValueNotifier<({GuideChapter? chapter, int nonce})?>(null);

  int _requestNonce = 0;

  void requestSidebarSection(String? sectionName) {
    if (requestedSidebarSection.value == sectionName && sectionName != null) {
      requestedSidebarSection.value = null;
    }
    requestedSidebarSection.value = sectionName;
  }

  void requestStartGuide({GuideChapter? chapter}) {
    pendingGuideRequest.value = (chapter: chapter, nonce: ++_requestNonce);
  }

  void attachContext(String anchorId, BuildContext context) {
    final list = _contexts.putIfAbsent(anchorId, () => <BuildContext>[]);
    if (!list.contains(context)) list.add(context);
  }

  void detachContext(String anchorId, BuildContext context) {
    final list = _contexts[anchorId];
    if (list == null) return;
    list.remove(context);
    if (list.isEmpty) _contexts.remove(anchorId);
  }

  GlobalKey keyFor(String anchorId) => _keys.putIfAbsent(
      anchorId, () => GlobalKey(debugLabel: 'guide_$anchorId'));

  GlobalKey? maybeKey(String anchorId) => _keys[anchorId];

  BuildContext? _resolveActiveContext(String anchorId) {
    final ctxList = _contexts[anchorId];
    if (ctxList != null && ctxList.isNotEmpty) {
      for (var i = ctxList.length - 1; i >= 0; i--) {
        final ctx = ctxList[i];
        if (!ctx.mounted) continue;
        final route = ModalRoute.of(ctx);
        if (route == null || route.isCurrent) return ctx;
      }
      for (var i = ctxList.length - 1; i >= 0; i--) {
        if (ctxList[i].mounted) return ctxList[i];
      }
    }
    final keyCtx = _keys[anchorId]?.currentContext;
    return (keyCtx != null && keyCtx.mounted) ? keyCtx : null;
  }

  /// Resolves the top visible page route so a root-overlay tutorial can guard
  /// back navigation even though the overlay entry is outside that route.
  ModalRoute<dynamic>? get activeModalRoute {
    for (final contexts in _contexts.values) {
      for (var i = contexts.length - 1; i >= 0; i--) {
        final context = contexts[i];
        if (!context.mounted) continue;
        final route = ModalRoute.of(context);
        if (route?.isCurrent == true) return route;
      }
    }
    return null;
  }

  /// 解析当前锚点在全局屏幕坐标系中的边界矩形
  Rect? resolveTargetRect(String anchorId) {
    final ctx = _resolveActiveContext(anchorId);
    if (ctx == null || !ctx.mounted) return null;
    final renderObj = ctx.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize || !renderObj.attached) {
      return null;
    }
    final size = renderObj.size;
    if (size.isEmpty) return null;
    final offset = renderObj.localToGlobal(Offset.zero);
    return offset & size;
  }

  /// 尝试将锚点滚入可视区域后再解析屏幕矩形
  Future<Rect?> ensureVisibleAndResolveRect(
    String anchorId, {
    Duration scrollDuration = const Duration(milliseconds: 180),
  }) async {
    BuildContext? ctx = _resolveActiveContext(anchorId);
    for (var attempt = 0;
        attempt < 3 && (ctx == null || !ctx.mounted);
        attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      ctx = _resolveActiveContext(anchorId);
    }
    if (ctx != null && ctx.mounted && Scrollable.maybeOf(ctx) != null) {
      try {
        await Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: scrollDuration,
          curve: Curves.easeOutCubic,
        );
        await Future<void>.delayed(const Duration(milliseconds: 32));
      } catch (_) {}
    }
    return resolveTargetRect(anchorId);
  }

  @visibleForTesting
  void clearForTest() {
    _keys.clear();
    _contexts.clear();
    requestedSidebarSection.value = null;
    pendingGuideRequest.value = null;
  }
}
