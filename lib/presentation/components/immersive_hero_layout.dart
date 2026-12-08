import 'package:flutter/material.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import 'filter_bar.dart';
import 'tv_focusable_card.dart';

/// 巨幕海报上的自适应悬浮导航条目（兼容规则内 scroll_button 与规则级 FilterOption）
class ImmersiveNavItem {
  final String label;
  final bool isSelected;
  final RuleItem? ruleItem;
  final FilterOption? filterOption;

  const ImmersiveNavItem({
    required this.label,
    required this.isSelected,
    this.ruleItem,
    this.filterOption,
  });
}

/// 首屏通顶巨幕提取结果
class ImmersiveHeroExtraction {
  final bool hasImmersiveHero;
  final RuleItem? heroItem;
  final List<RuleItem> heroSlides;
  final List<ImmersiveNavItem> overlayNavItems;
  final bool usedExternalFilters;
  final List<RuleItem> remainingItems;

  const ImmersiveHeroExtraction({
    required this.hasImmersiveHero,
    this.heroItem,
    this.heroSlides = const [],
    this.overlayNavItems = const [],
    this.usedExternalFilters = false,
    this.remainingItems = const [],
  });

  static bool _isSpacer(ArticleColType type) =>
      type == ArticleColType.line ||
      type == ArticleColType.lineBlank ||
      type == ArticleColType.blankBlock ||
      type == ArticleColType.bigBlankBlock ||
      type == ArticleColType.bigBigBlankBlock;

  static bool _isSingleHeroBanner(ArticleColType type) =>
      type == ArticleColType.pic1 ||
      type == ArticleColType.pic1Full ||
      type == ArticleColType.pic1Card ||
      type == ArticleColType.cardPic1;

  static bool _isCaptchaLike(RuleItem item) {
    final text =
        '${item.title} ${item.desc ?? ''} ${item.img ?? ''} ${item.extra['id'] ?? ''}'
            .toLowerCase();
    return text.contains('captcha') ||
        text.contains('verify') ||
        text.contains('vcode') ||
        text.contains('验证码') ||
        text.contains('人机');
  }

  static String _cleanLabel(String raw) {
    final stripped = raw
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll(RegExp(r'[“”""【】\[\]✓✔]'), '')
        .trim();
    return stripped;
  }

  static bool _isNavSelected(RuleItem item) {
    if (item.extra['selected'] == true ||
        item.extra['isSelected'] == true ||
        item.extra['active'] == true) {
      return true;
    }
    final raw = item.title;
    return raw.contains('✓') ||
        raw.contains('✔') ||
        raw.contains('color="#22D59C"') ||
        raw.contains('color="#fa7298"') ||
        raw.contains('color="#ff');
  }

  /// 从页面条目中提取首屏巨幕轮播与主频道导航；若无首屏巨幕则原样返回。
  static ImmersiveHeroExtraction extract(
    List<RuleItem> items, {
    List<FilterOption> filterOptions = const [],
    String selectedFilterValue = '',
    bool enabled = true,
  }) {
    if (!enabled || items.isEmpty) {
      return ImmersiveHeroExtraction(
          hasImmersiveHero: false, remainingItems: items);
    }

    final firstScrollIndices = <int>[];
    bool closedFirstScrollRow = false;
    int? heroStartIndex;
    int heroEndExclusive = 0;
    RuleItem? heroItem;
    List<RuleItem> heroSlides = const [];

    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      final type = item.colType;

      if (_isSpacer(type)) {
        if (firstScrollIndices.isNotEmpty) closedFirstScrollRow = true;
        continue;
      }

      if (type == ArticleColType.scrollButton) {
        if (!closedFirstScrollRow) {
          firstScrollIndices.add(i);
        }
        continue;
      }

      if (type == ArticleColType.input && !_isCaptchaLike(item)) {
        if (firstScrollIndices.isNotEmpty) closedFirstScrollRow = true;
        continue;
      }

      if (type == ArticleColType.bannerCarousel) {
        final rawSlides = item.extra['slides'];
        final parsedSlides = <RuleItem>[];
        if (rawSlides is List && rawSlides.isNotEmpty) {
          for (final s in rawSlides) {
            if (s is RuleItem) {
              parsedSlides.add(s);
            } else if (s is Map) {
              parsedSlides.add(RuleItem.fromJson(Map<String, dynamic>.from(s)));
            }
          }
        }
        if (parsedSlides.isNotEmpty || (item.img?.trim().isNotEmpty ?? false)) {
          heroStartIndex = i;
          heroEndExclusive = i + 1;
          heroItem = item;
          heroSlides = parsedSlides.isNotEmpty ? parsedSlides : [item];
        }
        break;
      }

      if (_isSingleHeroBanner(type) &&
          (item.img?.trim().isNotEmpty ?? false) &&
          !_isCaptchaLike(item)) {
        int j = i + 1;
        final group = <RuleItem>[item];
        while (j < items.length && j < i + 8) {
          final next = items[j];
          if (_isSingleHeroBanner(next.colType) &&
              (next.img?.trim().isNotEmpty ?? false) &&
              !_isCaptchaLike(next)) {
            group.add(next);
            j++;
          } else {
            break;
          }
        }
        heroStartIndex = i;
        heroEndExclusive = j;
        heroItem = group.first;
        heroSlides = group;
        break;
      }

      // 遇到普通内容卡片或标题即终止扫描
      break;
    }

    if (heroStartIndex == null || heroItem == null) {
      return ImmersiveHeroExtraction(
          hasImmersiveHero: false, remainingItems: items);
    }

