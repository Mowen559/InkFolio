import '../../core/player/multi_line_tab_extractor.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';

/// 海阔视界视口页面栈帧 (HikerPageFrame)
/// 100% 对齐 PC 端 `HikerPageFrame` 架构规范：
/// 1. 支撑主视口内原地多级前进、后退（In-Viewport Forwarding）与平滑转场；
/// 2. 具备完整的页面记忆（滚动高度、选中的分类、面包屑标题、上级溯源条目与 HTML）；
/// 3. 与顶栏面包屑、返回导航、物理返回键深度联动，消除生硬的全屏页面割裂感。
class PageFrame {
  final String sessionId;
  final HikerRule rule;
  final String entry; // 'home' | 'detail' | 'sdetail' | 'subpage' | 'search'
  final String targetUrl;
  final String pageTitle;
  final List<RuleItem> items;
  final RuleItem? parentItem;
  final String? parentHtml;
  final String? subpagePath;
  final String? selectedCategory;
  final String? searchKeyword;
  final double scrollOffset;
  final bool hasMore;
  final int pageIndex;
  final Map<String, dynamic>? pageParams;
  final String? inlineRule;
  final bool isLoading;
  final String? errorMessage;
  final int varRevision;
  final MultiLineTabPayload? multiLineData;
  final String? resolvedCode;

  const PageFrame({
    required this.sessionId,
    required this.rule,
    this.entry = 'home',
    required this.targetUrl,
    required this.pageTitle,
    this.items = const [],
    this.parentItem,
    this.parentHtml,
    this.subpagePath,
    this.selectedCategory,
    this.searchKeyword,
    this.scrollOffset = 0.0,
    this.hasMore = true,
    this.pageIndex = 1,
    this.pageParams,
    this.inlineRule,
    this.isLoading = false,
    this.errorMessage,
    this.varRevision = 0,
    this.multiLineData,
    this.resolvedCode,
  });

  PageFrame copyWith({
    String? sessionId,
    HikerRule? rule,
    String? entry,
    String? targetUrl,
    String? pageTitle,
    List<RuleItem>? items,
    RuleItem? parentItem,
    String? parentHtml,
    String? subpagePath,
    String? selectedCategory,
    String? searchKeyword,
    double? scrollOffset,
    bool? hasMore,
    int? pageIndex,
    Map<String, dynamic>? pageParams,
    String? inlineRule,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
    int? varRevision,
    MultiLineTabPayload? multiLineData,
    String? resolvedCode,
  }) {
    return PageFrame(
      sessionId: sessionId ?? this.sessionId,
      rule: rule ?? this.rule,
      entry: entry ?? this.entry,
      targetUrl: targetUrl ?? this.targetUrl,
      pageTitle: pageTitle ?? this.pageTitle,
      items: items ?? this.items,
      parentItem: parentItem ?? this.parentItem,
      parentHtml: parentHtml ?? this.parentHtml,
      subpagePath: subpagePath ?? this.subpagePath,
      selectedCategory: selectedCategory ?? this.selectedCategory,
      searchKeyword: searchKeyword ?? this.searchKeyword,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      hasMore: hasMore ?? this.hasMore,
      pageIndex: pageIndex ?? this.pageIndex,
      pageParams: pageParams ?? this.pageParams,
      inlineRule: inlineRule ?? this.inlineRule,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      varRevision: varRevision ?? this.varRevision,
      multiLineData: multiLineData ?? this.multiLineData,
      resolvedCode: resolvedCode ?? this.resolvedCode,
    );
  }
}
