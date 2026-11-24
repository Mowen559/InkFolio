import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/device/device_profile.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/col_type_resolver.dart';
import '../../components/filter_bar.dart';
import '../../components/hiker_embedded_webview.dart';
import 'home_category_filter_bar.dart';
import 'home_navigation_stack.dart';
import 'home_shield_banner.dart';
import 'home_state_views.dart';
import '../../../domain/models/rule_item_filter.dart';

/// 首页门户主视口视图 (60 栅格流体布局 + 沉浸式导航 + 分类筛选 + 过盾横幅)
class HomePortalView extends StatelessWidget {
  final bool isLoading;
  final bool isRefreshing;
  final bool isLoadingMore;
  final String? errorMessage;
  final List<PageFrame> pageStack;
  final HikerRule? currentRule;
  final ScrollController scrollController;
  final TextEditingController homeSearchController;
  final List<FilterDimension> filterDimensions;
  final Map<String, String> selectedFilterMap;
  final List<FilterOption> filterOptions;
  final String selectedFilterValue;
  final String? detectedCaptchaUrl;

  final Future<void> Function() onRefresh;
  final VoidCallback onRetry;
  final VoidCallback onSwitchRule;
  final VoidCallback onPopFrame;
  final VoidCallback onResetToHome;
  final VoidCallback onOpenMinusOne;
  final ValueChanged<String> onSearchSubmitted;
  final VoidCallback onSearchChanged;
  final ValueChanged<Map<String, String>> onMultiFilterChanged;
  final ValueChanged<FilterOption> onFilterSelected;
  final ValueChanged<RuleItem> onItemTap;
  final ValueChanged<String> onPlayMedia;
  final ValueChanged<RuleItem> onItemLongPress;
  final VoidCallback onVerified;
  final VoidCallback onOpenMarket;
  final VoidCallback onOpenSettings;

