import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';

/// 模拟器形态模式
enum SimulatorDeviceMode {
  auto('自适应', Icons.devices_rounded),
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
  SimulatorDeviceMode _currentMode = SimulatorDeviceMode.auto;
  bool _showSimulatorToolbar = true;

  bool get _isDesktopPlatform {
    if (kIsWeb) return true;
    return Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  }

  @override
  Widget build(BuildContext context) {
    // 若在真实移动端硬件 (Android / iOS / 鸿蒙) 且未手动选择模拟器时，直接原生全屏呈现
    if (!_isDesktopPlatform && _currentMode == SimulatorDeviceMode.auto) {
      return widget.child;
    }

    final windowSize = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A), // Slate 900 沉浸式深空底色
      body: Stack(
        children: [
          // 1. 核心设备仿真画布
          Center(
            child: _buildDeviceCanvas(context, windowSize),
          ),

          // 2. 桌面开发专用形态切换悬浮控制条 (仅桌面环境可见)
          if (_isDesktopPlatform && _showSimulatorToolbar)
            Positioned(
              right: 20,
              bottom: 24,
              child: _buildFloatingSimulatorController(context),
            ),
        ],
      ),
    );
  }

  Widget _buildDeviceCanvas(BuildContext context, Size windowSize) {
    switch (_currentMode) {
      case SimulatorDeviceMode.phone:
        // 典型 19.5:9 现代智能手机 (390 x 844 dp)
        const phoneWidth = 390.0;
        const phoneHeight = 844.0;
        final scale = (windowSize.height * 0.9 / phoneHeight).clamp(0.5, 1.0);

        return Transform.scale(
          scale: scale,
          child: Container(
            width: phoneWidth,
            height: phoneHeight,
            decoration: BoxDecoration(
              color: Theme.of(context).scaffoldBackgroundColor,
              borderRadius: BorderRadius.circular(44),
              border: Border.all(color: Colors.white.withOpacity(0.18), width: 3.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.55),
                  blurRadius: 36,
                  offset: const Offset(0, 16),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                size: const Size(phoneWidth, phoneHeight),
                padding: const EdgeInsets.only(top: 48, bottom: 24),
              ),
              child: widget.child,
            ),
          ),
        );

      case SimulatorDeviceMode.pad:
        // 典型 iPad / 安卓 / 鸿蒙平板 (820 x 1180 dp, 支持大视野瀑布流与 NavigationRail)
        const padWidth = 820.0;
        const padHeight = 1080.0;
        final scale = (windowSize.height * 0.9 / padHeight).clamp(0.5, 1.0);

        return Transform.scale(
          scale: scale,
          child: Container(
            width: padWidth,
            height: padHeight,
            decoration: BoxDecoration(
              color: Theme.of(context).scaffoldBackgroundColor,
              borderRadius: BorderRadius.circular(32),
              border: Border.all(color: Colors.white.withOpacity(0.2), width: 4),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.5),
                  blurRadius: 40,
                  offset: const Offset(0, 20),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                size: const Size(padWidth, padHeight),
                padding: const EdgeInsets.symmetric(vertical: 24),
              ),
              child: widget.child,
            ),
          ),
        );

      case SimulatorDeviceMode.tv:
        // 16:9 客厅大屏电视机 (1280 x 720 dp, 激活 TV 空间寻焦边框与遥控导航)
        const tvWidth = 1280.0;
        const tvHeight = 720.0;
        final scale = (windowSize.width * 0.88 / tvWidth).clamp(0.5, 1.0);

        return Shortcuts(
          shortcuts: <LogicalKeySet, Intent>{
            LogicalKeySet(LogicalKeyboardKey.arrowUp): const DirectionalFocusIntent(TraversalDirection.up),
            LogicalKeySet(LogicalKeyboardKey.arrowDown): const DirectionalFocusIntent(TraversalDirection.down),
            LogicalKeySet(LogicalKeyboardKey.arrowLeft): const DirectionalFocusIntent(TraversalDirection.left),
            LogicalKeySet(LogicalKeyboardKey.arrowRight): const DirectionalFocusIntent(TraversalDirection.right),
          },
          child: Transform.scale(
            scale: scale,
            child: Container(
              width: tvWidth,
              height: tvHeight,
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF3B82F6).withOpacity(0.5), width: 3),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF3B82F6).withOpacity(0.25),
                    blurRadius: 48,
                    spreadRadius: 4,
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  size: const Size(tvWidth, tvHeight),
                  padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
                ),
                child: widget.child,
              ),
            ),
          ),
        );

      case SimulatorDeviceMode.auto:
      default:
        // 桌面自适应全屏
        return widget.child;
    }
  }

  /// 桌面调试悬浮形态控制胶囊
  Widget _buildFloatingSimulatorController(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B).withOpacity(0.88), // Slate 800 半透明磨砂
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: Colors.white.withOpacity(0.12), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.3),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: SimulatorDeviceMode.values.map((mode) {
          final isSelected = _currentMode == mode;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () {
                  setState(() {
                    _currentMode = mode;
                    // 同步设置 DeviceProfile 对应的形态模式
                    switch (mode) {
                      case SimulatorDeviceMode.phone:
                        DeviceProfile.setOverrideMode(FormFactorOverride.phone);
                        break;
                      case SimulatorDeviceMode.pad:
                        DeviceProfile.setOverrideMode(FormFactorOverride.tablet);
                        break;
                      case SimulatorDeviceMode.tv:
                        DeviceProfile.setOverrideMode(FormFactorOverride.tv);
                        break;
                      case SimulatorDeviceMode.auto:
                        DeviceProfile.setOverrideMode(FormFactorOverride.auto);
                        break;
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF4F46E5) // Indigo 600
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        mode.icon,
                        size: 16,
                        color: isSelected ? Colors.white : Colors.white70,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        mode.label,
                        style: TextStyle(
                          color: isSelected ? Colors.white : Colors.white70,
                          fontSize: 12,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
