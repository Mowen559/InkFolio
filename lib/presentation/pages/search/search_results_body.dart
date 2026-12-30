import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../../core/database/app_database.dart';
import '../../../core/dsl/dsl_isolate_executor.dart';
import '../../../core/navigation/safe_navigator.dart';
import '../../../core/player/player_launch_guard.dart';
import '../../../core/router/hiker_action.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../core/router/hiker_media_router.dart';
import '../../../domain/dsl/deep_page_models.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/col_type_resolver.dart';
import '../../components/col_type_sliver_builder.dart';
import '../../dsl/deep_page_renderer.dart';
import 'search_featured_hero_card.dart';
import 'search_hot_sidebar.dart';
import 'search_top_hit_hydrator.dart';

/// 搜索页精选剧集直接起播与详情调度器（支持直接进入 `/player` 或打开完整详情页）
class SearchPlaybackLauncher {
  SearchPlaybackLauncher._();

  static void openDetail({
    required BuildContext context,
    required RuleItem item,
    required HikerRule parentRule,
    required List<RuleItem> currentItems,
    Map<String, dynamic>? hydratedDeepAppItem,
    required VoidCallback onRefresh,
    required ValueChanged<List<RuleItem>> onUpdateItems,
  }) {
    if (parentRule.isDeepApp && parentRule.sourceJson != null) {
      final pkg = DeepAppPackage.fromJson(jsonDecode(parentRule.sourceJson!) as Map<String, dynamic>);
      final rawExtra = hydratedDeepAppItem ?? item.extra['deepAppItem'];
      final itemMap = rawExtra is Map ? Map<String, dynamic>.from(rawExtra) : <String, dynamic>{};
      final entryState = pkg.mobilePages[pkg.entryPage]?.state ?? const <String, dynamic>{};
      final targetPage = pkg.mobilePages.containsKey('detail') ? 'detail' : pkg.entryPage;
      final routeParams = {
        ...entryState,
        ...itemMap,
        'id': itemMap['id'] ?? '',
        'title': itemMap['title'] ?? item.title,
        'cover': itemMap['cover'] ?? item.picUrl ?? '',
      };
      SafeNavigator.pushUnique(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: '/deep_app'),
          builder: (_) => DeepAppHostPage(
            pkg: pkg,
            initialPage: targetPage,
            routeParams: routeParams,
          ),
        ),
        dedupeKey: SafeNavigator.deepAppRouteKey(pkg.id, targetPage, routeParams),
      );
      return;
    }

    HikerActionDispatcher.dispatchClick(
      context: context,
      item: item,
      rule: parentRule,
      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
      onRefresh: onRefresh,
      onUpdateItems: onUpdateItems,
      onPlayVideo: (url, title) {
        PlayerLaunchGuard.pushNamedVideoPlayer(
          context,
          arguments: {'videoUrl': url, 'title': title, 'ruleTitle': parentRule.title, 'detailUrl': item.url},
        );
      },
      currentItems: currentItems,
    );
  }

  static Future<void> playEpisode({
    required BuildContext context,
    required SearchTopHitDetail detail,
    required SearchFeaturedEpisode episode,
  }) async {
    await PlayerLaunchGuard.runGuardedAction(
      dedupeKey: 'search:${detail.rule.title}:${episode.url}:${episode.title}',
      () async {
        final fullTitle = '${detail.title} ${episode.title}'.trim();
        final epList = detail.toPlayerEpisodesList();

        if (detail.rule.isDeepApp && detail.rule.sourceJson != null) {
          var playUrl = episode.url;
          final pipe = detail.resolvePlayPipeline;
          if (pipe != null && pipe.isNotEmpty) {
            try {
              final pkg = DeepAppPackage.fromJson(jsonDecode(detail.rule.sourceJson!) as Map<String, dynamic>);
              final res = await DslIsolateExecutor().execute(pkg, pipe, {
                'item': {'name': episode.title, 'url': episode.url},
                'route': detail.deepAppItem ?? const {},
                'params': const {},
              });
              if (res.data is Map && res.data['url'] != null) {
                playUrl = res.data['url'].toString();
              } else if (res.data is String && (res.data as String).trim().isNotEmpty) {
                playUrl = (res.data as String).trim();
              }
            } catch (_) {}
          }
          if (!context.mounted || playUrl.trim().isEmpty) return;
          PlayerLaunchGuard.pushNamedVideoPlayer(
            context,
            arguments: {
              'videoUrl': playUrl,
              'title': fullTitle,
              'seriesTitle': detail.title,
              'coverUrl': detail.cover,
              'ruleTitle': detail.rule.title,
              'episodes': epList,
              'initialEpisodeIndex': episode.index.clamp(0, epList.isEmpty ? 0 : epList.length - 1),
            },
          );
          return;
        }

        HikerMediaRouter.open(
          context,
          HikerNavigation(kind: HikerNavKind.video, url: episode.url),
          title: fullTitle,
          ruleTitle: detail.rule.title,
          sourceUrl: detail.detailUrl ?? detail.item.url ?? '',
          onVideo: (url, title) {
            if (!context.mounted) return;
            PlayerLaunchGuard.pushNamedVideoPlayer(
              context,
              arguments: {
                'videoUrl': url,
                'title': title,
                'seriesTitle': detail.title,
                'coverUrl': detail.cover,
                'ruleTitle': detail.rule.title,
                'detailUrl': detail.detailUrl ?? detail.item.url,
                'episodes': epList,
                'initialEpisodeIndex': episode.index.clamp(0, epList.isEmpty ? 0 : epList.length - 1),
              },
            );
          },
        );
      },
    );
  }
}

