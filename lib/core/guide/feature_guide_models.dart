import 'package:flutter/material.dart';

/// 新手功能引导三大专题章节
enum GuideChapter {
  importGuide,
  usageGuide,
  sidebarGuide,
  mcpSetup,
}

extension GuideChapterMeta on GuideChapter {
  String get title => switch (this) {
        GuideChapter.importGuide => '小程序导入',
        GuideChapter.usageGuide => '小程序使用',
        GuideChapter.sidebarGuide => '侧边栏全功能',
        GuideChapter.mcpSetup => 'MCP 接入',
      };

  String get subtitle => switch (this) {
        GuideChapter.importGuide => '自动带您定位仓库、+ 菜单与口令/文件导入按钮',
        GuideChapter.usageGuide => '连贯体验菜单切源、搜索、筛选与内容卡片入口',
        GuideChapter.sidebarGuide => '双栏真实联动：逐项高亮并展示右侧对应面板',
        GuideChapter.mcpSetup => '开启本地服务、设置局域网并复制 MCP 配置',
      };

  IconData get icon => switch (this) {
        GuideChapter.importGuide => Icons.download_for_offline_outlined,
        GuideChapter.usageGuide => Icons.explore_outlined,
        GuideChapter.sidebarGuide => Icons.view_sidebar_outlined,
        GuideChapter.mcpSetup => Icons.hub_outlined,
      };
}

/// 引导卡片上的快捷实操动作类型
enum GuideQuickAction {
  openMarket,
  openRuleImportDialog,
  openRulesManager,
  openFileImport,
  openRuleEditor,
  openSearch,
  openSidebar,
}

/// 单个引导步骤定义（支持真实控件穿透点击、动态指向提示与跨页联动条件）
class FeatureGuideStep {
  final String id;
  final GuideChapter chapter;
  final String title;
  final String description;
  final IconData icon;
  final String? anchorId;
  final String? fallbackAnchorId;
  final bool requiresCloudAuth;
  final bool requiresActiveRules;
  final bool requiresEmptyRules;
  final bool allowTargetTap;
  final bool advanceOnTargetTap;
  final String? targetHint;
  final String? sidebarSectionName;
  final List<String> tips;
  final String? actionLabel;
  final GuideQuickAction? quickAction;

  const FeatureGuideStep({
    required this.id,
    required this.chapter,
    required this.title,
    required this.description,
    required this.icon,
    this.anchorId,
    this.fallbackAnchorId,
    this.requiresCloudAuth = false,
    this.requiresActiveRules = false,
    this.requiresEmptyRules = false,
    this.allowTargetTap = true,
    this.advanceOnTargetTap = false,
    this.targetHint,
    this.sidebarSectionName,
    this.tips = const [],
    this.actionLabel,
    this.quickAction,
  });
}

/// 引导步骤过滤器（如离线模式下过滤云端专属步骤、按有无规则自动切换分流步骤）
class FeatureGuideFilter {
  FeatureGuideFilter._();

  static List<FeatureGuideStep> filterSteps(
    List<FeatureGuideStep> steps, {
    required bool isOfflineOnly,
    bool hasActiveRules = true,
  }) {
    return steps.where((step) {
      if (isOfflineOnly && step.requiresCloudAuth) return false;
      if (!hasActiveRules && step.requiresActiveRules) return false;
      if (hasActiveRules && step.requiresEmptyRules) return false;
      return true;
    }).toList();
  }
}
