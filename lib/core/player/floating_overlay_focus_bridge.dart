import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../audio/audio_service.dart';
import '../device/device_profile.dart';
import 'video_pip_manager.dart';

enum FloatingOverlayTarget { none, videoPip, audioBar }

/// 全局悬浮音频条与视频应用内小窗的跨路由 TV 遥控器焦点调度桥 (FloatingOverlayFocusBridge)
///
/// 解决 `MaterialApp.builder` 中位于 `Navigator` 兄弟层的悬浮组件在 TV 端无法通过方向键到达的问题：
/// 1. 在无损记忆原页面焦点节点的条件下将焦点切入当前活跃的视频 PiP 或全局音频条；
/// 2. 浮窗内按下返回/Esc 时优雅归还焦点到原页面，不误关闭底层页面；
/// 3. 在非全屏页下统一响应全局媒体快捷键与浮窗快捷键 (`F9` / `F6` / 未消费的 `ContextMenu`)。
class FloatingOverlayFocusBridge extends ChangeNotifier {
  FloatingOverlayFocusBridge._();
  static final FloatingOverlayFocusBridge instance = FloatingOverlayFocusBridge._();

  final FocusScopeNode pipScopeNode = FocusScopeNode(debugLabel: 'floating_video_pip_scope');
  final FocusScopeNode audioScopeNode = FocusScopeNode(debugLabel: 'floating_audio_bar_scope');

  FocusNode? _pipEntryNode;
  FocusNode? _audioEntryNode;
  FocusNode? _previousPageFocus;
  FloatingOverlayTarget _activeTarget = FloatingOverlayTarget.none;

  FloatingOverlayTarget get activeTarget => _activeTarget;
  bool get isOverlayFocused => _activeTarget != FloatingOverlayTarget.none;
  bool get isPipFocused => _activeTarget == FloatingOverlayTarget.videoPip;
  bool get isAudioFocused => _activeTarget == FloatingOverlayTarget.audioBar;

  bool get hasActiveVideoPip =>
      !DeviceProfile.playerFullscreenNotifier.value && VideoPipManager.instance.hasActivePip;

  bool get hasActiveAudioBar =>
      !DeviceProfile.playerFullscreenNotifier.value &&
      !GlobalAudioService.instance.isStageOpen &&
      GlobalAudioService.instance.currentTrack != null;

  bool get hasAnyFloatingOverlay => hasActiveVideoPip || hasActiveAudioBar;

  void registerPipEntryNode(FocusNode? node) => _pipEntryNode = node;
  void registerAudioEntryNode(FocusNode? node) => _audioEntryNode = node;

  bool focusVideoPip() => focusActiveOverlay(preferred: FloatingOverlayTarget.videoPip);
  bool focusAudioBar() => focusActiveOverlay(preferred: FloatingOverlayTarget.audioBar);

