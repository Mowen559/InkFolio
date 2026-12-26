import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/bootstrap/data_bootstrap_coordinator.dart';
import '../../../core/bootstrap/data_bootstrap_manifest_client.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/database/app_database.dart';
import '../../../core/guide/feature_guide_anchor_registry.dart';
import '../../../core/guide/feature_guide_models.dart';
import '../../../core/guide/feature_guide_scripts.dart';
import '../../../core/navigation/safe_navigator.dart';
import '../../../domain/models/rule.dart';
import '../../components/guide/feature_guide_hub_dialog.dart';
import '../../components/guide/feature_spotlight_overlay.dart';
import '../../components/market_onboarding_dialog.dart';
import '../../components/post_update_changelog_gate.dart';
import '../../toolkits/data_bootstrap_wizard_page.dart';
import '../market_page.dart';
import '../sync/agent_bridge_subpage.dart';
import '../sync/startup_support_dialog.dart';
import '../rules/hiker_file_import_helper.dart';
import '../rules/rule_import_dialog.dart';
import '../rules_manager_page.dart';
import '../search_page.dart';

/// 主页向导动作回调聚合参数对象
class HomeGuideActions {
  final Future<void> Function() onReloadRules;
  final ValueChanged<HikerRule> onSwitchRule;
  final HikerRule? Function() currentRule;
  final bool Function() hasRules;
  final bool Function() isSidebarOpen;
  final bool Function()? isSidebarVisible;
  final VoidCallback openSidebar;
  final VoidCallback closeSidebar;
  final VoidCallback? openSettings;

  const HomeGuideActions({
    required this.onReloadRules,
    required this.onSwitchRule,
    required this.currentRule,
    required this.hasRules,
    required this.isSidebarOpen,
    this.isSidebarVisible,
    required this.openSidebar,
    required this.closeSidebar,
    this.openSettings,
  });
}

class _GuideDemoSession {
  final ModalRoute<dynamic>? homeRoute;
  bool pushedRulesManager = false;
  bool openedImportDialog = false;
  bool pushedMcpSettingsPage = false;

  _GuideDemoSession(this.homeRoute);
}

/// 首页新手功能引导协调器：串联冷启动弹窗时序、跨页面动作联动与演示路由回收
class HomeFeatureGuideHelper {
  HomeFeatureGuideHelper._();

  static const String keyBootstrapPrompted = 'sys_data_bootstrap_prompted_v1';
  static bool _isPrompting = false;

