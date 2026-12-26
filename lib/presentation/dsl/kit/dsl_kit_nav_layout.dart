import 'package:flutter/material.dart';
import '../../components/tv_focusable_card.dart';
import '../../theme/deep_ui_tokens.dart';

/// 通用面包屑 `Breadcrumb`（柔和胶囊当前态 + 清晰层次）
class DslKitBreadcrumb extends StatelessWidget {
  final List<({String label, String value})> items;
  final String separator;
  final void Function(String value, int index)? onTap;

  const DslKitBreadcrumb({
    super.key,
    required this.items,
    this.separator = '/',
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    if (items.isEmpty) return const SizedBox.shrink();
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 4,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          TvFocusable(
            scaleMultiplier: 1.0,
            borderRadius: BorderRadius.circular(8),
            showFocusBorder: false,
            onTap: i == items.length - 1 ? null : () => onTap?.call(items[i].value, i),
            builder: (_, focused) {
              final isLast = i == items.length - 1;
              return Container(
                padding: EdgeInsets.symmetric(horizontal: isLast ? 9 : 6, vertical: 3),
                decoration: isLast
                    ? BoxDecoration(
                        color: tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: tokens.borderSubtle.withOpacity(0.6), width: 0.6),
                      )
                    : null,
                child: Text(
                  items[i].label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isLast ? FontWeight.w600 : FontWeight.w400,
                    color: isLast ? tokens.textPrimary : (focused ? tokens.accent : tokens.textMuted),
                  ),
                ),
              );
            },
          ),
          if (i < items.length - 1)
            Icon(Icons.chevron_right_rounded, size: 15, color: tokens.textMuted.withOpacity(0.5)),
        ],
      ],
    );
  }
}

/// 通用分割线 `Divider`（渐隐两端发丝线 + 精致文字标签）
class DslKitDivider extends StatelessWidget {
  final String label;
  final String align;

  const DslKitDivider({super.key, this.label = '', this.align = 'center'});

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final edge = isDark ? Colors.white.withOpacity(0.14) : tokens.borderSubtle;
    Widget fadingLine({required bool leftFade, required bool rightFade}) => Container(
          height: 0.8,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                leftFade ? Colors.transparent : edge,
                edge,
                rightFade ? Colors.transparent : edge,
              ],
            ),
          ),
        );

    if (label.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: fadingLine(leftFade: true, rightFade: true),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          if (align != 'left') Expanded(child: fadingLine(leftFade: true, rightFade: false)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              label,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.3, color: tokens.textMuted),
            ),
          ),
          if (align != 'right') Expanded(child: fadingLine(leftFade: false, rightFade: true)),
        ],
      ),
    );
  }
}

/// 通用折叠面板 `Collapse`（高定浮层阴影 + 顶部镜面线 + 圆形箭头按钮井）
class DslKitCollapse extends StatefulWidget {
  final String title;
  final String subtitle;
  final bool defaultExpanded;
  final Widget child;

  const DslKitCollapse({
    super.key,
    required this.title,
    this.subtitle = '',
    this.defaultExpanded = false,
    required this.child,
  });

  @override
  State<DslKitCollapse> createState() => _DslKitCollapseState();
}

class _DslKitCollapseState extends State<DslKitCollapse> {
  late bool _expanded = widget.defaultExpanded;

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        border: Border.all(
          color: _expanded
              ? tokens.accent.withOpacity(0.32)
              : (isDark ? Colors.white.withOpacity(0.11) : tokens.borderSubtle),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: tokens.shadowColor.withOpacity(isDark ? 0.32 : 0.06),
            blurRadius: _expanded ? 18 : 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TvFocusable(
            scaleMultiplier: 1.0,
            borderRadius: BorderRadius.circular(tokens.radiusLg),
            showFocusBorder: false,
            onTap: () => setState(() => _expanded = !_expanded),
            builder: (_, focused) => Container(
              color: focused ? tokens.accentSoft.withOpacity(0.45) : Colors.transparent,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(widget.title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, letterSpacing: -0.1, color: tokens.textPrimary)),
                        if (widget.subtitle.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2.5),
                            child: Text(widget.subtitle, style: TextStyle(fontSize: 11.5, color: tokens.textMuted)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: _expanded ? tokens.accentSoft : tokens.surfaceSubtle,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: AnimatedRotation(
                      turns: _expanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: _expanded ? tokens.accent : tokens.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity, height: 0),
            secondChild: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle.withOpacity(isDark ? 0.35 : 0.4),
                border: Border(top: BorderSide(color: tokens.borderSubtle.withOpacity(0.5), width: 0.6)),
              ),
              child: widget.child,
            ),
            crossFadeState: _expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 200),
          ),
        ],
      ),
    );
  }
}

/// 通用步骤条 `Steps`（发光当前节点光环 + 渐变连接轨）
class DslKitSteps extends StatelessWidget {
  final List<({String title, String desc})> steps;
  final int activeIndex;

  const DslKitSteps({super.key, required this.steps, this.activeIndex = 0});

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    if (steps.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < steps.length; i++)
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: i == 0
                          ? const SizedBox.shrink()
                          : Container(
                              height: 2,
                              color: i <= activeIndex ? tokens.accent : tokens.borderSubtle.withOpacity(0.75),
                            ),
                    ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: i == activeIndex
                            ? LinearGradient(colors: [tokens.accent, tokens.accent.withOpacity(0.8)])
                            : null,
                        color: i < activeIndex
                            ? tokens.accentSoft
                            : (i == activeIndex ? null : tokens.surfaceSubtle),
                        border: Border.all(
                          color: i <= activeIndex ? tokens.accent : tokens.borderSubtle,
                          width: i == activeIndex ? 1.5 : 1.0,
                        ),
                        boxShadow: i == activeIndex
                            ? [BoxShadow(color: tokens.accent.withOpacity(0.40), blurRadius: 12, spreadRadius: 1)]
                            : null,
                      ),
                      alignment: Alignment.center,
                      child: i < activeIndex
                          ? Icon(Icons.check_rounded, size: 15, color: tokens.accent)
                          : Text(
                              '${i + 1}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: i == activeIndex ? Colors.white : tokens.textMuted,
                              ),
                            ),
                    ),
                    Expanded(
                      child: i == steps.length - 1
                          ? const SizedBox.shrink()
                          : Container(
                              height: 2,
                              color: i < activeIndex ? tokens.accent : tokens.borderSubtle.withOpacity(0.75),
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  steps[i].title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    letterSpacing: -0.1,
                    fontWeight: i <= activeIndex ? FontWeight.w600 : FontWeight.w400,
                    color: i <= activeIndex ? tokens.textPrimary : tokens.textMuted,
                  ),
                ),
                if (steps[i].desc.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 1.5),
                    child: Text(
                      steps[i].desc,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: tokens.textMuted),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