  bool focusActiveOverlay({FloatingOverlayTarget? preferred}) {
    final target = _resolveTarget(preferred);
    if (target == FloatingOverlayTarget.none) return false;

    if (!isOverlayFocused) {
      final current = FocusManager.instance.primaryFocus;
      if (current != null &&
          !_isDescendantOf(current, pipScopeNode) &&
          !_isDescendantOf(current, audioScopeNode)) {
        _previousPageFocus = current;
      }
    }

    _activeTarget = target;
    notifyListeners();

    void requestTargetFocus() {
      if (target == FloatingOverlayTarget.videoPip) {
        if (_pipEntryNode != null && _pipEntryNode!.canRequestFocus) {
          _pipEntryNode!.requestFocus();
        } else if (pipScopeNode.canRequestFocus) {
          pipScopeNode.requestFocus();
        }
      } else {
        if (_audioEntryNode != null && _audioEntryNode!.canRequestFocus) {
          _audioEntryNode!.requestFocus();
        } else if (audioScopeNode.canRequestFocus) {
          audioScopeNode.requestFocus();
        }
      }
    }

    requestTargetFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_activeTarget == target) requestTargetFocus();
    });
    return true;
  }

  void releaseToPageFocus() {
    if (!isOverlayFocused) return;
    _activeTarget = FloatingOverlayTarget.none;
    if (pipScopeNode.hasFocus) pipScopeNode.unfocus();
    if (audioScopeNode.hasFocus) audioScopeNode.unfocus();
    notifyListeners();

    final restore = _previousPageFocus;
    _previousPageFocus = null;
    if (restore != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (restore.canRequestFocus) restore.requestFocus();
      });
    }
  }

  void handleGlobalMediaKey(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    if (DeviceProfile.playerFullscreenNotifier.value || GlobalAudioService.instance.isStageOpen) {
      return;
    }
    final key = event.logicalKey;
    final audio = GlobalAudioService.instance;
    final pip = VideoPipManager.instance;

    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (pip.hasActivePip) {
        pip.togglePlayPause();
      } else if (audio.currentTrack != null) {
        if (key == LogicalKeyboardKey.mediaPlay && audio.isPlaying) return;
        if (key == LogicalKeyboardKey.mediaPause && !audio.isPlaying) return;
        audio.togglePlay();
      }
    } else if (key == LogicalKeyboardKey.mediaTrackNext && audio.currentTrack != null) {
      audio.next();
    } else if (key == LogicalKeyboardKey.mediaTrackPrevious && audio.currentTrack != null) {
      audio.previous();
    } else if (key == LogicalKeyboardKey.mediaFastForward && pip.hasActivePip) {
      pip.seekRelative(const Duration(seconds: 10));
    } else if (key == LogicalKeyboardKey.mediaRewind && pip.hasActivePip) {
      pip.seekRelative(const Duration(seconds: -10));
    }
  }

  FloatingOverlayTarget _resolveTarget(FloatingOverlayTarget? preferred) {
    if (preferred == FloatingOverlayTarget.videoPip) {
      return hasActiveVideoPip ? FloatingOverlayTarget.videoPip : FloatingOverlayTarget.none;
    }
    if (preferred == FloatingOverlayTarget.audioBar) {
      return hasActiveAudioBar ? FloatingOverlayTarget.audioBar : FloatingOverlayTarget.none;
    }
    if (hasActiveVideoPip) return FloatingOverlayTarget.videoPip;
    if (hasActiveAudioBar) return FloatingOverlayTarget.audioBar;
    return FloatingOverlayTarget.none;
  }

  bool _isDescendantOf(FocusNode node, FocusScopeNode scope) {
    FocusNode? cur = node;
    while (cur != null) {
      if (identical(cur, scope)) return true;
      cur = cur.parent;
    }
    return false;
  }
}

/// 根级浮窗焦点托管宿主：拦截全局浮窗切换热键与系统返回键，并隔离底层路由聚焦范围
class FloatingOverlayFocusHost extends StatefulWidget {
  final Widget navigatorChild;
  final List<Widget> overlays;

  const FloatingOverlayFocusHost({
    super.key,
    required this.navigatorChild,
    required this.overlays,
  });

  @override
  State<FloatingOverlayFocusHost> createState() => _FloatingOverlayFocusHostState();
}

class _FloatingOverlayFocusHostState extends State<FloatingOverlayFocusHost> {
  final _bridge = FloatingOverlayFocusBridge.instance;

  @override
  void initState() {
    super.initState();
    _bridge.addListener(_syncState);
    VideoPipManager.instance.addListener(_checkOverlayAvailability);
    GlobalAudioService.instance.addListener(_checkOverlayAvailability);
  }

  @override
  void dispose() {
    _bridge.removeListener(_syncState);
    VideoPipManager.instance.removeListener(_checkOverlayAvailability);
    GlobalAudioService.instance.removeListener(_checkOverlayAvailability);
    super.dispose();
  }

  void _syncState() {
    if (mounted) setState(() {});
  }

  void _checkOverlayAvailability() {
    if (_bridge.isPipFocused && !_bridge.hasActiveVideoPip) {
      _bridge.releaseToPageFocus();
    } else if (_bridge.isAudioFocused && !_bridge.hasActiveAudioBar) {
      _bridge.releaseToPageFocus();
    }
  }

  KeyEventResult _handleHostKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (_bridge.isOverlayFocused &&
        (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.browserBack)) {
      _bridge.releaseToPageFocus();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause ||
        key == LogicalKeyboardKey.mediaTrackNext ||
        key == LogicalKeyboardKey.mediaTrackPrevious ||
        key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaRewind) {
      if (_bridge.hasAnyFloatingOverlay &&
          !DeviceProfile.playerFullscreenNotifier.value &&
          !GlobalAudioService.instance.isStageOpen) {
        _bridge.handleGlobalMediaKey(event);
        return KeyEventResult.handled;
      }
    }

    final isOverlayToggleKey = key == LogicalKeyboardKey.f9 ||
        key == LogicalKeyboardKey.f6 ||
        key == LogicalKeyboardKey.mediaTopMenu ||
        key == LogicalKeyboardKey.contextMenu;
    if (isOverlayToggleKey && _bridge.hasAnyFloatingOverlay) {
      if (_bridge.isOverlayFocused) {
        _bridge.releaseToPageFocus();
      } else {
        _bridge.focusActiveOverlay();
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _handleHostKey,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: _bridge.isOverlayFocused,
            child: widget.navigatorChild,
          ),
          ...widget.overlays,
        ],
      ),
    );
  }
}
