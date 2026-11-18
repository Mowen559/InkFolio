import 'package:flutter/material.dart';
import '../../../domain/models/page_frame.dart';

/// 主页页面栈导航条组件 (HomeNavigationStack)
///
/// 专职负责：
/// 1. 多级子页面栈 (PageStack) 顶层返回导航条；
/// 2. “返回”与“主页”一键归巢快捷按钮；
/// 3. 子页面标题与层级指示。
class HomeNavigationStack extends StatelessWidget {
  final PageFrame? currentFrame;
  final int stackDepth;
  final VoidCallback onPop;
  final VoidCallback onResetToHome;

  const HomeNavigationStack({
    super.key,
    required this.currentFrame,
    required this.stackDepth,
    required this.onPop,
    required this.onResetToHome,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Row(
        children: [
          Material(
            color: isDark
                ? theme.colorScheme.surfaceContainerHigh.withOpacity(0.55)
                : theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              onTap: onPop,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant.withOpacity(0.35),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 15,
                      color: theme.colorScheme.onSurface,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '返回',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (stackDepth > 2) ...[
            const SizedBox(width: 8),
            Material(
              color: isDark
                  ? theme.colorScheme.surfaceContainerHigh.withOpacity(0.45)
                  : theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                onTap: onResetToHome,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant.withOpacity(0.35),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.home_outlined,
                        size: 16,
                        color: theme.colorScheme.onSurface,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '主页',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (currentFrame?.pageTitle != null && currentFrame!.pageTitle.isNotEmpty) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                currentFrame!.pageTitle,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onSurface,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