  const HomePortalView({
    super.key,
    required this.isLoading,
    required this.isRefreshing,
    required this.isLoadingMore,
    required this.errorMessage,
    required this.pageStack,
    required this.currentRule,
    required this.scrollController,
    required this.homeSearchController,
    required this.filterDimensions,
    required this.selectedFilterMap,
    required this.filterOptions,
    required this.selectedFilterValue,
    required this.detectedCaptchaUrl,
    required this.onRefresh,
    required this.onRetry,
    required this.onSwitchRule,
    required this.onPopFrame,
    required this.onResetToHome,
    required this.onOpenMinusOne,
    required this.onSearchSubmitted,
    required this.onSearchChanged,
    required this.onMultiFilterChanged,
    required this.onFilterSelected,
    required this.onItemTap,
    required this.onPlayMedia,
    required this.onItemLongPress,
    required this.onVerified,
    required this.onOpenMarket,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading && pageStack.isEmpty) {
      return HomeStateViews.buildLoading(context);
    }
    if (errorMessage != null && pageStack.isEmpty) {
      return HomeStateViews.buildError(
        context,
        ruleTitle: currentRule?.title,
        errorMessage: errorMessage,
        onRetry: onRetry,
        onSwitchRule: onSwitchRule,
      );
    }

    final currentFrame = pageStack.isNotEmpty ? pageStack.last : null;
    final currentItems = currentFrame?.items ?? const [];
    final canPopStack = pageStack.length > 1;
    final isRootHome = !canPopStack && (currentFrame == null || currentFrame.entry == 'home');
    final hideRuleSearch = AppSettings.instance.hideRuleSearchInput;

    final displayItems = RuleItemFilter.filterDisplayItems(
      items: currentItems,
      isRootHome: isRootHome,
      hideRuleSearch: hideRuleSearch,
      entry: currentFrame?.entry,
      path: currentFrame?.subpagePath,
    );
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final frameLoading = currentFrame?.isLoading ?? false;
    final frameError = currentFrame?.errorMessage;
    final effectiveLoading = isLoading || frameLoading;

    if (displayItems.isEmpty && effectiveLoading) {
      return _buildLoadingContainer(context, canPopStack, currentFrame);
    }

    if (displayItems.isEmpty && frameError != null) {
      return _buildFrameErrorContainer(context, canPopStack, currentFrame, frameError);
    }

    if (displayItems.isEmpty && !effectiveLoading) {
      return _buildEmptyContainer(context, canPopStack, currentFrame, theme, isDark);
    }

    // 网页型应用生态秒开嵌入
    final webviewWidget = _buildEmbeddedWebviewIfMatch(displayItems);
    if (webviewWidget != null) {
      return webviewWidget;
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final isHomeEntry = currentFrame?.entry == 'home';
    final hasCustomInput = displayItems.any((it) => it.colType == ArticleColType.input);
    final hasCustomButtons = displayItems.any((it) => it.colType == ArticleColType.scrollButton);

    return Column(
      children: [
        if (canPopStack)
          HomeNavigationStack(
            currentFrame: currentFrame,
            stackDepth: pageStack.length,
            onPop: onPopFrame,
            onResetToHome: onResetToHome,
          ),
        if (HomeShieldBanner.shouldShow(displayItems))
          HomeShieldBanner(
            items: displayItems,
            currentRule: currentRule,
            detectedCaptchaUrl: detectedCaptchaUrl,
            onVerified: onVerified,
          ),
        HomeCategoryFilterBar(
          isHomeEntry: isHomeEntry,
          hideRuleSearch: hideRuleSearch,
          hasCustomInput: hasCustomInput,
          hasCustomButtons: hasCustomButtons,
          ruleTitle: currentRule?.title,
          searchController: homeSearchController,
          onOpenMinusOne: onOpenMinusOne,
          onSearchSubmitted: onSearchSubmitted,
          onSearchChanged: onSearchChanged,
          filterDimensions: filterDimensions,
          selectedFilterMap: selectedFilterMap,
          onMultiFilterChanged: onMultiFilterChanged,
          filterOptions: filterOptions,
          selectedFilterValue: selectedFilterValue,
          onFilterSelected: onFilterSelected,
        ),
        Expanded(
          child: (effectiveLoading && displayItems.isEmpty)
              ? HomeStateViews.buildLoading(context, message: _loadingMessageFor(currentFrame))
              : Stack(
                  children: [
                    RefreshIndicator(
                      onRefresh: onRefresh,
                      child: FocusTraversalGroup(
                        policy: WidgetOrderTraversalPolicy(),
                        child: FocusScope(
                          autofocus: isTv,
                          child: SingleChildScrollView(
                            key: const PageStorageKey('home_scroll_view'),
                            controller: scrollController,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.symmetric(
                              horizontal: isTv ? 24 : (isExpanded ? 20 : 10),
                              vertical: 6,
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: isTv ? 1680 : double.infinity),
                                child: LayoutBuilder(
                                  builder: (ctx, constraints) {
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        StaggeredGrid.count(
                                          crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                                          mainAxisSpacing: isTv ? 16 : 8,
                                          crossAxisSpacing: isTv ? 16 : 8,
                                          children: ColTypeResolver.buildFlowTiles(
                                            context: context,
                                            items: displayItems,
                                            availableWidth: constraints.maxWidth,
                                            onItemTap: onItemTap,
                                            onPlayMedia: onPlayMedia,
                                            onLongPress: onItemLongPress,
                                          ),
                                        ),
                                        if (isLoadingMore) _buildLoadingMoreIndicator(theme),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (isRefreshing)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: SizedBox(
                          height: 2.5,
                          child: LinearProgressIndicator(
                            backgroundColor: Colors.transparent,
                            valueColor: AlwaysStoppedAnimation(theme.colorScheme.primary),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  String _loadingMessageFor(PageFrame? frame) {
    if (frame == null) return '正在装配视界数据...';
    return switch (frame.entry) {
      'detail' || 'sdetail' => '正在加载详情内容与选集...',
      'subpage' => '正在载入子页面...',
      'search' => '正在检索匹配内容...',
      _ => '正在装配视界数据...',
    };
  }

  Widget _buildLoadingContainer(
    BuildContext context,
    bool canPopStack,
    PageFrame? currentFrame,
  ) {
    final loadingView = HomeStateViews.buildLoading(
      context,
      message: _loadingMessageFor(currentFrame),
    );
    final isImmersiveSubpage = canPopStack && (
      (currentFrame?.targetUrl ?? '').contains('#immersiveTheme#') ||
      (currentFrame?.subpagePath ?? '').toLowerCase().contains('player')
    );
    if (canPopStack && !isImmersiveSubpage) {
      return Column(
        children: [
          HomeNavigationStack(
            currentFrame: currentFrame,
            stackDepth: pageStack.length,
            onPop: onPopFrame,
            onResetToHome: onResetToHome,
          ),
          Expanded(child: loadingView),
        ],
      );
    }
    return loadingView;
  }

  Widget _buildFrameErrorContainer(
    BuildContext context,
    bool canPopStack,
    PageFrame? currentFrame,
    String errText,
  ) {
    final errorView = HomeStateViews.buildError(
      context,
      ruleTitle: currentRule?.title,
      errorMessage: errText,
      onRetry: onRetry,
      onSwitchRule: onSwitchRule,
    );
    final isImmersiveSubpage = canPopStack && (
      (currentFrame?.targetUrl ?? '').contains('#immersiveTheme#') ||
      (currentFrame?.subpagePath ?? '').toLowerCase().contains('player')
    );
    if (canPopStack && !isImmersiveSubpage) {
      return Column(
        children: [
          HomeNavigationStack(
            currentFrame: currentFrame,
            stackDepth: pageStack.length,
            onPop: onPopFrame,
            onResetToHome: onResetToHome,
          ),
          Expanded(child: errorView),
        ],
      );
    }
    return errorView;
  }

  Widget _buildEmptyContainer(
    BuildContext context,
    bool canPopStack,
    PageFrame? currentFrame,
    ThemeData theme,
    bool isDark,
  ) {
    final emptyView = HomeStateViews.buildEmpty(
      context,
      ruleTitle: currentRule?.title,
      isSubpage: canPopStack,
      onBack: canPopStack ? onPopFrame : null,
      onRefresh: onRetry,
      onOpenMarket: onOpenMarket,
      onSwitchRule: onSwitchRule,
      onOpenSettings: onOpenSettings,
    );
    if (canPopStack) {
      return Column(
        children: [
          HomeNavigationStack(
            currentFrame: currentFrame,
            stackDepth: pageStack.length,
            onPop: onPopFrame,
            onResetToHome: onResetToHome,
          ),
          Expanded(child: emptyView),
        ],
      );
    }
    return emptyView;
  }

  Widget? _buildEmbeddedWebviewIfMatch(List<RuleItem> items) {
    final currentFrame = pageStack.isNotEmpty ? pageStack.last : null;
    final isImmersiveSubpage = pageStack.length > 1 && (
      (currentFrame?.targetUrl ?? '').contains('#immersiveTheme#') ||
      (currentFrame?.subpagePath ?? '').toLowerCase().contains('player')
    );
    final isSingleWebview = items.length == 1 && items.first.colType == ArticleColType.x5WebviewSingle;
    final hasContentItems = items.any((it) =>
        it.colType != ArticleColType.x5WebviewSingle &&
        it.colType != ArticleColType.scrollButton &&
        it.colType != ArticleColType.flexButton &&
        it.colType != ArticleColType.input &&
        it.colType != ArticleColType.blankBlock);
    final isFloatWebview = !hasContentItems && items.any((it) =>
        it.colType == ArticleColType.x5WebviewSingle &&
        it.desc != null &&
        (it.desc!.contains('float') ||
            it.desc!.contains('100%') ||
            it.desc!.contains('screen') ||
            it.desc!.contains('flex') ||
            it.desc!.contains('full')));
    final webItem = isSingleWebview
        ? items.first
        : items.cast<RuleItem?>().firstWhere((it) => it?.colType == ArticleColType.x5WebviewSingle,
            orElse: () => null);
    final webUrl = (webItem?.url ?? '').trim();
    final hasWebSource = webUrl.isNotEmpty ||
        (webItem?.extra['html'] != null && webItem!.extra['html'].toString().trim().isNotEmpty) ||
        (webItem?.extra['js'] != null && webItem!.extra['js'].toString().trim().isNotEmpty);

    final isImmersivePage = isSingleWebview || isFloatWebview || isImmersiveSubpage;
    if (isImmersivePage && webItem != null && hasWebSource) {
      return HikerEmbeddedWebview(
        url: webUrl,
        ruleTitle: currentRule?.title ?? webItem.title,
        extra: webItem.extra,
        onMediaDetected: onPlayMedia,
        onBack: onPopFrame,
      );
    }
    return null;
  }

  Widget _buildLoadingMoreIndicator(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation(theme.colorScheme.primary),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '正在加载更多...',
              style: TextStyle(
                fontSize: 12.5,
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
