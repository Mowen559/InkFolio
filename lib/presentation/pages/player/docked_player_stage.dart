import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 详情页顶部停靠 16:9 流媒体播放器舞台容器 (DockedPlayerStage)
///
/// 布局规范：
/// - 手机/竖屏视口：黑色状态栏安全区下方全宽 `16:9` 停靠渲染，上方留出系统状态栏安全避让；
/// - 桌面/宽屏横屏视口：限制播放器舞台最大高度（46% 视口高度，区间 `240~400px`），居中保持 `16:9`，确保下方详情与选集区可浏览。
class DockedPlayerStage extends StatelessWidget {
  final Widget child;
  final bool includeTopSafeArea;

  const DockedPlayerStage({
    super.key,
    required this.child,
    this.includeTopSafeArea = true,
  });

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: ColoredBox(
        color: Colors.black,
        child: SafeArea(
          top: includeTopSafeArea,
          bottom: false,
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              final availWidth = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : mediaSize.width;
              final isWideStage =
                  availWidth >= 700 && mediaSize.width >= mediaSize.height;
              if (!isWideStage) {
                return AspectRatio(
                  aspectRatio: 16 / 9,
                  child: child,
                );
              }
              final stageHeight = (mediaSize.height * 0.46).clamp(240.0, 400.0);
              return SizedBox(
                width: double.infinity,
                height: stageHeight,
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: child,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
