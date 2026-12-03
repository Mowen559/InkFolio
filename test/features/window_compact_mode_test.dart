import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/window/compact_window_controller.dart';
import 'package:deepcloud_mobile/core/window/window_service.dart';

void main() {
  group('CompactWindowController & WindowService', () {
    test('桌面端进入置顶紧凑小窗时记忆原尺寸并在退出时还原', () async {
      var curBounds = {'x': 120, 'y': 80, 'width': 1280, 'height': 840};
      var pinned = false;
      bool? lastIsLogical;

      final controller = CompactWindowController(
        isDesktopCheck: () async => true,
        onGetBounds: () async => Map<String, int>.from(curBounds),
        onSetBounds: ({required int width, required int height, int? x, int? y, bool isLogical = false}) async {
          lastIsLogical = isLogical;
          curBounds = {
            'x': x ?? curBounds['x']!,
            'y': y ?? curBounds['y']!,
            'width': width,
            'height': height,
          };
          return true;
        },
        onSetAlwaysOnTop: (val) async {
          pinned = val;
          return val;
        },
      );

      final entered = await controller.toggleCompactMode();
      expect(entered, isTrue);
      expect(lastIsLogical, isTrue);
      expect(controller.isCompact, isTrue);
      expect(controller.isAlwaysOnTop, isTrue);
      expect(pinned, isTrue);
      expect(curBounds['width'], CompactWindowController.compactWidth);
      expect(curBounds['height'], CompactWindowController.compactHeight);

      final exited = await controller.toggleCompactMode();
      expect(exited, isFalse);
      expect(lastIsLogical, isFalse);
      expect(controller.isCompact, isFalse);
      expect(controller.isAlwaysOnTop, isFalse);
      expect(pinned, isFalse);
      expect(curBounds['width'], 1280);
      expect(curBounds['height'], 840);
      expect(curBounds['x'], 120);
      expect(curBounds['y'], 80);
    });

    test('移动端安全降级不抛出异常', () async {
      final controller = CompactWindowController(
        isDesktopCheck: () async => false,
      );
      expect(await controller.toggleCompactMode(), isFalse);
      expect(controller.isCompact, isFalse);
      expect(await controller.setPinned(true), isFalse);
      // WindowService 在非平台测试环境下也不抛异常
      await WindowService.setAlwaysOnTop(false);
    });
  });
}
