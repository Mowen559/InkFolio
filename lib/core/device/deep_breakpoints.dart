import 'package:flutter/widgets.dart';

/// 全客户端唯一四档响应式断点（对齐 Material 3 Window Size Class 并扩展桌面大屏档）。
enum DeepBreakpointTier {
  /// 紧凑型（手机竖屏 / 窄分屏，width < 600dp）
  compact,

  /// 中等型（大屏手机横屏 / 折叠屏展开 / 小平板，600dp <= width < 840dp）
  medium,

  /// 展开型（平板横屏 / 常规桌面窗，840dp <= width < 1200dp）
  expanded,

  /// 超大屏（宽屏桌面 / TV，width >= 1200dp）
  large,
}

/// DeepCloud 客户端唯一响应式断点与容器优先适配解析器。
class DeepBreakpoints {
  DeepBreakpoints._();

  static const double compactMax = 600.0;
  static const double mediumMax = 840.0;
  static const double expandedMax = 1200.0;

  /// 依据给定宽度（优先由 `LayoutBuilder` 传入容器宽度）判定唯一断点档位。
  static DeepBreakpointTier ofWidth(double width) {
    if (width < compactMax) return DeepBreakpointTier.compact;
    if (width < mediumMax) return DeepBreakpointTier.medium;
    if (width < expandedMax) return DeepBreakpointTier.expanded;
    return DeepBreakpointTier.large;
  }

  /// 读取当前窗口宽度断点（仅限页面外壳级导航决策）。
  static DeepBreakpointTier ofContext(BuildContext context) {
    return ofWidth(MediaQuery.sizeOf(context).width);
  }

  /// 统一判断容器是否具备左右分栏/双栏条件（medium 起步，即 >= 600dp）。
  static bool canSplitColumns(double availableWidth) => availableWidth >= compactMax;

  /// 统一判断是否为紧凑窄屏（< 600dp）。
  static bool isCompactWidth(double width) => ofWidth(width) == DeepBreakpointTier.compact;

  /// 构建供 DSL 表达式使用的统一响应式环境变量。
  static Map<String, dynamic> buildEnvScope(double width) {
    final tier = ofWidth(width);
    final isMobile = tier == DeepBreakpointTier.compact;
    final isTablet = tier == DeepBreakpointTier.medium || tier == DeepBreakpointTier.expanded;
    final isDesktop = tier == DeepBreakpointTier.large;
    return {
      'viewportWidth': width.round(),
      'tier': tier.name,
      'isMobile': isMobile,
      'isTablet': isTablet,
      'isDesktop': isDesktop,
      'breakpoint': isMobile ? 'mobile' : (isTablet ? 'tablet' : 'desktop'),
    };
  }

  /// 容器优先解析网格列数，兼容四档断点与存量 `{ mobile, desktop, tv }` 配置。
  static int resolveGridColumns({
    required double availableWidth,
    required Map<dynamic, dynamic> columns,
    bool isTv = false,
    bool isPhone = false,
    int tvFallback = 6,
    int desktopFallback = 4,
    int mobileFallback = 3,
    int minCols = 1,
    int maxCols = 8,
  }) {
    final mobileCols = _parseCol(columns['mobile']) ?? mobileFallback;
    final desktopCols = _parseCol(columns['desktop']) ?? desktopFallback;
    final tvCols = _parseCol(columns['tv']) ?? _parseCol(columns['desktop']) ?? tvFallback;

    if (isTv) {
      return tvCols.clamp(minCols, maxCols);
    }

    final tier = ofWidth(availableWidth);
    final int raw;
    if (isPhone) {
      raw = mobileCols;
    } else {
      switch (tier) {
        case DeepBreakpointTier.compact:
          raw = _parseCol(columns['compact']) ?? mobileCols;
          break;
        case DeepBreakpointTier.medium:
          raw = _parseCol(columns['medium']) ??
              _parseCol(columns['tablet']) ??
              ((mobileCols + desktopCols) / 2).ceil();
          break;
        case DeepBreakpointTier.expanded:
          raw = _parseCol(columns['expanded']) ?? desktopCols;
          break;
        case DeepBreakpointTier.large:
          raw = _parseCol(columns['large']) ?? tvCols;
          break;
      }
    }
    return raw.clamp(minCols, maxCols);
  }

  /// 解析 `style.responsive` 覆盖映射，兼容四档 key 与存量 `{ mobile, desktop }` 两档 key。
  static Map<String, dynamic> resolveResponsiveStyle({
    required double availableWidth,
    required Map<String, dynamic> rawStyle,
  }) {
    if (rawStyle.isEmpty) return const {};
    final resp = rawStyle['responsive'];
    if (resp is! Map) return rawStyle;

    final tier = ofWidth(availableWidth);
    Map? override;
    if (resp[tier.name] is Map) {
      override = resp[tier.name] as Map;
    } else {
      final legacyKey =
          (tier == DeepBreakpointTier.compact || tier == DeepBreakpointTier.medium)
              ? 'mobile'
              : 'desktop';
      if (resp[legacyKey] is Map) {
        override = resp[legacyKey] as Map;
      }
    }
    if (override == null) return rawStyle;
    return {...rawStyle, ...Map<String, dynamic>.from(override)}
      ..remove('responsive');
  }

  static int? _parseCol(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.round();
    return int.tryParse('$value');
  }
}
