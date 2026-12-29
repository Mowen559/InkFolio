import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../domain/models/rule.dart';
import '../pages/downloads_page.dart';
import '../pages/favorites_history_page.dart';
import '../pages/market/market_plaza_tab_view.dart';
import '../pages/market_page.dart';
import '../pages/rules/rule_manager_more_sheet.dart';
import '../pages/sync/cloud_sidebar_invite_pane.dart';
import '../pages/sync/feedback_dialog.dart';
import '../pages/sync/sponsor_author_page.dart';
import '../toolkits/capability_registry_tabbed_pane.dart';
import 'compact_filter_dropdown.dart';
import 'guide/tutorial_guide_sidebar_pane.dart';
import 'sidebar_apps_explorer.dart';
import 'sidebar_apps_tabbed_pane.dart';
import 'sidebar_rule_actions_menu.dart';

/// 第一栏功能导航枚举：首位为「最近浏览」，其次为「我的程序」「源管理」「离线缓存」等核心入口。
enum SidebarNavSection { history, apps, sources, slots, downloads, repo, capabilities, share, invite, more, guide, feedback, sponsor, settings }

typedef SidebarGroupOption = ({String id, String label, int count});

/// 负一屏第二栏动态联动内容区：
/// 1. 默认首屏为「最近浏览」，内嵌最近小程序/播放足迹/我的收藏三页签；
/// 2. 「我的程序」顶栏单行内聚搜索框 + 分组下拉选择 ▾ + 管理入口，点击列表小程序直接启动；
/// 3. 「离线缓存」「规则仓库」「更多」「问题反馈」随第一栏切换即时渲染。
class HikerSidebarSecondaryPane extends StatelessWidget {
  final SidebarNavSection section;
  final List<HikerRule> allRules;
  final List<HikerRule> allRawRules;
  final List<HikerRule> filteredRules;
  final List<SidebarGroupOption> groupOptions;
  final String selectedGroup;
  final ValueChanged<String> onSelectGroup;
  final String Function(HikerRule) groupName;
  final HikerRule? currentRule;
  final ValueChanged<HikerRule> onLaunchRule;
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final FocusNode pickerFocusNode;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final bool autofocus;
  final VoidCallback onRefreshRules;
  final VoidCallback? onOpenManage;
  final VoidCallback? onOpenDownloads;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenCloudPassport;
  final VoidCallback? onSwitchToManage;
  final VoidCallback? onOpenMarketCapabilities;
  final VoidCallback? onCloseSidebar;
  final bool showDeveloperSection;

