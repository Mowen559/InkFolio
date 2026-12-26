import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../core/window/window_service.dart';
import 'device_simulator_pill.dart';

/// 模拟器形态模式
enum SimulatorDeviceMode {
  auto('PC端', Icons.desktop_windows_rounded),
  phone('手机', Icons.phone_android_rounded),
  pad('平板', Icons.tablet_mac_rounded),
  tv('电视', Icons.tv_rounded);

  final String label;
  final IconData icon;
  const SimulatorDeviceMode(this.label, this.icon);
}

/// 工业级多端设备形态即时模拟器外壳 (DeviceSimulatorWrapper)
/// 专为电脑端开发调试打造：无需频繁编译安装手机 APK，在电脑屏幕上直接模拟 Phone, Pad, TV 各种形态与遥控交互
class DeviceSimulatorWrapper extends StatefulWidget {
  final Widget child;

  const DeviceSimulatorWrapper({super.key, required this.child});

  @override
  State<DeviceSimulatorWrapper> createState() => _DeviceSimulatorWrapperState();
}

class _DeviceSimulatorWrapperState extends State<DeviceSimulatorWrapper> {
  final GlobalKey _childKey = GlobalKey();
  SimulatorDeviceMode _currentMode = SimulatorDeviceMode.auto;
  bool _isToolbarExpanded = false;
  bool _isToolbarHidden = false;
  double _toolbarBottomOffset = 16.0;

  bool get _isDesktopPlatform {
    if (kIsWeb) return true;
    return Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  }

  @override
  void initState() {
    super.initState();
    _syncFromDeviceProfile();
    DeviceProfile.overrideModeNotifier.addListener(_syncFromDeviceProfile);
  }

  @override
  void dispose() {
    DeviceProfile.overrideModeNotifier.removeListener(_syncFromDeviceProfile);
    super.dispose();
  }

