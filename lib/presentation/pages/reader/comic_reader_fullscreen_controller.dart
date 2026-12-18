import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/window/window_service.dart';
import 'reader_tv_helper.dart';

/// 漫画阅读器窗口全屏状态，退出时恢复进入阅读器前的桌面全屏状态。
class ComicReaderFullscreenController extends ChangeNotifier {
  bool _isFullscreen = false;
  bool _initialFullscreen = false;

  bool get isFullscreen => _isFullscreen;

  void initialize() {
    if (WindowService.isDesktop) {
      WindowService.isFullscreen().then((current) {
        _initialFullscreen = current;
        _isFullscreen = current;
        notifyListeners();
      });
      return;
    }
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      _initialFullscreen = true;
      _isFullscreen = true;
      notifyListeners();
    }
  }

  Future<void> toggle() async {
    final target = !_isFullscreen;
    try {
      if (WindowService.isDesktop) {
        final applied = await WindowService.setFullscreen(target);
        if (!applied) return;
      } else if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        await SystemChrome.setEnabledSystemUIMode(
          target ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        );
      } else {
        return;
      }
      _isFullscreen = target;
      notifyListeners();
    } catch (_) {}
  }

  void restoreAndDispose() {
    if (!WindowService.isDesktop || _isFullscreen == _initialFullscreen) {
      dispose();
      return;
    }
    WindowService.setFullscreen(_initialFullscreen).whenComplete(dispose);
  }
}

class ComicReaderFullscreenButton extends StatelessWidget {
  const ComicReaderFullscreenButton({
    super.key,
    required this.controller,
    this.focusNode,
  });

  final ComicReaderFullscreenController controller;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (_, __) => ReaderTvIconButton(
          icon: controller.isFullscreen
              ? Icons.fullscreen_exit
              : Icons.fullscreen,
          color: Colors.white,
          tooltip: controller.isFullscreen ? '退出全屏' : '全屏观看',
          focusNode: focusNode,
          onTap: controller.toggle,
        ),
      );
}
