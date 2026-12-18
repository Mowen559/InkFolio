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
import '../toolkits/capability_registry_sidebar_pane.dart';
import 'compact_filter_dropdown.dart';
import 'guide/tutorial_guide_sidebar_pane.dart';
import 'hiker_curved_rule_picker.dart';

/// 第一栏功能导航枚举：首位为「最近浏览」，其次为「我的程序」「源管理」「离线缓存」等核心入口。
enum SidebarNavSection { history, apps, sources, downloads, repo, capabilities, share, invite, more, guide, feedback, sponsor, settings }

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
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    switch (section) {
      case SidebarNavSection.apps:
        return _buildAppsExplorer(context, theme, isDark);
      case SidebarNavSection.sources:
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
        return CapabilityRegistrySidebarPane(
          allRawRules: allRawRules.isNotEmpty ? allRawRules : allRules,
          onRefreshRules: onRefreshRules,
          onOpenRule: onLaunchRule,
          onOpenMarketCapabilities: onOpenMarketCapabilities,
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          child: _buildSearchRow(context, theme, isDark),
        ),
        _divider(isDark),
        Expanded(
          child: HikerCurvedRulePicker(
            rules: filteredRules,
            groupName: groupName,
            currentRule: currentRule,
            onActivate: onLaunchRule,
            showHeader: false,
            focusNode: pickerFocusNode,
          ),
        ),
      ],
    );
  }

  Widget _buildSearchRow(BuildContext context, ThemeData theme, bool isDark) {
    final isTv = DeviceProfile.isTv(context);
    final isMobileTouch = !isTv &&
        (Theme.of(context).platform == TargetPlatform.iOS ||
            Theme.of(context).platform == TargetPlatform.android);
    final barHeight = isTv ? 44.0 : 35.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final tight = constraints.maxWidth < 260;
        return Row(
          children: [
            Expanded(
              child: FeatureGuideAnchor(
                anchorId: FeatureGuideAnchors.sidebarAppsSearch,
                child: Container(
                  height: barHeight,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withOpacity(isDark ? 0.42 : 0.62),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: section == SidebarNavSection.apps
                        ? theme.colorScheme.primary.withOpacity(0.32)
                        : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                  ),
                ),
                padding: EdgeInsets.symmetric(horizontal: isTv ? 12 : 8),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: isTv ? 20 : 15, color: theme.hintColor),
                    const SizedBox(width: 5),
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
                          autofocus: autofocus && !isMobileTouch && section == SidebarNavSection.apps,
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
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: tight ? 92 : 136),
              child: FeatureGuideAnchor(
                anchorId: FeatureGuideAnchors.sidebarAppsGroup,
                child: _buildGroupDropdown(height: barHeight),
              ),
            ),
            const SizedBox(width: 2),
            FeatureGuideAnchor(
              anchorId: FeatureGuideAnchors.sidebarAppsManage,
              child: IconButton(
                key: const ValueKey('sidebar_apps_manage_btn'),
                icon: Icon(Icons.dashboard_customize_outlined, size: isTv ? 21 : 17),
                tooltip: '小程序管理',
                onPressed: onOpenManage ?? onRefreshRules,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(minWidth: isTv ? 36 : 28, minHeight: barHeight),
                style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              ),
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
      height: height,
      tooltip: '切换规则分组',
      onSelected: onSelectGroup,
    );
  }


  Widget _divider(bool isDark) =>
      Container(height: 1, color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.04));
}
