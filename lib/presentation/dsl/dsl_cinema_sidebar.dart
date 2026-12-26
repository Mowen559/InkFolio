import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';

/// 影院样式 DSL 主题包装器，沿用宿主的全局背景模式与语义配色。
class DslCinemaThemeScope extends StatelessWidget {
  final bool enabled;
  final Widget child;

  const DslCinemaThemeScope({
    super.key,
    required this.enabled,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final parent = Theme.of(context);
    final tokens = DeepUiTokens.of(context);
    final colors = parent.colorScheme;
    final cinemaTheme = parent.copyWith(
      scaffoldBackgroundColor: parent.scaffoldBackgroundColor,
      cardColor: tokens.surface,
      dividerColor: tokens.borderSubtle,
      hintColor: tokens.textMuted,
      colorScheme: colors.copyWith(
        surface: parent.scaffoldBackgroundColor,
        surfaceContainerHighest: tokens.surface,
      ),
    );
    return Theme(
      data: cinemaTheme,
      child: ColoredBox(color: cinemaTheme.scaffoldBackgroundColor, child: child),
    );
  }
}

/// 优酷/爱奇艺旗舰级固定全高左侧频道导航侧栏（带语义图标 + 4 向 TV 遥控器接力寻焦）
class DslCinemaSidebar extends StatelessWidget {
  final List<Map<dynamic, dynamic>> categories;
  final String activeCategory;
  final double topSafe;
  final bool isTv;
  final List<FocusNode> focusNodes;
  final VoidCallback onFocusRightStage;
  final void Function(String val, dynamic label)? onSelectCategory;

  const DslCinemaSidebar({
    super.key,
    required this.categories,
    required this.activeCategory,
    required this.topSafe,
    required this.isTv,
    required this.focusNodes,
    required this.onFocusRightStage,
    this.onSelectCategory,
  });

  static IconData resolveCategoryIcon(String label, int index) {
    if (index == 0 || label.contains('首页') || label.contains('最新') || label.contains('热播') || label.contains('推荐')) {
      return Icons.home_rounded;
    }
    if (label.contains('剧') || label.contains('电视')) return Icons.live_tv_rounded;
    if (label.contains('漫') || label.contains('番')) return Icons.auto_awesome_outlined;
    if (label.contains('电影') || label.contains('院线')) return Icons.movie_creation_outlined;
    if (label.contains('综') || label.contains('秀')) return Icons.mic_external_on_rounded;
    if (label.contains('动作') || label.contains('武侠') || label.contains('战争')) return Icons.bolt_rounded;
    if (label.contains('喜剧')) return Icons.sentiment_satisfied_alt_rounded;
    if (label.contains('爱情') || label.contains('情感')) return Icons.favorite_border_rounded;
    if (label.contains('科幻') || label.contains('奇幻')) return Icons.rocket_launch_outlined;
    if (label.contains('悬疑') || label.contains('恐怖') || label.contains('惊悚')) return Icons.visibility_outlined;
    if (label.contains('少儿') || label.contains('儿童')) return Icons.child_care_rounded;
    if (label.contains('纪录')) return Icons.public_rounded;
    return Icons.explore_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final width = isTv ? 148.0 : 124.0;
    return Container(
      width: width,
      height: double.infinity,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          right: BorderSide(
            color: colors.outlineVariant.withOpacity(0.32),
            width: 0.5,
          ),
        ),
      ),
      padding: EdgeInsets.fromLTRB(10, topSafe + 14, 10, 20),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: List.generate(categories.length, (idx) {
            final opt = categories[idx];
            final val = opt['value']?.toString() ?? '';
            final rawLabel = opt['label']?.toString() ?? val;
            final label = idx == 0 && (rawLabel == '最新更新' || rawLabel == '最新热播') ? '首页' : rawLabel;
            final selected = val == activeCategory;

            return Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: TvFocusable(
                focusNode: idx < focusNodes.length ? focusNodes[idx] : null,
                scaleMultiplier: 1.02,
                borderRadius: BorderRadius.circular(8),
                focusBorderColor: colors.primary,
                showFocusBorder: true,
                onTap: () => onSelectCategory?.call(val, opt['label']),
                onCustomKeyEvent: (node, event) {
                  if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
                  if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                    onFocusRightStage();
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    if (idx > 0 && idx - 1 < focusNodes.length) {
                      focusNodes[idx - 1].requestFocus();
                      return KeyEventResult.handled;
                    }
                    if (node.focusInDirection(TraversalDirection.up)) return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                    if (idx + 1 < focusNodes.length) {
                      focusNodes[idx + 1].requestFocus();
                      return KeyEventResult.handled;
                    }
                  }
                  return KeyEventResult.ignored;
                },
                builder: (_, focused) {
                  final highlighted = selected || focused;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    padding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: isTv ? 10 : 8.5,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? colors.primary.withOpacity(0.14)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          width: 3,
                          height: highlighted ? 14 : 0,
                          margin: EdgeInsets.only(right: highlighted ? 8 : 0),
                          decoration: BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: isTv ? 15.5 : 14,
                              letterSpacing: 0.1,
                              fontWeight:
                                  highlighted ? FontWeight.w700 : FontWeight.w400,
                              color: highlighted
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant.withOpacity(0.82),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            );
          }),
        ),
      ),
    );
  }
}
