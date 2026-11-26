import 'package:flutter/material.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule_item.dart';
import '../player/docked_player_stage.dart';
import '../player/inline_player_bridge.dart';
import '../player_page.dart';

/// 主页详情栈帧内嵌顶部停靠播放器宿主容器
class HomeInlinePlayerHost extends StatelessWidget {
  final InlinePlaybackRequest request;
  final InlinePlayerBridge bridge;
  final VoidCallback onBack;
  final VoidCallback onClose;
  final ValueChanged<int> onEpisodeChanged;
  final Widget child;

  const HomeInlinePlayerHost({
    super.key,
    required this.request,
    required this.bridge,
    required this.onBack,
    required this.onClose,
    required this.onEpisodeChanged,
    required this.child,
  });

  /// 判断栈帧是否为纯独立全屏 WebView 容器（不含常规选集流）
  static bool isFullscreenWebviewFrame(PageFrame? frame, List<RuleItem> items) {
    if (frame == null) return false;
    return items.length == 1 && items.first.colType == ArticleColType.x5WebviewSingle;
  }

  /// 判断栈帧是否应启用沉浸式隐藏底栏/搜索栏样式（如 `#immersiveTheme#`）
  static bool isImmersiveFrame(PageFrame? frame, {required bool canPopStack}) {
    if (!canPopStack || frame == null) return false;
    return frame.targetUrl.contains('#immersiveTheme#') ||
        (frame.subpagePath ?? '').toLowerCase().contains('player') ||
        isFullscreenWebviewFrame(frame, frame.items);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        DockedPlayerStage(
          child: PlayerPage(
            key: ValueKey('home_inline_${request.sessionKey}'),
            videoUrl: request.videoUrl,
            sourceUrl: request.sourceUrl,
            title: request.title,
            seriesTitle: request.seriesTitle,
            ruleTitle: request.ruleTitle,
            detailUrl: request.detailUrl,
            detailInlineRule: request.detailInlineRule,
            detailExtra: request.detailExtra,
            episodes: request.episodes,
            initialEpisodeIndex: request.initialEpisodeIndex,
            initialPosition: request.initialPosition,
            restoredSession: request.restoredSession,
            embeddedMode: true,
            inlineBridge: bridge,
            onEmbeddedBack: onBack,
            onEmbeddedClose: onClose,
            onEpisodeChanged: onEpisodeChanged,
          ),
        ),
        Expanded(
          child: SafeArea(
            top: false,
            child: child,
          ),
        ),
      ],
    );
  }
}