/// 搜索结果主展示区域：首条命中巨幕选集卡 + 更多匹配栅格 + 宽屏右侧热门搜索栏
class SearchResultsBody extends StatelessWidget {
  final List<RuleItem> items;
  final SearchTopHitDetail? topHitDetail;
  final FocusNode? primaryPlayFocusNode;
  final bool isTv;
  final bool isExpanded;
  final List<String> hotKeywords;
  final String activeKeyword;
  final VoidCallback onOpenTopDetail;
  final ValueChanged<SearchFeaturedEpisode> onPlayEpisode;
  final ValueChanged<RuleItem> onItemTap;
  final ValueChanged<String> onSelectHotKeyword;

  const SearchResultsBody({
    super.key,
    required this.items,
    required this.topHitDetail,
    this.primaryPlayFocusNode,
    required this.isTv,
    required this.isExpanded,
    required this.hotKeywords,
    required this.activeKeyword,
    required this.onOpenTopDetail,
    required this.onPlayEpisode,
    required this.onItemTap,
    required this.onSelectHotKeyword,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasFeaturedHero = topHitDetail != null;
    final gridItems = hasFeaturedHero
        ? (items.length > 1 ? items.sublist(1) : const <RuleItem>[])
        : items;

    return LayoutBuilder(
      builder: (context, viewport) {
        final showSidebar = viewport.maxWidth >= 1080 && hotKeywords.isNotEmpty;
        final horizontalPad = isTv ? 24.0 : (isExpanded ? 20.0 : 12.0);

        if (gridItems.length > ColTypeSliverBuilder.virtualizeThreshold && !showSidebar) {
          return ColTypeSliverBuilder.buildPortalScrollView(
            horizontalPadding: horizontalPad,
            verticalPadding: 12,
            maxWidth: isTv ? 1680.0 : 1440.0,
            mainAxisSpacing: isTv ? 14 : 8,
            crossAxisSpacing: isTv ? 14 : 8,
            items: gridItems,
            onItemTap: onItemTap,
            header: hasFeaturedHero
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SearchFeaturedHeroCard(
                        detail: topHitDetail!,
                        primaryPlayFocusNode: primaryPlayFocusNode,
                        onOpenDetail: onOpenTopDetail,
                        onPlayEpisode: onPlayEpisode,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 22, bottom: 12, left: 2),
                        child: Row(
                          children: [
                            Text('更多相关结果', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface)),
                            const SizedBox(width: 8),
                            Text('共 ${gridItems.length} 条', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                          ],
                        ),
                      ),
                    ],
                  )
                : null,
          );
        }

        return SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 12),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isTv ? 1680 : 1440),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (hasFeaturedHero)
                          SearchFeaturedHeroCard(
                            detail: topHitDetail!,
                            primaryPlayFocusNode: primaryPlayFocusNode,
                            onOpenDetail: onOpenTopDetail,
                            onPlayEpisode: onPlayEpisode,
                          ),
                        if (gridItems.isNotEmpty) ...[
                          if (hasFeaturedHero)
                            Padding(
                              padding: const EdgeInsets.only(top: 22, bottom: 12, left: 2),
                              child: Row(
                                children: [
                                  Text(
                                    '更多相关结果',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: theme.colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '共 ${gridItems.length} 条',
                                    style: TextStyle(fontSize: 12, color: theme.hintColor),
                                  ),
                                ],
                              ),
                            ),
                          LayoutBuilder(
                            builder: (ctx, constraints) => StaggeredGrid.count(
                              crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                              mainAxisSpacing: isTv ? 14 : 8,
                              crossAxisSpacing: isTv ? 14 : 8,
                              children: ColTypeResolver.buildFlowTiles(
                                context: context,
                                items: gridItems,
                                availableWidth: constraints.maxWidth,
                                onItemTap: onItemTap,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (showSidebar) ...[
                    const SizedBox(width: 22),
                    SearchHotSidebar(
                      keywords: hotKeywords,
                      activeKeyword: activeKeyword,
                      onSelectKeyword: onSelectHotKeyword,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
