import 'package:flutter/material.dart';
import '../../../domain/models/page_frame.dart';
import '../../components/player/immersive_back_button.dart';

/// 主页页面栈导航条组件 (HomeNavigationStack)
///
/// 专职负责：
/// 1. 多级子页面栈 (PageStack) 顶层 `<` 极简返回导航条；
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
    return ImmersiveBackHeader(
      onBack: onPop,
      onResetToHome: onResetToHome,
      stackDepth: stackDepth,
      title: currentFrame?.pageTitle,
    );
  }
}