  /// 冷启动顺序执行：先等待更新日志门禁关闭，再串联仓库推荐安装、五域初始化向导与首次功能引导中心
  static Future<void> runColdStartSequence(
    BuildContext context,
    HomeGuideActions actions, {
    Future<void> Function()? waitChangelogOverride,
    Future<void> Function(BuildContext ctx)? marketOnboardingOverride,
    Future<String> Function()? repoUrlResolverOverride,
    Future<void> Function(BuildContext ctx)? bootstrapWizardOpenerOverride,
    Future<bool> Function(BuildContext ctx)? startupSupportOpenerOverride,
  }) async {
    if (!AppSettings.instance.hasAcceptedUserAgreement) return;
    await (waitChangelogOverride ?? PostUpdateChangelogGate.waitUntilIdle)();
    if (!context.mounted) return;
    if (marketOnboardingOverride != null) {
      await marketOnboardingOverride(context);
    } else {
      await MarketOnboardingDialog.runIfNeeded(context,
          onInstalled: () => unawaited(actions.onReloadRules()));
    }
    if (!context.mounted) return;
    await _maybeRunDataBootstrapWizard(
      context,
      repoUrlResolverOverride: repoUrlResolverOverride,
      bootstrapWizardOpenerOverride: bootstrapWizardOpenerOverride,
    );
    if (!context.mounted) return;
    if (AppSettings.instance.hasCompletedFeatureGuide) {
      if (FeatureSpotlightOverlay.isShowing ||
          ModalRoute.of(context)?.isCurrent == false) return;
      await (startupSupportOpenerOverride ?? StartupSupportDialog.showIfNeeded)(context);
      return;
    }
    if (_isPrompting ||
        FeatureSpotlightOverlay.isShowing ||
        ModalRoute.of(context)?.isCurrent == false) return;

    _isPrompting = true;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!context.mounted || AppSettings.instance.hasCompletedFeatureGuide) {
        return;
      }
      if (ModalRoute.of(context)?.isCurrent == false) return;
      await openGuideHub(context, actions);
    } finally {
      _isPrompting = false;
    }
  }

  static Future<void> _maybeRunDataBootstrapWizard(
    BuildContext context, {
    Future<String> Function()? repoUrlResolverOverride,
    Future<void> Function(BuildContext ctx)? bootstrapWizardOpenerOverride,
  }) async {
    if (DataBootstrapCoordinator.instance.hasCompletedArtifacts) return;
    try {
      if (AppDatabase.instance.isDatabaseOpen &&
          (await AppDatabase.instance.getVar(keyBootstrapPrompted)) == '1') {
        return;
      }
    } catch (_) {}
    final repoUrl = await (repoUrlResolverOverride ?? DataBootstrapManifestClient.resolveConfiguredRepoUrl)();
    if (repoUrl.trim().isEmpty || !context.mounted) return;
    if (FeatureSpotlightOverlay.isShowing || ModalRoute.of(context)?.isCurrent == false) return;
    try {
      if (AppDatabase.instance.isDatabaseOpen) {
        await AppDatabase.instance.putVar(keyBootstrapPrompted, '1');
      }
    } catch (_) {}
    if (!context.mounted) return;
    if (bootstrapWizardOpenerOverride != null) {
      await bootstrapWizardOpenerOverride(context);
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const DataBootstrapWizardPage(isOnboardingFlow: true)),
      );
    }
  }

  /// 响应外部页面（如设置/侧边栏）发起的引导启动请求
  static void handlePendingRequest(
    BuildContext context, {
    required bool mounted,
    required VoidCallback ensureHomeTab,
    required HomeGuideActions Function() actionsBuilder,
  }) {
    final req = FeatureGuideAnchorRegistry.instance.pendingGuideRequest.value;
    if (!mounted || req == null) return;
    ensureHomeTab();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.mounted) return;
      final actions = actionsBuilder();
      unawaited(req.chapter == null
          ? openGuideHub(context, actions)
          : startTour(context, actions, chapter: req.chapter));
    });
  }

  /// 打开「新手功能引导中心」弹窗，允许开启全程引导、单篇专题引导或五域数据初始化向导
  static Future<void> openGuideHub(
      BuildContext context, HomeGuideActions actions) {
    return FeatureGuideHubDialog.show(
      context,
      hasActiveRules: actions.hasRules(),
      onStartFullTour: () => startTour(context, actions),
      onStartChapter: (chapter) =>
          startTour(context, actions, chapter: chapter),
      onOpenBootstrapWizard: () {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const DataBootstrapWizardPage()),
        );
      },
      onDismiss: () =>
          unawaited(AppSettings.instance.markFeatureGuideCompleted()),
    );
  }

  /// 启动指定专题（chapter == null 时按导入 → 使用 → 侧边栏全程连贯联动）
  static Future<void> startTour(
    BuildContext context,
    HomeGuideActions actions, {
    GuideChapter? chapter,
  }) async {
    final offlineOnly = CloudAuthService.instance.isOfflineOnlyMode;
    final activeRules = actions.hasRules();
    final steps = chapter == null
        ? FeatureGuideScripts.fullTourSteps(
            isOfflineOnly: offlineOnly, hasActiveRules: activeRules)
        : FeatureGuideScripts.stepsForChapter(chapter,
            isOfflineOnly: offlineOnly,
            hasActiveRules: activeRules,
            mcpEnabled: AppSettings.instance.enableAgentMcpServer,
            allowLan: AppSettings.instance.enableLanAgentBridge);
    if (steps.isEmpty || !context.mounted) return;

    final session = _GuideDemoSession(ModalRoute.of(context));
    final focusBeforeGuide = FocusManager.instance.primaryFocus;

    await FeatureSpotlightOverlay.show(
      context,
      steps: steps,
      onPrepareStep: (step) => _prepareStep(context, step, actions, session),
      onQuickAction: (step) => _dispatchQuickAction(context, step, actions),
      onCleanup: () => _cleanupSession(context, actions, session),
      onCompleted: () =>
          unawaited(AppSettings.instance.markFeatureGuideCompleted()),
      onSkipped: () =>
          unawaited(AppSettings.instance.markFeatureGuideCompleted()),
    );
    if (context.mounted && focusBeforeGuide?.context?.mounted == true) {
      focusBeforeGuide!.requestFocus();
    }
  }

  static Future<void> _prepareStep(
    BuildContext context,
    FeatureGuideStep step,
    HomeGuideActions actions,
    _GuideDemoSession session,
  ) async {
    if (!context.mounted) return;
    final isSidebarStep = step.chapter == GuideChapter.sidebarGuide ||
        step.id == 'import_repo_sidebar' ||
        step.id == 'usage_pick_rule' ||
        step.id == 'mcp_open_settings';
    final isImportDialogStep = step.id.startsWith('import_dialog_');
    final isRulesManagerStep = step.id == 'import_empty_repo' ||
        step.id == 'import_empty_cmd' ||
        step.id == 'import_manager_add';

    if (isSidebarStep) {
      await _cleanupDemoRoutes(context, session);
      if (!actions.isSidebarOpen()) {
        actions.openSidebar();
        await Future<void>.delayed(const Duration(milliseconds: 280));
      }
      if (step.sidebarSectionName != null) {
        FeatureGuideAnchorRegistry.instance
            .requestSidebarSection(step.sidebarSectionName);
        await WidgetsBinding.instance.endOfFrame;
      }
      return;
    }

    if (step.id == 'mcp_local_enable' || step.id == 'mcp_local_enabled') {
      await _prepareMcpSettingsPage(context, session);
      return;
    }

    if (step.id == 'mcp_open_gateway') {
      final anchors = FeatureGuideAnchorRegistry.instance;
      if (anchors.resolveTargetRect(FeatureGuideAnchors.settingsAgentMcp) ==
          null) {
        actions.openSettings?.call();
      }
      if (actions.isSidebarVisible?.call() ?? actions.isSidebarOpen()) {
        if (actions.isSidebarOpen()) {
          actions.closeSidebar();
        }
        await Future<void>.delayed(const Duration(milliseconds: 260));
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted) return;
      // Arm route cleanup before the user opens the gateway from this step.
      session.pushedMcpSettingsPage = true;
      await anchors
          .ensureVisibleAndResolveRect(FeatureGuideAnchors.settingsAgentMcp);
      await WidgetsBinding.instance.endOfFrame;
      if (context.mounted) FeatureSpotlightOverlay.bringToFront();
      return;
    }

    if (actions.isSidebarVisible?.call() ?? actions.isSidebarOpen()) {
      if (actions.isSidebarOpen()) actions.closeSidebar();
      await Future<void>.delayed(const Duration(milliseconds: 260));
    }
    if (!context.mounted) return;

    if (isRulesManagerStep || isImportDialogStep) {
      if (!session.pushedRulesManager) {
        session.pushedRulesManager = true;
        unawaited(Navigator.of(context)
            .push(MaterialPageRoute(
          builder: (c) => RulesManagerPage(
            initialRules: actions.hasRules() ? null : const [],
            reloadAfterSeed: true,
            onRuleSelected: (r) {
              SafeNavigator.safePop(c);
              actions.onSwitchRule(r);
            },
          ),
        ))
            .whenComplete(() {
          session.pushedRulesManager = false;
          session.openedImportDialog = false;
        }));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        FeatureSpotlightOverlay.bringToFront();
      }
      if (!context.mounted) return;

      if (isImportDialogStep && !session.openedImportDialog) {
        session.openedImportDialog = true;
        RuleImportDialog.showImportDialog(
          context: context,
          onReloadRules: actions.onReloadRules,
          onOpenRule: actions.onSwitchRule,
          autofocusInput: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 240));
        FeatureSpotlightOverlay.bringToFront();
      } else if (!isImportDialogStep && session.openedImportDialog) {
        await Navigator.of(context, rootNavigator: true).maybePop();
        session.openedImportDialog = false;
        await Future<void>.delayed(const Duration(milliseconds: 180));
        FeatureSpotlightOverlay.bringToFront();
      }
      return;
    }

    await _cleanupDemoRoutes(context, session);
  }

  static Future<void> _prepareMcpSettingsPage(
    BuildContext context,
    _GuideDemoSession session,
  ) async {
    final anchors = FeatureGuideAnchorRegistry.instance;
    await WidgetsBinding.instance.endOfFrame;
    if (!context.mounted) return;

    if (anchors.resolveTargetRect(FeatureGuideAnchors.agentMcpEnabled) ==
        null) {
      session.pushedMcpSettingsPage = true;
      unawaited(Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const AgentBridgeSubpage(),
      )));
    } else {
      session.pushedMcpSettingsPage = true;
    }

    await Future<void>.delayed(const Duration(milliseconds: 320));
    if (context.mounted) FeatureSpotlightOverlay.bringToFront();
  }

  static Future<void> _cleanupDemoRoutes(
    BuildContext context,
    _GuideDemoSession session, {
    bool includeMcpSettingsPage = false,
  }) async {
    if (!context.mounted) return;
    final hasMcpSettingsPage = includeMcpSettingsPage &&
        session.pushedMcpSettingsPage &&
        FeatureGuideAnchorRegistry.instance
                .resolveTargetRect(FeatureGuideAnchors.agentMcpEnabled) !=
            null;
    if (session.openedImportDialog ||
        session.pushedRulesManager ||
        hasMcpSettingsPage) {
      final homeRoute = session.homeRoute;
      if (homeRoute != null) {
        Navigator.of(context, rootNavigator: true)
            .popUntil((r) => r == homeRoute || r.isFirst);
      } else {
        if (session.openedImportDialog) {
          await Navigator.of(context, rootNavigator: true).maybePop();
        }
        if (context.mounted && session.pushedRulesManager) {
          await Navigator.of(context).maybePop();
        }
      }
      session.openedImportDialog = false;
      session.pushedRulesManager = false;
      session.pushedMcpSettingsPage = false;
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (FeatureSpotlightOverlay.isShowing) {
        FeatureSpotlightOverlay.bringToFront();
      }
    }
  }

  static Future<void> _cleanupSession(
    BuildContext context,
    HomeGuideActions actions,
    _GuideDemoSession session,
  ) async {
    await _cleanupDemoRoutes(context, session, includeMcpSettingsPage: true);
    if (actions.isSidebarOpen()) actions.closeSidebar();
  }

  static Future<void> _dispatchQuickAction(
    BuildContext context,
    FeatureGuideStep step,
    HomeGuideActions actions,
  ) async {
    unawaited(AppSettings.instance.markFeatureGuideCompleted());
    if (!context.mounted) return;
    switch (step.quickAction) {
      case GuideQuickAction.openMarket:
        await Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const MarketPage()));
      case GuideQuickAction.openRuleImportDialog:
        RuleImportDialog.showImportDialog(
          context: context,
          onReloadRules: actions.onReloadRules,
          onOpenRule: actions.onSwitchRule,
        );
      case GuideQuickAction.openRulesManager:
      case GuideQuickAction.openRuleEditor:
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (c) => RulesManagerPage(
            onRuleSelected: (r) {
              SafeNavigator.safePop(c);
              actions.onSwitchRule(r);
            },
          ),
        ));
      case GuideQuickAction.openFileImport:
        await HikerFileImportHelper.pickAndImportFile(
          context: context,
          onImported: actions.onReloadRules,
          onOpenRule: actions.onSwitchRule,
        );
      case GuideQuickAction.openSearch:
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => SearchPage(rule: actions.currentRule())));
      case GuideQuickAction.openSidebar:
        actions.openSidebar();
      case null:
        break;
    }
  }
}
