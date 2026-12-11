import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../core/browser/webview_scroll_support.dart';
import '../../../core/device/tv_remote_key_mapper.dart';
import '../../../core/window/window_service.dart';

export '../../../core/browser/webview_scroll_support.dart';

/// 内嵌 WebView 滚动与手势支持别名（对齐组件层命名）
typedef EmbeddedWebviewScrollSupport = WebviewScrollSupport;

/// 桌面内嵌 WebView HTML5 全屏与快捷键协同辅助
class EmbeddedWebviewFullscreenHelper {
  bool isHtmlFullscreen = false;
  bool _hostWasFullscreenBefore = false;

  static Widget wrapStandaloneFocus({
    required InAppWebViewController? controller,
    required bool canGoBack,
    required Widget child,
  }) {
    return Focus(
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (TvRemoteKeyMapper.isPreviousEpisodeKey(key) ||
            key == LogicalKeyboardKey.pageUp) {
          controller?.scrollBy(x: 0, y: -320, animated: true);
          return KeyEventResult.handled;
        }
        if (TvRemoteKeyMapper.isNextEpisodeKey(key) ||
            key == LogicalKeyboardKey.pageDown) {
          controller?.scrollBy(x: 0, y: 320, animated: true);
          return KeyEventResult.handled;
        }
        if (TvRemoteKeyMapper.isBackKey(key) && canGoBack) {
          controller?.goBack();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }

  Future<void> handleEnterFullscreen(VoidCallback onChanged) async {
    isHtmlFullscreen = true;
    onChanged();
    if (WindowService.isDesktop) {
      _hostWasFullscreenBefore = await WindowService.isFullscreen();
      if (!_hostWasFullscreenBefore) {
        await WindowService.setFullscreen(true);
      }
    }
  }

  Future<void> handleExitFullscreen(VoidCallback onChanged) async {
    isHtmlFullscreen = false;
    onChanged();
    if (WindowService.isDesktop && !_hostWasFullscreenBefore) {
      await WindowService.setFullscreen(false);
    }
  }

  void restoreOnDispose() {
    if (isHtmlFullscreen && WindowService.isDesktop && !_hostWasFullscreenBefore) {
      unawaited(WindowService.setFullscreen(false));
    }
  }
}
