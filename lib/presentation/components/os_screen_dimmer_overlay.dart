import 'package:flutter/material.dart';
import '../../core/platform/os_device_controls_bridge.dart';

/// 窗口级护眼软调光遮罩（始终 `IgnorePointer`，绝不拦截鼠标与触控点击）。
class OsScreenDimmerOverlay extends StatelessWidget {
  final Widget child;
  final OsDeviceControlsBridge? bridge;

  const OsScreenDimmerOverlay({
    super.key,
    required this.child,
    this.bridge,
  });

  @override
  Widget build(BuildContext context) {
    final target = bridge ?? OsDeviceControlsBridge.instance;
    return AnimatedBuilder(
      animation: target,
      builder: (context, _) {
        final dimOpacity = target.softwareDimmerOpacity;
        return Stack(
          fit: StackFit.expand,
          children: [
            child,
            if (dimOpacity > 0.001)
              Positioned.fill(
                child: IgnorePointer(
                  key: const ValueKey('os_screen_dimmer_layer'),
                  ignoring: true,
                  child: ColoredBox(color: Colors.black.withOpacity(dimOpacity)),
                ),
              ),
          ],
        );
      },
    );
  }
}
