import 'package:flutter/material.dart';
import '../../domain/models/deepcloud_spec.dart';
import '../../domain/models/rule_item.dart';
import '../../core/device/device_profile.dart';
import 'deep_media_card.dart';
import 'hiker_image.dart';
import 'tv_focusable_card.dart';

/// DeepCloud 2.0 跨端自适应媒体网格/流容器 (DeepAdaptiveGridView)
///
/// 核心突破：
/// 1. 废除移动端硬编码 60 栅格约束；
/// 2. PC 宽屏上自动根据视口宽度计算出 4~8 列流体网格，绝不拉伸变形；
/// 3. TV 电视端自带遥控器大卡与焦点导航流转；
/// 4. 手机/平板触控端自动折叠为 2~3 列优雅海报。
class DeepAdaptiveGridView extends StatelessWidget {
  final List<DeepMediaItem> items;
  final void Function(DeepMediaItem item) onItemTap;
  final EdgeInsetsGeometry padding;
  final ScrollPhysics? physics;
  final ScrollController? controller;

  const DeepAdaptiveGridView({
    super.key,
    required this.items,
    required this.onItemTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.physics = const AlwaysScrollableScrollPhysics(),
    this.controller,
  });

  /// 工厂构造方法：直接接收旧版 RuleItem 列表，内存转译无缝兼容
  factory DeepAdaptiveGridView.fromRuleItems({
    Key? key,
    required List<RuleItem> ruleItems,
    required void Function(DeepMediaItem item) onItemTap,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    ScrollPhysics? physics,
    ScrollController? controller,
  }) {
    final deepItems = HikerToDeepAdapter.fromRuleItemList(ruleItems);
    return DeepAdaptiveGridView(
      key: key,
      items: deepItems,
      onItemTap: onItemTap,
      padding: padding,
      physics: physics,
      controller: controller,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final isTv = DeviceProfile.isTv(context);

    // 将 items 分离为：顶部 Banner/头条、标签筛选栏、主网格内容
    final banners = <DeepMediaItem>[];
    final filterItems = <DeepMediaItem>[];
    final gridItems = <DeepMediaItem>[];

    for (final it in items) {
      if (it.layoutIntent == DeepLayoutIntent.bannerCarousel) {
        banners.add(it);
      } else if (it.layoutIntent == DeepLayoutIntent.filterBar) {
        filterItems.add(it);
      } else {
        gridItems.add(it);
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        // 根据容器宽度动态计算最佳列数 (PC 宽屏智能计算)
        // 手机 (< 600): 2~3 列
        // 平板 (600 ~ 960): 3~4 列
        // PC 桌面 / 2K 屏 (> 960): 5~8 列
        final double minCardWidth = isTv ? 180.0 : 145.0;
        final double spacing = isTv ? 16.0 : 12.0;

        int crossAxisCount = (width / minCardWidth).floor();
        if (!isTv && width >= 300 && width < 600) {
          crossAxisCount = 3;
        }
        if (crossAxisCount < 2) crossAxisCount = 2;
        if (crossAxisCount > 8) crossAxisCount = 8;

        return CustomScrollView(
          controller: controller,
          physics: physics,
          slivers: [
            SliverPadding(
              padding: padding,
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  // 1. 顶部大屏 Banner 区域
                  if (banners.isNotEmpty) ...[
                    _buildBannerSection(context, banners),
                    SizedBox(height: spacing),
                  ],

                  // 2. 动态标签栏/操作按钮
                  if (filterItems.isNotEmpty) ...[
                    _buildFilterSection(context, filterItems),
                    SizedBox(height: spacing),
                  ],
                ]),
              ),
            ),

            // 3. 核心流体自适应网格
            if (gridItems.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.symmetric(
                  horizontal: (padding as EdgeInsets).left,
                ),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    mainAxisSpacing: spacing,
                    crossAxisSpacing: spacing,
                    childAspectRatio: 0.58, // 包含海报(0.72)与下方标题文字
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final item = gridItems[index];
                      return DeepMediaCard(
                        item: item,
                        aspectRatio: item.layoutIntent == DeepLayoutIntent.landscapeGrid
                            ? 1.77 // 16:9 横版
                            : 0.72, // 3:4 海报
                        onTap: () => onItemTap(item),
                      );
                    },
                    childCount: gridItems.length,
                  ),
                ),
              ),

            // 底部安全间距
            SliverToBoxAdapter(
              child: SizedBox(height: isTv ? 40 : 24),
            ),
          ],
        );
      },
    );
  }

  /// 构建顶部焦点大图/轮播
  Widget _buildBannerSection(BuildContext context, List<DeepMediaItem> banners) {
    final banner = banners.first;
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);

    Widget bannerCard = Container(
      height: isTv ? 240 : 180,
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (banner.cover != null && banner.cover!.isNotEmpty)
            HikerImage(
              imageUrl: banner.cover!,
              fit: BoxFit.cover,
              errorWidget: const SizedBox(),
            ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.transparent, Colors.black.withOpacity(0.85)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  banner.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (banner.description != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    banner.description!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.8),
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    if (isTv) {
      return TvFocusable(
        onTap: () => onItemTap(banner),
        borderRadius: BorderRadius.circular(16),
        child: bannerCard,
      );
    }

    return GestureDetector(
      onTap: () => onItemTap(banner),
      child: bannerCard,
    );
  }

  /// 构建横向过滤/胶囊按钮区
  Widget _buildFilterSection(BuildContext context, List<DeepMediaItem> filters) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: filters.map((f) {
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              label: Text(f.title),
              onPressed: () => onItemTap(f),
            ),
          );
        }).toList(),
      ),
    );
  }
}