  const HikerSidebarSecondaryPane({
    super.key,
    required this.section,
    required this.allRules,
    this.allRawRules = const [],
    required this.filteredRules,
    required this.groupOptions,
    required this.selectedGroup,
    required this.onSelectGroup,
    required this.groupName,
    required this.currentRule,
    required this.onLaunchRule,
    required this.searchController,
    required this.searchFocusNode,
    required this.pickerFocusNode,
    required this.searchQuery,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.autofocus,
    required this.onRefreshRules,
    this.onOpenManage,
    this.onOpenDownloads,
    this.onOpenSettings,
    this.onOpenCloudPassport,
    this.onSwitchToManage,
    this.onOpenMarketCapabilities,
    this.onCloseSidebar,
    this.showDeveloperSection = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    switch (section) {
      case SidebarNavSection.apps:
        return SidebarAppsTabbedPane(
          installedChild: _buildAppsExplorer(context, theme, isDark),
          onRefreshRules: onRefreshRules,
          onOpenRule: onLaunchRule,
          showAllMarketRules: false,
        );
      case SidebarNavSection.sources:
      case SidebarNavSection.slots:
        return const SizedBox.shrink();
      case SidebarNavSection.history:
        return FavoritesHistoryPage(
          embedded: true,
          currentRuleId: currentRule?.id,
          onSelectRule: onLaunchRule,
        );
      case SidebarNavSection.downloads:
        return const DownloadsPage(embedded: true);
      case SidebarNavSection.settings:
        return const SizedBox.shrink();
      case SidebarNavSection.repo:
        return MarketPage(
          embedded: true,
          onOpenRule: onLaunchRule,
        );
      case SidebarNavSection.capabilities:
        return CapabilityRegistryTabbedPane(
          allRawRules: allRawRules.isNotEmpty ? allRawRules : allRules,
          onRefreshRules: onRefreshRules,
          onOpenRule: onLaunchRule,
        );
      case SidebarNavSection.share:
        return MarketPlazaTabView(
          embedded: true,
          onOpenRule: onLaunchRule,
        );
      case SidebarNavSection.invite:
        return CloudSidebarInvitePane(onOpenCloudPassport: onOpenCloudPassport);
      case SidebarNavSection.more:
        return RuleMoreToolsEmbeddedPane(
          rules: allRules,
          onRefreshRules: onRefreshRules,
        );
      case SidebarNavSection.guide:
        return TutorialGuideSidebarPane(onCloseSidebar: onCloseSidebar);
      case SidebarNavSection.feedback:
        return const FeedbackDialog(embedded: true);
      case SidebarNavSection.sponsor:
        return const SponsorAuthorPage(embedded: true);
    }
  }

  Widget _buildAppsExplorer(BuildContext context, ThemeData theme, bool isDark) {
    return SidebarAppsExplorer(
      allRules: allRules,
      filteredRules: filteredRules,
      groupName: groupName,
      currentRule: currentRule,
      onLaunchRule: onLaunchRule,
      onRefreshRules: onRefreshRules,
      pickerFocusNode: pickerFocusNode,
      autofocus: autofocus && DeviceProfile.isTv(context),
      searchBarBuilder: (onEnterBatchMode) => _buildSearchRow(
        context,
        theme,
        isDark,
        onEnterBatchMode: onEnterBatchMode,
      ),
    );
  }

  Widget _buildSearchRow(
    BuildContext context,
    ThemeData theme,
    bool isDark, {
    VoidCallback? onEnterBatchMode,
  }) {
    final isTv = DeviceProfile.isTv(context);
    final isMobileTouch = !isTv &&
        (Theme.of(context).platform == TargetPlatform.iOS ||
            Theme.of(context).platform == TargetPlatform.android);
    final barHeight = isTv ? 44.0 : 35.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final ultraTight = constraints.maxWidth < 155;
        final tight = constraints.maxWidth < 260;
        return Row(
          children: [
            Expanded(
              child: Container(
                height: barHeight,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withOpacity(isDark ? 0.42 : 0.62),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: section == SidebarNavSection.apps
                        ? theme.colorScheme.primary.withOpacity(0.28)
                        : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: FeatureGuideAnchor(
                        anchorId: FeatureGuideAnchors.sidebarAppsSearch,
                        child: Padding(
                          padding: EdgeInsets.only(left: isTv ? 12 : 8, right: 4),
                          child: Row(
                            children: [
                              Icon(Icons.search_rounded, size: isTv ? 20 : 15, color: theme.hintColor),
                              if (!ultraTight) const SizedBox(width: 5),
                              Expanded(
                                child: Focus(
                                  onKeyEvent: (_, event) {
                                    if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                                        event.logicalKey == LogicalKeyboardKey.arrowDown) {
                                      pickerFocusNode.requestFocus();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                  child: TextField(
                                    controller: searchController,
                                    focusNode: searchFocusNode,
                                    autofocus: autofocus && !isTv && !isMobileTouch && section == SidebarNavSection.apps,
                                    textAlignVertical: TextAlignVertical.center,
                                    style: TextStyle(fontSize: isTv ? 15 : 12.5),
                                    decoration: InputDecoration(
                                      hintText: '搜索小程序、作者或分组',
                                      hintStyle: TextStyle(fontSize: isTv ? 14 : 11.5, color: theme.hintColor),
                                      filled: false,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                                    ),
                                    onChanged: onSearchChanged,
                                  ),
                                ),
                              ),
                              if (searchQuery.isNotEmpty)
                                GestureDetector(
                                  onTap: onClearSearch,
                                  child: Icon(Icons.close_rounded, size: 15, color: theme.hintColor),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (!ultraTight) ...[
                      Container(
                        width: 1,
                        height: isTv ? 20 : 16,
                        color: isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.10),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: tight ? 72 : 116),
                        child: FeatureGuideAnchor(
                          anchorId: FeatureGuideAnchors.sidebarAppsGroup,
                          child: _buildGroupDropdown(height: barHeight),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 2),
            SidebarAppsMoreMenuButton(
              allRules: allRules,
              onRefreshRules: onRefreshRules,
              onEnterBatchMode: onEnterBatchMode,
              height: barHeight,
              isTv: isTv,
            ),
          ],
        );
      },
    );
  }

  Widget _buildGroupDropdown({required double height}) {
    return CompactFilterDropdown<String>(
      buttonKey: const ValueKey('sidebar_group_dropdown'),
      selectedValue: selectedGroup,
      options: [
        for (final opt in groupOptions)
          (value: opt.id, label: opt.label, count: opt.count, icon: Icons.folder_outlined),
      ],
      prefix: '',
      showPrefix: false,
      showCount: false,
      borderless: true,
      height: height,
      tooltip: '切换规则分组',
      onSelected: onSelectGroup,
    );
  }
}