  void _syncFromDeviceProfile() {
    final target = switch (DeviceProfile.overrideModeNotifier.value) {
      FormFactorOverride.phone => SimulatorDeviceMode.phone,
      FormFactorOverride.tablet => SimulatorDeviceMode.pad,
      FormFactorOverride.tv => SimulatorDeviceMode.tv,
      FormFactorOverride.auto => SimulatorDeviceMode.auto,
    };
    if (mounted && _currentMode != target) {
      setState(() => _currentMode = target);
    } else {
      _currentMode = target;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 仅在开发环境 (Debug) 启用设备仿真与形态切换；Release/Profile 包直接原生全屏渲染
    if (!kDebugMode) {
      return widget.child;
    }

    // 真实移动端硬件且处于自动模式时，直接原生全屏呈现
    if (!_isDesktopPlatform && _currentMode == SimulatorDeviceMode.auto) {
      return widget.child;
    }

    final windowSize = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: _currentMode == SimulatorDeviceMode.auto
          ? Theme.of(context).scaffoldBackgroundColor
          : const Color(0xFF0F172A), // Slate 900 沉浸式深空底色
      body: Stack(
        children: [
          // 0. 桌面仿真模式下的外层窗口拖拽感应层 (点击空白区拖动窗口，双击最大化)
          if (_isDesktopPlatform && !kIsWeb && Platform.isWindows && _currentMode != SimulatorDeviceMode.auto)
            Positioned.fill(
              key: const ValueKey('device_simulator_drag_layer'),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) => WindowService.startDragging(),
                onDoubleTap: () => WindowService.maximize(),
              ),
            ),

          // 1. 核心设备仿真画布
          Center(
            key: const ValueKey('device_simulator_canvas_center'),
            child: _buildDeviceCanvas(context, windowSize),
          ),

          // 2. 桌面仿真模式下的外层独立窗口控制栏 (确保缩放到手机/平板时外层宿主大窗口依旧可随时最小化/最大化/关闭)
          if (_isDesktopPlatform && !kIsWeb && Platform.isWindows && _currentMode != SimulatorDeviceMode.auto)
            Positioned(
              top: 8,
              right: 12,
              child: _buildOuterWindowControls(),
            ),

          // 3. 桌面开发专用形态切换悬浮控制条 (支持折叠收纳、拖拽避让与临时隐藏，播放器全屏时自动隐藏)
          if (_isDesktopPlatform)
            ValueListenableBuilder<bool>(
              valueListenable: DeviceProfile.playerFullscreenNotifier,
              builder: (_, isPlayerFullscreen, __) {
                if (isPlayerFullscreen) return const SizedBox.shrink();
                return Positioned(
                  right: _isToolbarHidden ? 4 : 16,
                  bottom: _toolbarBottomOffset.clamp(16.0, math.max(16.0, windowSize.height - 96.0)),
                  child: GestureDetector(
                    onVerticalDragUpdate: (d) => setState(() {
                      _toolbarBottomOffset = (_toolbarBottomOffset - d.delta.dy)
                          .clamp(16.0, math.max(16.0, windowSize.height - 96.0));
                    }),
                    child: _buildFloatingSimulatorController(context),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  /// 桌面仿真模式下的外层窗口控制栏
  Widget _buildOuterWindowControls() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B).withOpacity(0.85),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.14), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: '最小化窗口',
            button: true,
            child: IconButton(
              icon: Icon(Icons.remove_rounded, size: 16, color: Colors.white70),
              visualDensity: VisualDensity.compact,
              onPressed: WindowService.minimize,
            ),
          ),
          Semantics(
            label: '最大化 / 还原窗口',
            button: true,
            child: IconButton(
              icon: Icon(Icons.crop_square_rounded, size: 14, color: Colors.white70),
              visualDensity: VisualDensity.compact,
              onPressed: WindowService.maximize,
            ),
          ),
          Semantics(
            label: '关闭应用程序',
            button: true,
            child: IconButton(
              icon: Icon(Icons.close_rounded, size: 16, color: Colors.white70),
              visualDensity: VisualDensity.compact,
              hoverColor: Color(0xFFE81123),
              onPressed: WindowService.close,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceCanvas(BuildContext context, Size windowSize) {
    final outerMedia = MediaQuery.of(context);
    final theme = Theme.of(context);

    late final double canvasWidth;
    late final double canvasHeight;
    late final double scale;
    late final MediaQueryData canvasMedia;
    late final BoxDecoration? decoration;
    final bool isPhone = _currentMode == SimulatorDeviceMode.phone;

    switch (_currentMode) {
      case SimulatorDeviceMode.phone:
        canvasWidth = 390.0;
        canvasHeight = 844.0;
        scale = math
            .min(
              (windowSize.width * 0.92) / canvasWidth,
              (windowSize.height * 0.92) / canvasHeight,
            )
            .clamp(0.45, 1.0);
        canvasMedia = outerMedia.copyWith(
          size: Size(canvasWidth, canvasHeight),
          padding: const EdgeInsets.only(top: 30, bottom: 16),
          viewPadding: const EdgeInsets.only(top: 30, bottom: 16),
        );
        decoration = BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(42),
          border: Border.all(color: Colors.white.withOpacity(0.18), width: 3.5),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.55),
              blurRadius: 36,
              offset: const Offset(0, 16),
            ),
          ],
        );
        break;
      case SimulatorDeviceMode.pad:
        canvasWidth = 820.0;
        canvasHeight = 1080.0;
        scale = math
            .min(
              (windowSize.width * 0.92) / canvasWidth,
              (windowSize.height * 0.92) / canvasHeight,
            )
            .clamp(0.4, 1.0);
        canvasMedia = outerMedia.copyWith(
          size: Size(canvasWidth, canvasHeight),
          padding: const EdgeInsets.symmetric(vertical: 16),
          viewPadding: const EdgeInsets.symmetric(vertical: 16),
        );
        decoration = BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white.withOpacity(0.2), width: 4),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.5),
              blurRadius: 40,
              offset: const Offset(0, 20),
            ),
          ],
        );
        break;
      case SimulatorDeviceMode.tv:
        canvasWidth = 1280.0;
        canvasHeight = 720.0;
        scale = math
            .min(
              (windowSize.width * 0.92) / canvasWidth,
              (windowSize.height * 0.90) / canvasHeight,
            )
            .clamp(0.4, 1.0);
        canvasMedia = outerMedia.copyWith(
          size: Size(canvasWidth, canvasHeight),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          viewPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        );
        decoration = BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF3B82F6).withOpacity(0.5), width: 3),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF3B82F6).withOpacity(0.25),
              blurRadius: 48,
              spreadRadius: 4,
            ),
          ],
        );
        break;
      case SimulatorDeviceMode.auto:
        canvasWidth = windowSize.width;
        canvasHeight = windowSize.height;
        scale = 1.0;
        canvasMedia = outerMedia;
        decoration = null;
        break;
    }

    // 保持固定骨架结构与 KeyedSubtree，避免切换设备形态时销毁重建 Navigator / HomePage
    return Shortcuts(
      shortcuts: _currentMode == SimulatorDeviceMode.tv
          ? const <ShortcutActivator, Intent>{
              SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
              SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
              SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(TraversalDirection.left),
              SingleActivator(LogicalKeyboardKey.arrowRight): DirectionalFocusIntent(TraversalDirection.right),
            }
          : const <ShortcutActivator, Intent>{},
      child: Transform.scale(
        scale: scale,
        child: SizedBox(
          width: canvasWidth,
          height: canvasHeight,
          child: DecoratedBox(
            decoration: decoration ?? const BoxDecoration(),
            child: ClipRRect(
              borderRadius: decoration?.borderRadius ?? BorderRadius.zero,
              clipBehavior: decoration != null ? Clip.antiAlias : Clip.none,
              child: MediaQuery(
                data: canvasMedia,
                child: Stack(
                  children: [
                    KeyedSubtree(key: _childKey, child: widget.child),
                if (isPhone) ...[
                  // 顶部灵动岛指示条
                  Positioned(
                    top: 8,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          width: 90,
                          height: 20,
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.85),
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 底部手势 Home Indicator
                  Positioned(
                    bottom: 6,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          width: 112,
                          height: 4,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.onSurface.withOpacity(0.25),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

  /// 桌面调试悬浮形态控制胶囊 (委托给 DeviceSimulatorFloatingPill)
  Widget _buildFloatingSimulatorController(BuildContext context) {
    return DeviceSimulatorFloatingPill(
      items: [
        for (final mode in SimulatorDeviceMode.values)
          (
            icon: mode.icon,
            label: mode.label,
            selected: _currentMode == mode,
            onTap: () {
              setState(() {
                _currentMode = mode;
                _isToolbarExpanded = false;
                DeviceProfile.setOverrideMode(switch (mode) {
                  SimulatorDeviceMode.phone => FormFactorOverride.phone,
                  SimulatorDeviceMode.pad => FormFactorOverride.tablet,
                  SimulatorDeviceMode.tv => FormFactorOverride.tv,
                  SimulatorDeviceMode.auto => FormFactorOverride.auto,
                });
              });
            },
          ),
      ],
      activeIcon: _currentMode.icon,
      activeLabel: _currentMode.label,
      expanded: _isToolbarExpanded,
      hidden: _isToolbarHidden,
      onExpand: () => setState(() => _isToolbarExpanded = true),
      onCollapse: () => setState(() => _isToolbarExpanded = false),
      onHide: () => setState(() => _isToolbarHidden = true),
      onShow: () => setState(() => _isToolbarHidden = false),
    );
  }
}