    final consumed = <int>{};
    for (int k = heroStartIndex; k < heroEndExclusive; k++) {
      consumed.add(k);
    }
    // 同时清理紧随巨幕海报之后的冗余分割线/空行，杜绝底部消融边缘出现生硬灰线
    int trailing = heroEndExclusive;
    while (trailing < items.length && _isSpacer(items[trailing].colType)) {
      consumed.add(trailing);
      trailing++;
    }

    final overlayNavItems = <ImmersiveNavItem>[];
    bool usedExternalFilters = false;

    if (firstScrollIndices.isNotEmpty) {
      final seen = <String>{};
      for (final idx in firstScrollIndices) {
        consumed.add(idx);
        final it = items[idx];
        final label = _cleanLabel(it.title);
        if (label.isEmpty || seen.contains(label)) continue;
        seen.add(label);
        overlayNavItems.add(
          ImmersiveNavItem(
            label: label,
            isSelected: _isNavSelected(it),
            ruleItem: it,
          ),
        );
      }
    } else if (filterOptions.isNotEmpty) {
      usedExternalFilters = true;
      for (final opt in filterOptions) {
        final label = opt.label.trim();
        if (label.isEmpty) continue;
        overlayNavItems.add(
          ImmersiveNavItem(
            label: label,
            isSelected: opt.value == selectedFilterValue,
            filterOption: opt,
          ),
        );
      }
    }

    final remaining = <RuleItem>[];
    for (int i = 0; i < items.length; i++) {
      if (!consumed.contains(i)) {
        remaining.add(items[i]);
      }
    }

    return ImmersiveHeroExtraction(
      hasImmersiveHero: true,
      heroItem: heroItem,
      heroSlides: heroSlides,
      overlayNavItems: overlayNavItems,
      usedExternalFilters: usedExternalFilters,
      remainingItems: remaining,
    );
  }
}

/// 巨幕海报自适应悬浮分类导航（宽屏/TV 左侧纵排半透明导轨；手机窄屏顶部透明横排条）
class ImmersiveHeroOverlayNav extends StatelessWidget {
  final List<ImmersiveNavItem> items;
  final List<FocusNode>? focusNodes;
  final KeyEventResult Function(FocusNode, KeyEvent, int)? onKeyEvent;
  final bool isWideScreen;
  final bool isTv;
  final double topSafePadding;
  final ValueChanged<ImmersiveNavItem> onItemTap;

  const ImmersiveHeroOverlayNav({
    super.key,
    this.focusNodes,
    this.onKeyEvent,
    required this.items,
    required this.isWideScreen,
    required this.isTv,
    required this.topSafePadding,
    required this.onItemTap,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    if (isWideScreen || isTv) {
      return Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: isTv ? 124 : 104,
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Colors.black.withOpacity(0.68),
                Colors.black.withOpacity(0.32),
                Colors.transparent,
              ],
              stops: const [0.0, 0.65, 1.0],
            ),
          ),
          padding: EdgeInsets.only(
            top: topSafePadding + 8,
            bottom: 14,
            left: 10,
            right: 8,
          ),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: items.map((nav) => _buildVerticalNavItem(nav)).toList(),
            ),
          ),
        ),
      );
    }

    // 窄屏/手机端：海报顶部透明横排滚动胶囊条
    return Positioned(
      left: 0,
      right: 0,
      top: topSafePadding + 6,
      height: 34,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: items.map((nav) {
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _horizontalNav(
                nav,
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: nav.isSelected
                        ? const Color(0xFFF43F5E).withOpacity(0.88)
                        : Colors.black.withOpacity(0.38),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: nav.isSelected
                          ? Colors.white.withOpacity(0.45)
                          : Colors.white.withOpacity(0.18),
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    nav.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          nav.isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _horizontalNav(ImmersiveNavItem nav, Widget child) {
    if (focusNodes == null) {
      return GestureDetector(onTap: () => onItemTap(nav), child: child);
    }
    final index = items.indexOf(nav);
    return TvFocusable(
        focusNode: focusNodes![index],
        scaleMultiplier: 1,
        borderRadius: BorderRadius.circular(18),
        onTap: () => onItemTap(nav),
        onCustomKeyEvent: onKeyEvent == null
            ? null
            : (node, event) => onKeyEvent!(node, event, index),
        child: child);
  }

  Widget _buildVerticalNavItem(ImmersiveNavItem nav) {
    final content = Container(
      width: double.infinity,
      margin: EdgeInsets.only(bottom: isTv ? 4 : 2),
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: isTv ? 7 : 5),
      decoration: BoxDecoration(
        color: nav.isSelected
            ? Colors.white.withOpacity(0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          if (nav.isSelected)
            Container(
              width: 3,
              height: 14,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFFB7185),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          Expanded(
            child: Text(
              nav.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isTv ? 15 : 13,
                fontWeight: nav.isSelected ? FontWeight.w800 : FontWeight.w500,
                color: nav.isSelected
                    ? const Color(0xFFFB7185)
                    : Colors.white.withOpacity(0.86),
                shadows: const [
                  Shadow(
                    color: Colors.black87,
                    blurRadius: 6,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (isTv || focusNodes != null) {
      final index = items.indexOf(nav);
      return TvFocusable(
        focusNode: focusNodes?[index],
        onCustomKeyEvent: onKeyEvent == null
            ? null
            : (node, event) => onKeyEvent!(node, event, index),
        onTap: () => onItemTap(nav),
        borderRadius: BorderRadius.circular(8),
        scaleMultiplier: 1.06,
        child: content,
      );
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => onItemTap(nav),
        child: content,
      ),
    );
  }
}
